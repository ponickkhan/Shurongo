#if OLONGHON_WORKSPACE
import AppKit
import CryptoKit
import Combine

struct ProjectProvider:Codable,Equatable {
    let Command:String
    let Checksum:String
    var builtIn:Bool { Command.isEmpty }
    var title:String { builtIn ? "Project connections" : Checksum.isEmpty ? "Disposable project service" : URL(fileURLWithPath:Command).lastPathComponent }
    static func key(_ id:UUID)->String { "agents.provider.v1." + id.uuidString }
    static func selected(_ id:UUID)->Self? {
        if let data = UserDefaults.standard.data(forKey:key(id)) {
            guard let saved = try? JSONDecoder().decode(Self.self,from:data),
                  saved.Checksum.count == 64 else { return nil }
            return saved
        }
        if !ResourceCatalog.load(id).hosts.isEmpty { return Self(Command:"",Checksum:"") }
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
        if builtIn { return [] }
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
    enum CodingKeys:String,CodingKey { case Name,Digest,Description,ReadOnly }
    var resource:ResourceBinding?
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
    let catalog:ResourceCatalog
    var external:[ProjectTool] { tools.filter { $0.resource == nil } }
    init(project:UUID,provider:ProjectProvider,tools:[ProjectTool]) {
        self.project = project
        self.provider = provider
        self.catalog = ResourceCatalog.load(project)
        // Reserve the native namespace even for an otherwise trusted MCP server.
        self.tools = tools.filter { !$0.Name.hasPrefix("shurongo.") && $0.Name != "project_action" } + catalog.tools
    }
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
    // A local host edit should never start a configured external tool server.
    func refreshConnections(_ project:UUID) {
        guard let provider = ProjectProvider.selected(project) else {
            inventories[project] = nil
            return
        }
        let prior = inventories[project]
        guard provider.builtIn || prior?.provider == provider else { return }
        inventories[project] = ProjectInventory(project:project,provider:provider,
                                                 tools:provider.builtIn ? [] : prior?.external ?? [])
    }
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
    var requiresApproval = false
    var riskReason = ""
    var actionLabel:String?
    var dockerDetails:String?
    var auditSuffix:String { riskReason.isEmpty ? "" : " · "+riskReason }
    var rejectionLabel:String {
        Name == "project_action" ? "Blocked unavailable action or invalid input" : "Blocked unavailable action or invalid input · "+Name+auditSuffix
    }
    enum CodingKeys:String,CodingKey { case ID,Name,Digest,Mode,Phase,Arguments,Bytes }
}

extension InvestigationLab {
    // MCP and the host decision stream never share a descriptor.
    static func workflow(_ inventory:ProjectInventory, rules:[String:ToolRule], client:InvestigationClient,
                         transport:Int32?, gate:SessionGate, accessLimit:ToolAccessLimit = .five, decide:(WorkflowEvent)->Bool) throws {
        struct Config:Encodable { let Provider:ProjectProvider; let Rules:[String:ToolRule]; let Native:[String:ToolRule]; let AccessMinutes:Int? }
        struct Reply:Encodable { let ID:Int; let Approved:Bool; var Value:String? }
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
            // Interrupt a bridge waiting for a failed dispatch reply before reaping it.
            shutdown(pair[0],SHUT_RDWR)
            if waitpid(child,&status,WNOHANG) == 0 { kill(child,SIGTERM); waitpid(child,&status,0) }
        }
        let channel = FileHandle(fileDescriptor:pair[0],closeOnDealloc:false)
        func send<T:Encodable>(_ v:T)throws {
            var data = try JSONEncoder().encode(v)
            data.append(10)
            try gate.deliver(data,to:channel)
        }
        let native = rules.filter { $0.key.hasPrefix("shurongo.") }
        let bindings = Dictionary(uniqueKeysWithValues:inventory.tools.compactMap { $0.resource.map { ($0.name,$0) } })
        try send(Config(Provider:inventory.provider,Rules:rules.filter { native[$0.key] == nil },Native:native,AccessMinutes:transport == nil ? nil : accessLimit.rawValue))
        let initialLink = transport == nil ? ChatLink.current(client.kind) : nil
        let expectedPolicy = InvestigationPolicy.load(inventory.project,client.kind)
        var pending:(String,String)?
        var dockerSession = DockerSession()
        var pendingDocker:DockerTarget?
        func current(_ binding:ResourceBinding)->Bool {
            let defaults = UserDefaults.standard
            guard defaults.synchronize(),gate.live,(try? client.revalidate()) == true,
                  ProjectMCP.enabled(inventory.project,client.kind),
                  ProjectProvider.selected(inventory.project) == inventory.provider,
                  ResourceCatalog.load(inventory.project).hosts.contains(binding.target),
                  InvestigationPolicy.load(inventory.project,client.kind) == expectedPolicy,
                  expectedPolicy[binding.tool] == rules[binding.name]?.Mode else { return false }
            return transport != nil || (initialLink?.project == inventory.project && ChatLink.current(client.kind) == initialLink)
        }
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
            var event = try JSONDecoder().decode(WorkflowEvent.self,from:data)
            data.removeAll(keepingCapacity:true)
            if event.ID == id, event.Phase == "rejected", event.Name == "project_action", !native.isEmpty,
               gate.live, try client.revalidate() {
                _ = decide(event)
                try send(Reply(ID:id,Approved:false))
                id += 1
                continue
            }
            guard event.ID == id, let rule = rules[event.Name], rule.Digest == event.Digest,
                  rule.Mode.rawValue == event.Mode, rule.Mode != .block,
                  gate.live, try client.revalidate() else { throw LabError.invalid }
            var value:String?
            var plan:AgentPlan?
            var diagnostic:DockerDiagnostic?
            if let binding = bindings[event.Name] {
                guard current(binding),let args = event.Arguments else { throw LabError.invalid }
                guard let profile = expectedPolicy.resources else { throw LabError.invalid }
                let env = binding.target.env
                var decision:RiskDecision?
                if binding.action.inventory {
                    _ = try binding.offset(args)
                    guard profile.changes(env).automatic else { throw LabError.invalid }
                    event.actionLabel = "Discover "+binding.action.label
                } else if binding.action.usesContainer {
                    if event.Phase == "request" {
                        pendingDocker = try? dockerSession.take(binding,args)
                    }
                    if let row = pendingDocker,binding.action.dockerDiagnostic {
                        diagnostic = try? DockerDiagnostic(binding.action,args)
                        if let diagnostic {
                            event.dockerDetails = diagnostic.details(binding,row)
                            event.actionLabel = diagnostic.label
                            decision = OlonghonPolicy.diagnostic(diagnostic,policy:profile,env:env)
                        } else {
                            decision = RiskDecision(.block,"Unsupported container diagnostic")
                        }
                    } else if let row = pendingDocker {
                        event.dockerDetails = row.details(binding)
                        decision = RiskDecision(profile[env,binding.action],"Docker lifecycle")
                    } else {
                        decision = RiskDecision(.block,"Fresh Docker discovery required")
                    }
                } else if binding.action.dynamic {
                    plan = try? binding.dynamicPlan(args,scope:profile.scope(env))
                    decision = plan.map { OlonghonPolicy.evaluate($0,policy:profile,env:env) }
                        ?? RiskDecision(.block,"Unsupported syntax")
                    event.actionLabel = plan?.label
                } else {
                    let unit = try binding.service(args)
                    if binding.action == .restart_failed && profile.changes(env).profile != .off {
                        decision = OlonghonPolicy.recovery(unit,policy:profile,env:env)
                    }
                }
                if let decision {
                    event.riskReason = decision.reason
                    if decision.mode == .block {
                        guard event.Phase == "request",pending == nil else { throw LabError.invalid }
                        var denial = WorkflowEvent(ID:id,Name:event.Name,Digest:event.Digest,Mode:event.Mode,Phase:"rejected",Arguments:nil,Bytes:nil)
                        denial.riskReason = decision.reason
                        _ = decide(denial)
                        try send(Reply(ID:id,Approved:false,Value:(binding.action.dynamic && plan == nil) || (binding.action.dockerDiagnostic && pendingDocker != nil && diagnostic == nil) ? "unsupported" : "policy"))
                        id += 1
                        continue
                    }
                    event.requiresApproval = decision.mode == .ask
                }
                switch event.Phase {
                case "request":
                    guard pending == nil else { throw LabError.invalid }
                case "dispatch","result":
                    guard pending?.0 == event.Name,pending?.1 == args else { throw LabError.invalid }
                default: throw LabError.invalid
                }
            }
            // This runs only after a matching, approved request. Validate the live
            // target without handing any preflight data to the client.
            func unavailable(_ reason:String)throws {
                let refusal = WorkflowEvent(ID:id,Name:event.Name,Digest:event.Digest,Mode:event.Mode,Phase:["unverified","withheld"].contains(reason) ? reason : "unavailable",Arguments:nil,Bytes:nil)
                _ = decide(refusal)
                pending = nil
                try send(Reply(ID:id,Approved:false,Value:reason))
                id += 1
            }
            if event.Phase == "dispatch",let binding = bindings[event.Name],let args = event.Arguments,
               let profile = expectedPolicy.resources,profile.changes(binding.target.env).automatic,
               plan?.changes == true || binding.action == .restart_failed {
                guard (try? binding.available(plan,args:args,policy:profile,gate:gate,current:{ current(binding) })) == true else {
                    try unavailable("scope")
                    continue
                }
            }
            var before:DockerSnapshot?
            if event.Phase == "dispatch",let binding = bindings[event.Name],binding.action.usesContainer {
                guard let row = pendingDocker,row.expires > ProcessInfo.processInfo.systemUptime,
                      let state = try? binding.inspectDocker(row,gate:gate,current:{ current(binding) }),
                      state.state == row.state else {
                    try unavailable("scope")
                    continue
                }
                before = state
            }
            let allowed = decide(event)
            if allowed,let binding = bindings[event.Name],let args = event.Arguments {
                switch event.Phase {
                case "request": pending = (event.Name,args)
                case "dispatch":
                    guard let profile = expectedPolicy.resources else { throw LabError.invalid }
                    do {
                        if binding.action.dockerDiagnostic {
                            guard let row = pendingDocker,let before,let diagnostic else { throw LabError.invalid }
                            value = try binding.diagnoseDocker(row,plan:diagnostic,before:before,gate:gate) { current(binding) }
                        } else if binding.action.dockerChange {
                            guard let row = pendingDocker,let before else { throw LabError.invalid }
                            value = try binding.changeDocker(row,before:before,gate:gate) { current(binding) }
                        } else {
                            value = try binding.execute(args,plan:plan,policy:profile,docker:&dockerSession,gate:gate) { current(binding) }
                        }
                    } catch where binding.action.dockerDiagnostic {
                        if binding.action == .docker_exec,let pendingDocker { dockerSession.withhold(pendingDocker) }
                        try unavailable("withheld")
                        continue
                    } catch where binding.action.dockerChange {
                        if let pendingDocker { dockerSession.withhold(pendingDocker) }
                        try unavailable("unverified")
                        continue
                    } catch where binding.action.inventory {
                        try unavailable("inventory")
                        continue
                    }
                case "result": pending = nil; pendingDocker = nil
                default: throw LabError.invalid
                }
            } else { pending = nil }
            guard gate.live, try client.revalidate() else { throw LabError.client }
            try send(Reply(ID:id,Approved:allowed,Value:value))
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
