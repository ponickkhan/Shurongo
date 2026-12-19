#if OLONGHON_WORKSPACE
import AppKit
import CryptoKit
import Combine

struct ProjectProvider:Codable,Equatable {
    let Command:String
    let Checksum:String
    static func key(_ id:UUID)->String { "agents.provider.v1." + id.uuidString }
    static func selected(_ id:UUID)->Self? {
        if let data = UserDefaults.standard.data(forKey:key(id)) {
            guard let saved = try? JSONDecoder().decode(Self.self,from:data),
                  saved.Checksum.count == 64 else { return nil }
            return saved
        }
        #if OLONGHON_PREVIEW
        guard id == UUID(uuidString:"218A157A-8D43-4676-970F-AB942D421E42"),
              let path = Bundle.main.url(forAuxiliaryExecutable:"project-service")?.path else { return nil }
        return Self(Command:path,Checksum:"")
        #else
        return nil
        #endif
    }
    static func pin(_ url:URL)throws -> Self {
        let file = url.resolvingSymlinksInPath()
        let values = try file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isExecutableKey])
        guard values.isRegularFile == true, values.isExecutable == true,
              let count = values.fileSize, count > 0, count <= 256<<20 else { throw LabError.invalid }
        let bytes = try Data(contentsOf:file,options:.mappedIfSafe)
        return Self(Command:file.path,Checksum:SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined())
    }
    func discover() throws -> [ProjectTool] {
        guard let url = Bundle.main.url(forAuxiliaryExecutable:"olonghon-mcp") else { throw LabError.launch }
        let job = Process(), pipe = Pipe()
        job.executableURL = url
        job.arguments = ["list",Command,Checksum]
        job.environment = [:]
        job.standardInput = FileHandle.nullDevice
        job.standardOutput = pipe
        job.standardError = FileHandle.nullDevice
        try job.run()
        let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        job.waitUntilExit()
        guard job.terminationStatus == 0, data.count < 1024*1024 else { throw LabError.invalid }
        return try JSONDecoder().decode([ProjectTool].self,from:data)
    }
}

struct ProjectTool:Decodable,Identifiable,Equatable {
    let Name,Digest,Description:String
    let ReadOnly:Bool
    var id:String { Digest }
    var label:String { Name.replacingOccurrences(of:"_",with:" ").replacingOccurrences(of:".",with:" ").capitalized }
}
struct ToolRule:Codable,Equatable {
    let Digest:String
    let Mode:InvestigationRule
}
struct ProjectInventory:Equatable {
    let project:UUID
    let provider:ProjectProvider
    let tools:[ProjectTool]
    func selection(_ policy:InvestigationPolicy)->[String:ToolRule] {
        Dictionary(uniqueKeysWithValues:tools.compactMap { tool in
            let mode = policy[tool]
            return mode == .block ? nil : (tool.Name,ToolRule(Digest:tool.Digest,Mode:mode))
        })
    }
}

@MainActor final class ProjectDiscovery:ObservableObject {
    static let shared = ProjectDiscovery()
    @Published private(set) var inventories:[UUID:ProjectInventory] = [:]
    @Published private(set) var scanning = Set<UUID>()
    @Published private(set) var errors:[UUID:String] = [:]
    func refresh(_ project:UUID) async {
        guard !WorkspaceInvestigation.shared.busy, scanning.insert(project).inserted else { return }
        defer { scanning.remove(project) }
        errors[project] = nil
        inventories[project] = nil
        guard let provider = ProjectProvider.selected(project) else { return }
        do {
            let tools = try await Task.detached { try provider.discover() }.value
            guard provider == ProjectProvider.selected(project) else { return }
            inventories[project] = ProjectInventory(project:project,provider:provider,tools:tools)
        } catch {
            errors[project] = "Couldn’t discover tools. Check the server or reconnect it if the executable changed."
        }
    }
    func change(_ project:UUID, disconnect:Bool = false) {
        guard !WorkspaceInvestigation.shared.busy, !scanning.contains(project) else { return }
        let defaults = UserDefaults.standard
        if disconnect {
            defaults.removeObject(forKey:ProjectProvider.key(project))
        } else {
            let panel = NSOpenPanel()
            panel.message = "Choose a trusted local MCP server that runs without command-line arguments."
            guard panel.runModal() == .OK, let url = panel.url else { return }
            guard let provider = try? ProjectProvider.pin(url) else {
                errors[project] = "Choose an executable MCP server."
                return
            }
            let dialog = NSAlert()
            dialog.messageText = "Trust and run this server?"
            dialog.informativeText = provider.Command + "\n\nShurongo will start it to discover tools when you open Agents. The program runs with your macOS account. Tool permissions control chat requests only. Connect software you trust."
            dialog.addButton(withTitle:"Cancel")
            dialog.addButton(withTitle:"Trust and connect")
            guard dialog.runModal() == .alertSecondButtonReturn, !WorkspaceInvestigation.shared.busy,
                  let data = try? JSONEncoder().encode(provider) else { return }
            defaults.set(data,forKey:ProjectProvider.key(project))
        }
        inventories[project] = nil
        Task { await refresh(project) }
    }
}

struct WorkflowEvent:Decodable {
    let ID:Int
    let Name,Digest,Mode,Phase:String
    let Arguments:String?
    let Bytes:Int?
}

extension InvestigationLab {
    // MCP and the host decision stream never share a descriptor.
    static func workflow(_ inventory:ProjectInventory, rules:[String:ToolRule], client:InvestigationClient,
                         transport:Int32?, gate:SessionGate, decide:(WorkflowEvent)->Bool) throws {
        struct Config:Encodable { let Provider:ProjectProvider; let Rules:[String:ToolRule] }
        struct Reply:Encodable { let ID:Int; let Approved:Bool }
        guard gate.live, !rules.isEmpty, try client.revalidate() else { throw LabError.client }
        var pair = [Int32](repeating:-1,count:2)
        guard socketpair(AF_UNIX,SOCK_STREAM,0,&pair) == 0 else { throw LabError.launch }
        defer { gate.end(); close(pair[0]) }
        let child:pid_t
        do {
            defer { close(pair[1]) }
            try gate.attach(pair[0])
            child = try launch(pair[1],"",transport,false,false,workflow:true)
        }
        var status:Int32 = 0
        defer {
            if waitpid(child,&status,WNOHANG) == 0 { kill(child,SIGTERM); waitpid(child,&status,0) }
        }
        let channel = FileHandle(fileDescriptor:pair[0],closeOnDealloc:false)
        func send<T:Encodable>(_ v:T)throws {
            var data = try JSONEncoder().encode(v)
            data.append(10)
            try gate.deliver(data,to:channel)
        }
        try send(Config(Provider:inventory.provider,Rules:rules))
        var id = 1
        var data = Data()
        // FileHandle.read(upToCount:) can wait for a full buffer on macOS.
        // Interactive approval frames must be handled as soon as they arrive.
        var buffer = [UInt8](repeating:0,count:4096)
        while true {
            let n = Darwin.read(pair[0],&buffer,buffer.count)
            if n == 0 { break }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw LabError.invalid }
            data.append(contentsOf:buffer.prefix(n))
            guard data.count <= 16384 else { throw LabError.invalid }
            guard data.last == 10 else { continue }
            let event = try JSONDecoder().decode(WorkflowEvent.self,from:data)
            data.removeAll(keepingCapacity:true)
            guard event.ID == id, let rule = rules[event.Name], rule.Digest == event.Digest,
                  rule.Mode.rawValue == event.Mode, rule.Mode != .block,
                  gate.live, try client.revalidate() else { throw LabError.invalid }
            let allowed = decide(event)
            guard gate.live, try client.revalidate() else { throw LabError.client }
            try send(Reply(ID:id,Approved:allowed))
            id += 1
        }
        if !gate.live {
            if let transport { shutdown(transport,SHUT_RDWR) }
            kill(child,SIGTERM)
        }
        guard data.isEmpty, waitpid(child,&status,0) == child, status == 0 else { throw LabError.invalid }
    }
}
#endif
