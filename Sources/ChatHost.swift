#if OLONGHON_WORKSPACE
import AppKit

// Headless entry for clients that own the conversation. The signed parent
// and linked folder select the project. MCP arguments cannot select it.
@MainActor final class ChatHost {
    #if OLONGHON_DIALOG_TEST
    static var testRoot:URL?
    #endif
    static func startIfRequested()->Bool {
        let args = CommandLine.arguments
        #if OLONGHON_DIALOG_TEST
        if args.count == 4, args[1] == "--chat-fixture" {
            do { try fixture(URL(fileURLWithPath:args[2]),args[3]); return true }
            catch { exit(22) }
        }
        #endif
        guard args.count == 2, args[1] == ChatRegistration.flag else { return false }
        signal(SIGPIPE,SIG_IGN)
        guard let client = try? InvestigationClient.current() else { exit(3) }
        guard let link = ChatLink.current(client.kind),
              let project = ProjectStore.shared.find(link.project),
              ProjectMCP.enabled(project.id,client.kind),
              let provider = ProjectProvider.selected(project.id) else { empty() }
        #if OLONGHON_DIALOG_TEST
        guard link.project == WorkspaceInvestigation.sampleID, provider.Checksum.isEmpty else { exit(4) }
        testRoot = URL(fileURLWithPath:link.folder)
        #endif
        let host = ChatHost(project,link,client,provider)
        host.start()
        return true
    }
    static func empty()->Never {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable:"olonghon-mcp") else { exit(4) }
        let args:[UnsafeMutablePointer<CChar>?] = [strdup(executable.path),strdup("empty"),nil]
        var env:UnsafeMutablePointer<CChar>? = nil
        args.withUnsafeBufferPointer { _ = execve(executable.path,$0.baseAddress!,&env) }
        exit(4)
    }

    let project:Project
    let link:ChatLink
    let client:InvestigationClient
    let provider:ProjectProvider
    let policy:InvestigationPolicy
    let run = UUID()
    let gate = SessionGate()
    var pending:String?
    var sent:String?
    var timer:Timer?
    var signals:[DispatchSourceSignal] = []
    var asking = false
    var inventory:ProjectInventory?
    var offered = [String:ToolRule]()

    init(_ project:Project,_ link:ChatLink,_ client:InvestigationClient,_ provider:ProjectProvider) {
        self.project = project
        self.link = link
        self.client = client
        self.provider = provider
        self.policy = .load(project.id,client.kind)
    }
    func valid()->Bool {
        let defaults = UserDefaults.standard
        defaults.synchronize()
        if let inventory, ResourceCatalog.load(project.id) != inventory.catalog { return false }
        guard gate.live, getppid() == client.pid, ChatLink.current(client.kind) == link,
              ProjectMCP.enabled(project.id,client.kind),
              ProjectProvider.selected(project.id) == provider,
              InvestigationPolicy.load(project.id,client.kind) == policy,
              let bytes = defaults.data(forKey:ProjectStore.key),
              let saved = try? JSONDecoder().decode([Project].self,from:bytes),
              saved.first(where:{ $0.id == project.id }) == project else { return false }
        return true
    }
    @discardableResult func log(_ action:String,_ status:ActivityEvent.Outcome = .info, bytes:Int? = nil)->Bool {
        let details = AgentEvent(project:project.id,agent:client.kind.title,policy:policy,run:run,
                                 operation:.workflow,bytes:bytes,process:client.pid)
        return AgentAudit.shared.append("Chat · " + action,details,status)
    }
    func stop(_ reason:String) {
        guard gate.live else { return }
        gate.end()
        if asking { NSApp.abortModal() }
        log(reason,.stopped)
    }
    func decide(_ event:WorkflowEvent)->Bool {
        if event.Phase == "rejected" {
            log(event.rejectionLabel,.stopped)
            return false
        }
        guard valid(), (try? client.revalidate()) == true, let rule = offered[event.Name],
              rule.Digest == event.Digest,rule.Mode.rawValue == event.Mode,rule.Mode != .block else {
            stop("Access changed")
            return false
        }
        let name = event.Name
        switch event.Phase {
        case "unavailable","unverified","withheld":
            guard pending == name || sent == name else { return false }
            pending = nil
            sent = nil
            log((event.Phase == "withheld" ? "Docker diagnostic failed or output withheld · " : event.Phase == "unverified" ? "Docker outcome unverified · " : "Live inventory unavailable or outside scope · ")+name,.stopped)
            return false
        case "request":
            guard pending == nil, sent == nil, let args = event.Arguments else { stop("Invalid request");return false }
            let asks = rule.Mode == .ask || event.requiresApproval
            if asks {
                let resource = inventory?.tools.first(where:{ $0.Name == name })?.resource
                guard args.utf8.count <= (resource?.action.dynamic == true ? 2048 : 512), log("Asked for " + name) else { return false }
                let details = event.dockerDetails ?? resource?.details(args,policy:policy.resources) ?? "Linked chat · \(URL(fileURLWithPath:link.folder).lastPathComponent)\n\nServer · \(URL(fileURLWithPath:provider.Command).lastPathComponent)\n\nArguments\n\(args)\n\nThe tool can affect the service. Results go to \(client.kind.title)."
                asking = true
                NSApp.setActivationPolicy(.accessory)
                let ok = InvestigationApproval.present(client,project:project,folder:URL(fileURLWithPath:link.folder),
                                                        details:details,tool:name,actionLabel:event.actionLabel ?? resource?.action.label)
                asking = false
                NSApp.setActivationPolicy(.prohibited)
                guard ok, valid() else { log("Approval declined or expired",.stopped);return false }
            }
            guard log(name + (asks ? " · Approved once" : " · Allowed by project")+event.auditSuffix,.success) else { stop("Audit failed");return false }
            pending = name
        case "dispatch":
            guard pending == name, sent == nil, log("Dispatch · " + name),valid() else { stop("Dispatch blocked");return false }
            pending = nil
            sent = name
        case "result":
            guard sent == name,let bytes = event.Bytes,(1...16384).contains(bytes),
                  log((event.dockerDetails == nil ? "Result authorized · " : "Docker outcome verified · ") + name,.success,bytes:bytes),valid() else { stop("Delivery blocked");return false }
            sent = nil
        default:
            pending = nil
            if sent != nil { stop("Tool outcome unknown") }
            else { log("Withheld · " + name,.stopped) }
            return false
        }
        return true
    }
    func start() {
        guard valid(), log("Signed client connected",.success) else { Self.empty() }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()
        for event in [NSWorkspace.willSleepNotification,NSWorkspace.sessionDidResignActiveNotification,NSWorkspace.screensDidSleepNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName:event,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stop("Mac locked or sleeping") }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop("Mac locked") }
        }
        for code in [SIGTERM,SIGINT,SIGHUP] {
            signal(code,SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal:code,queue:.main)
            source.setEventHandler { [weak self] in self?.stop("Client closed") }
            source.resume()
            signals.append(source)
        }
        let timer = Timer(timeInterval:1,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, !self.valid() { self.stop("Access changed or disconnected") }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer,forMode:.common)
        RunLoop.main.add(timer,forMode:.modalPanel)
        let provider = self.provider, project = self.project, policy = self.policy, client = self.client, gate = self.gate
        DispatchQueue.global(qos:.userInitiated).async {
            do {
                let tools = try provider.discover()
                let inventory = ProjectInventory(project:project.id,provider:provider,tools:tools)
                let rules = inventory.selection(policy)
                DispatchQueue.main.sync {
                    guard self.valid(), !rules.isEmpty else {
                        self.stop("No tools available")
                        Self.empty()
                    }
                    self.inventory = inventory
                    self.offered = rules
                }
                try InvestigationLab.workflow(inventory,rules:rules,client:client,transport:nil,gate:gate) { event in
                    DispatchQueue.main.sync { self.decide(event) }
                }
            } catch { gate.end() }
            DispatchQueue.main.sync {
                self.timer?.invalidate()
                if let sent = self.sent { self.log("Check tool outcome · " + sent,.failed) }
                self.log("Disconnected")
            }
            exit(0)
        }
        app.run()
        gate.end()
    }
}
#endif
