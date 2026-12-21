#if OLONGHON_WORKSPACE
import AppKit
import Combine

// A global stdio entry routes by exact folder identity, never by a project
// name supplied by the model. Replacing a folder breaks its binding.
struct ChatLink:Codable,Equatable {
    let project:UUID
    let folder:String
    let device:Int32
    let inode:UInt64
    let generation:UUID

    init(project:UUID,url:URL)throws {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        var info = stat()
        guard path != "/", stat(path,&info)==0, info.st_mode & S_IFMT == S_IFDIR else { throw LabError.invalid }
        self.project = project
        folder = path
        device = info.st_dev
        inode = info.st_ino
        generation = UUID()
    }
    func matches(_ url:URL)->Bool {
        guard let current = try? ChatLink(project:project,url:url) else { return false }
        return current.folder == folder && current.device == device && current.inode == inode
    }
    static func key(_ kind:InvestigationClient.Kind)->String { "agents.chat.links.v1." + kind.rawValue }
    static func all(_ kind:InvestigationClient.Kind)throws ->[ChatLink] {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey:key(kind)) != nil else { return [] }
        guard let data = defaults.data(forKey:key(kind)) else { throw LabError.invalid }
        return try JSONDecoder().decode([ChatLink].self,from:data)
    }
    static func save(_ links:[ChatLink],_ kind:InvestigationClient.Kind)throws {
        UserDefaults.standard.set(try JSONEncoder().encode(links),forKey:key(kind))
        guard UserDefaults.standard.synchronize() else { throw LabError.invalid }
    }
    static func current(_ kind:InvestigationClient.Kind) -> ChatLink? {
        let cwd = URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
        guard let matches = try? all(kind).filter({ $0.matches(cwd) }),matches.count == 1 else { return nil }
        return matches[0]
    }
}

enum ChatRegistration {
    #if OLONGHON_PREVIEW
    static let name = "shurongo_preview"
    #else
    static let name = "shurongo"
    #endif
    static let flag = "--shurongo-chat"
    enum State { case ours, missing, other }

    static func configure(_ kind:InvestigationClient.Kind, install:Bool, testHome:URL? = nil)throws {
        guard let exe = InvestigationTransport.executable(kind),InvestigationTransport.verified(exe,kind),
              let app = Bundle.main.executableURL?.path else { throw LabError.client }
        let home = testHome ?? FileManager.default.homeDirectoryForCurrentUser
        var environment = ["HOME":home.path,"USER":NSUserName(),"PATH":"/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
                           "LANG":"en_US.UTF-8","TMPDIR":NSTemporaryDirectory()]
        if testHome != nil {
            environment["CODEX_HOME"] = home.appendingPathComponent(".codex").path
            environment["CLAUDE_CONFIG_DIR"] = home.appendingPathComponent(".claude").path
        }
        func invoke(_ args:[String])throws ->(Int32,Data) {
            let task = Process(), pipe = Pipe()
            task.environment = environment
            task.currentDirectoryURL = home
            task.executableURL = exe
            task.arguments = ["mcp"] + args
            task.standardOutput = pipe
            task.standardError = pipe
            task.standardInput = FileHandle.nullDevice
            try task.run()
            DispatchQueue.global().asyncAfter(deadline:.now()+15) { if task.isRunning { task.terminate() } }
            let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
            task.waitUntilExit()
            return (task.terminationStatus,data)
        }
        func inspect()throws ->State {
            let entry:[String:Any]
            if kind == .codex {
                let (code,data) = try invoke(["get",name,"--json"])
                if code != 0 {
                    guard String(decoding:data,as:UTF8.self).contains("No MCP server named '\(name)' found") else { throw LabError.invalid }
                    return .missing
                }
                guard let info = try JSONSerialization.jsonObject(with:data) as? [String:Any],
                      let transport = info["transport"] as? [String:Any], info["enabled"] as? Bool == true,
                      transport["cwd"] == nil || transport["cwd"] is NSNull else { return .other }
                entry = transport
            } else {
                // Do not run an existing third-party server just to inspect it.
                let url = home.appendingPathComponent(testHome == nil ? ".claude.json" : ".claude/.claude.json")
                guard FileManager.default.fileExists(atPath:url.path) else { return .missing }
                guard let settings = try JSONSerialization.jsonObject(with:Data(contentsOf:url)) as? [String:Any] else { throw LabError.invalid }
                guard let servers = settings["mcpServers"] as? [String:Any],let item = servers[name] else { return .missing }
                guard let existing = item as? [String:Any] else { return .other }
                entry = existing
            }
            return entry["command"] as? String == app && entry["args"] as? [String] == [flag] ? .ours : .other
        }
        let before = try inspect()
        guard before != .other else { throw LabError.invalid }
        if (before == .ours) == install { return }
        let scope = kind == .claude ? ["--scope","user"] : []
        let args = [install ? "add":"remove"] + scope + [name] + (install ? ["--",app,flag] : [])
        guard try invoke(args).0 == 0, try inspect() == (install ? .ours : .missing) else { throw LabError.invalid }
    }
}

@MainActor final class ChatLinks:ObservableObject {
    static let shared = ChatLinks()
    @Published var busy = false
    @Published var message:String?
    func openTerminal(_ link:ChatLink,_ kind:InvestigationClient.Kind) {
        let url = URL(fileURLWithPath:link.folder,isDirectory:true)
        guard link.matches(url), (try? ChatLink.all(kind))?.contains(link) == true else {
            message = "This folder moved or was replaced. Choose the folder again."
            return
        }
        // Hand Terminal a directory only. Never interpolate a path into a shell command.
        let terminal = URL(fileURLWithPath:"/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url],withApplicationAt:terminal,configuration:.init()) { _,error in
            Task { @MainActor in
                self.message = error == nil ? "Run "+kind.rawValue+" in the new Terminal window. Enter /mcp to check for shurongo." :
                    "Open the linked folder in Terminal, then run "+kind.rawValue+"."
            }
        }
    }
    func link(_ project:Project,_ kind:InvestigationClient.Kind) {
        guard !busy else { return }
        let choose = NSOpenPanel()
        choose.canChooseFiles = false
        choose.canChooseDirectories = true
        choose.prompt = "Select folder"
        choose.message = "Choose the exact folder where you run \(kind.title). For PhpStorm, choose the project root opened in its Terminal."
        guard choose.runModal() == .OK, let url = choose.url,
              let link = try? ChatLink(project:project.id,url:url) else { return }
        guard let existing = try? ChatLink.all(kind), !existing.contains(where:{ $0.folder == link.folder && $0.project != project.id }) else {
            message = "That folder is already linked or the saved list is unavailable."
            return
        }
        let alert = NSAlert()
        alert.messageText = "Link \(kind.title) chats to \(project.name)?"
        alert.informativeText = "\(link.folder)\n\nAdds \(ChatRegistration.name) to your user MCP settings. Chats started in this exact folder can use the project’s tools, including silent Allow rules, while Shurongo is closed. Other folders get no tools from this link."
        alert.addButton(withTitle:"Cancel")
        alert.addButton(withTitle:"Link chats")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        configure(project.id,kind,link:link)
    }
    func configure(_ id:UUID,_ kind:InvestigationClient.Kind,link:ChatLink?) {
        guard !busy, var next = try? ChatLink.all(kind) else { return }
        next.removeAll { $0.project == id }
        if let link { next.append(link) }
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                // Revoke locally first, even when the CLI is no longer installed.
                if link == nil { try ChatLink.save(next,kind) }
                if link != nil || next.isEmpty {
                    let install = link != nil
                    try await Task.detached { try ChatRegistration.configure(kind,install:install) }.value
                }
                if link != nil {
                    guard AgentAudit.shared.warning == nil else { throw LabError.invalid }
                    try ChatLink.save(next,kind)
                }
                let event = AgentEvent(project:id,agent:kind.title,policy:.load(id,kind))
                guard AgentAudit.shared.append(link == nil ? "Chat folder unlinked" : "Chat folder linked",event) else {
                    if link != nil { try ChatLink.save(next.filter { $0.project != id },kind) }
                    throw LabError.invalid
                }
                message = link == nil ? "Folder access removed." : "Linked. Run \(kind.rawValue) in this folder or reconnect your chat. Check /mcp for shurongo."
            } catch {
                message = link == nil ? "Check the saved link and client settings. Cleanup failed." : "Couldn’t register this app. Check the client installation and any existing \(ChatRegistration.name) entry."
            }
        }
    }
}
#endif
