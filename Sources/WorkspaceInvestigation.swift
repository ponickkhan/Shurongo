#if OLONGHON_WORKSPACE
import AppKit
import Combine

struct InvestigationRecord: Codable, Identifiable {
    let id: UUID
    let project: UUID
    let date: Date
    let client: String
    let outcome: String
    let reads: [String]
    let delivered: Int
    let bytes: Int
    let auditClosed: Bool?
    let requested: [String]?
    let prompted: [String]?
    let operation: AgentOperation?
    let workerStarts: Int?
}

private struct InvestigationAudit: Decodable {
    struct Event: Decodable {
        let Session, Capability, Reason: String
        let Bytes: Int
        let At: String
        let PolicyVersion: UInt64?
    }
    let Events: [Event]
    var delivered: [Event] { Events.filter { $0.Reason == "authorized" && $0.Bytes > 0 } }
    // Each on-demand read has its own single-use grant. Olonghon retires
    // revoked grants on the next approval, closing the last one on shutdown.
    var dynamicClosed: Bool {
        guard let last = Events.last, last.Reason == "session_ended" else { return false }
        let groups = Dictionary(grouping:Events,by:\.Session)
        return groups.values.allSatisfy { events in
            let reasons = events.map(\.Reason)
            let tail = events.first?.Session == last.Session ? ["revoked","session_ended"] : ["revoked"]
            return reasons.first == "approved" && reasons.suffix(tail.count).elementsEqual(tail)
                && reasons.filter { $0 == "authorized" }.count <= 1
        }
    }
    var closed: Bool {
        Events.first?.Reason == "approved" && Events.suffix(2).map(\.Reason) == ["revoked","session_ended"]
            && Set(Events.map(\.Session)).count == 1
    }
}

// One coordinator owns the journal and the legacy lab. Each project chat gets
// a fresh runner, client process, gate, timer and operation ID for every turn.
@MainActor final class WorkspaceInvestigation: ObservableObject {
    static let shared = WorkspaceInvestigation()
    static let storeKey = "olonghon.history.v1"
    static let sampleID = UUID(uuidString:"218A157A-8D43-4676-970F-AB942D421E42")!
    nonisolated static let titles = ["server.health":"Worker health","logs.search":"Sync error log","jobs.history":"Job history","worker.preflight":"Worker before restart","worker.verify":"Worker after restart"]
    static func sample() -> UUID? {
        let library = ProjectStore.shared
        if library.find(sampleID) == nil && !UserDefaults.standard.bool(forKey:"olonghon.seeded") {
            let item = Project(id:sampleID,name:"North · disposable lab",terminals:[.local(path:"/tmp",studio:false)])
            do { try library.save(item); UserDefaults.standard.set(true,forKey:"olonghon.seeded") }
            catch { return nil }
        }
        return library.find(sampleID)?.id
    }

    @Published private(set) var records: [InvestigationRecord] = []
    @Published private(set) var plan: InvestigationPlan?
    private var currentClient: InvestigationClient.Kind?
    private var requestedTools = [String]()
    private var declined = false
    private var workflowBytes = 0
    private var pendingTool:String?
    private var dispatchedTool:String?
    private var workflowFailed = false
    private var workflowClosed = false
    private var prompted: [String] = []
    private var verifiedPID: Int32?
    private var restartAttempted = false
    private let journal = AgentAudit.shared
    @discardableResult private func log(_ action:String, _ outcome:ActivityEvent.Outcome = .info,
            source:DiagnosticSource? = nil, bytes:Int? = nil, version:UInt64? = nil, at:Date = Date()) -> Bool {
        guard let active, let plan else { return false }
        let details = AgentEvent(project:active.id,agent:clientName,policy:plan.policy,
            run:runID,operation:plan.operation,source:source,bytes:bytes,process:verifiedPID,engineVersion:version)
        return journal.append(action,details,outcome,at:at)
    }
    @Published private(set) var owner: UUID?
    @Published private(set) var clientName = ""
    @Published private(set) var state = ""
    @Published private(set) var expires: Date?
    @Published private(set) var reads = [String]()
    @Published private(set) var lastQuestion: String?
    @Published private(set) var answer: String?
    @Published private(set) var lastProject: UUID?
    private var gate: SessionGate?
    private var timer: Timer?
    private var stopped = false
    private var runID = UUID()
    private var root: URL?
    private var active: Project?
    private weak var tabs: Tabs?
    private var observers = [NSObjectProtocol]()

    @Published private(set) var sessions = [UUID:WorkspaceInvestigation]()
    private var observersByChat = [UUID:AnyCancellable]()
    private let chatID:UUID?
    private var context = ""
    private(set) var chatLabel:String?
    private var rejected = false
    func available(_ workspace: UUID) -> Bool {
        owner == nil && sessions.count < 4 && sessions.values.allSatisfy { $0.owner == workspace }
    }
    func send(_ id:UUID, client:InvestigationClient.Kind, in tabs:Tabs) {
        let chats=AgentChats.shared
        guard self === Self.shared, available(tabs.workspaceID), sessions[id]==nil,
              let chat=chats.threads[id], chat.project==tabs.projectID, chat.client==client.title,
              let request=chats.drafts[id], InvestigationPlan.validQuestion(request),
              ProjectMCP.enabled(chat.project,client), journal.warning==nil else { return }
        let child=WorkspaceInvestigation(chatID:id)
        let label=chat.title.isEmpty ? request : chat.title
        let safe=label.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        child.chatLabel=chat.number+" · "+String(String(safe).prefix(42))
        if chats.includeHistory[id] ?? true { child.context=chat.context() }
        sessions[id]=child
        observersByChat[id]=child.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        child.start(client,in:tabs,includeAsk:true,operation:.workflow,question:request)
        if child.lastQuestion != nil {
            chats.drafts[id]=nil
            Usage.shared.observe(.agentSubmitted)
        }
        if !child.busy { sessions[id]=nil; observersByChat[id]=nil }
    }
    private init(chatID:UUID?=nil) {
        self.chatID=chatID
        guard chatID==nil else {return}
        if let data = UserDefaults.standard.data(forKey:Self.storeKey),
           let saved = try? JSONDecoder().decode([InvestigationRecord].self,from:data) {
            records = Array(saved.prefix(100))
        }
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.screensDidSleepNotification] {
            observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:name,object:nil,queue:.main) { [weak self] _ in
                MainActor.assumeIsolated { self?.revoke(reason:"Mac locked or sleeping") }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revoke(reason:"Mac locked or sleeping") }
        })
    }
    func setPolicy(_ policy: InvestigationPolicy, project: UUID, client: InvestigationClient.Kind) {
        guard !busy else { return }
        let old = InvestigationPolicy.load(project,client)
        if old.resources != policy.resources {
            let change = AgentEvent(project:project,agent:client.title,policy:policy,operation:.workflow)
            let before = old.resources ?? ResourcePolicy(), after = policy.resources ?? ResourcePolicy()
            for env in SessionEnvironment.allCases where before.scope(env) != after.scope(env) {
                guard journal.append(env.rawValue+" · SQL scope changed",change) else { return }
            }
            for env in SessionEnvironment.allCases where before.changes(env) != after.changes(env) {
                let settings = after.changes(env)
                let mode = settings.automatic ? " · Automatic discovery"+(settings.managesContainers ? " · Docker changes" : "")+(settings.containerLogs == true ? " · Docker logs" : "")+(settings.containerExec == true ? " · Docker commands" : "") : ""
                guard journal.append(env.rawValue+" · Environment policy · "+after.changes(env).profile.rawValue+mode,change) else { return }
            }
            if before.routes != after.routes {
                guard journal.append("Project SSH access · "+String(after.routes.count)+" hosts",change) else { return }
            }
            for env in SessionEnvironment.allCases {
                for action in ResourceAction.allCases where before[env,action] != after[env,action] {
                    guard journal.append(env.rawValue+" · "+action.label+" · "+before[env,action].rawValue+" → "+after[env,action].rawValue,change) else { return }
                }
            }
        }
        for name in Set((old.tools ?? [:]).keys).union((policy.tools ?? [:]).keys).sorted() where old.tools?[name] != policy.tools?[name] {
            let change = AgentEvent(project:project,agent:client.title,policy:policy,operation:.workflow,previous:old.tools?[name]?.Mode ?? .ask)
            guard journal.append("\(name) · \(old.tools?[name]?.Mode.rawValue ?? "Ask") → \(policy.tools?[name]?.Mode.rawValue ?? "Ask")",change) else { return }
        }
        for source in DiagnosticSource.allCases where old[source] != policy[source] {
            let change = AgentEvent(project:project,agent:client.title,policy:policy,source:source,previous:old[source])
            guard journal.append("\(source.title) · \(old[source].rawValue) → \(policy[source].rawValue)",change) else { return }
        }
        policy.save(project,client)
        objectWillChange.send()
    }
    // The signed client may be waiting for approval. Report active access
    // only once the helper opened a grant or issued a scoped callback.
    @Published private var connection: MCPStatus = .idle

    var runStatus: MCPStatus {
        guard let active, let currentClient else { return .idle }
        return mcpStatus(active.id,currentClient)
    }

    func mcpStatus(_ project: UUID, _ client: InvestigationClient.Kind) -> MCPStatus {
        let statuses=sessions.values.filter { $0.active?.id==project && $0.currentClient==client }.map { $0.runStatus }
        if let status = [MCPStatus.approval,.active,.starting,.stopping,.ended].first(where:{ statuses.contains($0) }) {return status}
        if active?.id == project && currentClient == client {
            if stopped { return .stopping }
            if connection == .active && !canStop { return .ended }
            return connection
        }
        guard ProjectMCP.enabled(project,client) else { return .off }
        return journal.warning == nil ? .idle : .unavailable
    }

    func setMCP(_ enabled: Bool, project: UUID, client: InvestigationClient.Kind) {
        guard ProjectMCP.enabled(project,client) != enabled else { return }
        if !enabled {
            for session in sessions.values where session.active?.id==project && session.currentClient==client {
                session.revoke(reason:"MCP turned off")
            }
        }
        if !enabled, active?.id == project, currentClient == client, canStop {
            revoke(reason:"MCP turned off")
        }
        let details = AgentEvent(project:project,agent:client.title,policy:.load(project,client))
        let logged = journal.append(enabled ? "MCP enabled" : "MCP disabled",details)
        // A journal problem must never prevent disabling a client.
        guard logged || !enabled else { return }
        UserDefaults.standard.set(enabled ? "enabled" : "disabled",forKey:ProjectMCP.key(project,client))
        objectWillChange.send()
    }

    func removeClient(project: UUID, client: InvestigationClient.Kind) {
        guard !busy, !ChatLinks.shared.busy, ProjectMCP.clients(project).contains(client),
              let links = try? ChatLink.all(client), !links.contains(where:{ $0.project == project }) else { return }
        // Keep rules and history while overriding any legacy saved preference.
        UserDefaults.standard.set("removed",forKey:ProjectMCP.key(project,client))
        let details = AgentEvent(project:project,agent:client.title,policy:.load(project,client))
        journal.append("Agent removed",details)
        objectWillChange.send()
    }

    var busy: Bool { owner != nil || !sessions.isEmpty }
    var canStop: Bool { busy && !stopped && gate?.live == true }
    func revoke(_ workspace: UUID? = nil, reason: String = "Workspace closed or changed") {
        for session in sessions.values { session.revoke(workspace,reason:reason) }
        guard owner != nil, !stopped, workspace == nil || owner == workspace else { return }
        stopped = true
        gate?.end()
        expires = nil
        state = "Stopping access…"
        log("Stop requested · " + reason,.stopped)
    }
    private var valid: Bool {
        guard let tabs, let active, let currentClient, let plan, ProjectMCP.enabled(active.id,currentClient),
              InvestigationPolicy.load(active.id,currentClient) == plan.policy else { return false }
        if plan.operation == .workflow {
            guard ProjectProvider.selected(active.id) == plan.inventory?.provider,
                  ResourceCatalog.load(active.id) == plan.inventory?.catalog else { return false }
        }
        return tabs.workspaceID == owner && tabs.isForeground && tabs.projectID == active.id &&
            tabs.projectStore.find(active.id) == active
    }
    private func tick() {
        guard valid, let root, !stopped else { revoke(); return }
        if let expires, expires <= Date() { revoke(reason:"Time limit reached"); return }
        if state == "Preparing access", fm.fileExists(atPath:root.appendingPathComponent("audit/events.json").path) {
            connection = .active
            state = plan?.operation == .recovery ? "Recovery access active" : "Read-only access active"
        }
    }
    func start(_ kind: InvestigationClient.Kind, in tabs:Tabs, includeAsk: Bool, operation: AgentOperation = .investigation, question:String? = nil) {
        guard ([.custom,.workflow].contains(operation)) == (question != nil), question.map(InvestigationPlan.validQuestion) ?? true else { return }
        guard !busy, tabs.isForeground, let project = tabs.projectStore.find(tabs.projectID) else { return }
        let inventory = operation == .workflow ? ProjectDiscovery.shared.inventories[project.id] : nil
        guard operation != .workflow || (inventory != nil && inventory?.provider == ProjectProvider.selected(project.id)) else { return }
        // Snapshot once. Changing the menu must never extend an existing session.
        let limit:ToolAccessLimit = chatID == nil ? .five : .load(project.id,kind)
        let plan = InvestigationPlan(.load(project.id,kind),includeAsk:includeAsk,operation:operation,inventory:inventory,accessLimit:limit)
        workflowBytes = 0
        pendingTool = nil
        dispatchedTool = nil
        rejected = false
        workflowFailed = false
        workflowClosed = false
        self.plan = plan
        currentClient = kind
        prompted = []
        requestedTools = []
        declined = false
        verifiedPID = nil
        restartAttempted = false
        let id = UUID(), gate = SessionGate()
        runID = id
        self.gate = gate
        owner = tabs.workspaceID
        self.tabs = tabs
        active = project
        stopped = false
        reads = []
        lastQuestion = question
        answer = nil
        lastProject = project.id
        clientName = kind.title
        guard log("Operation requested") else { finish(id,"Audit unavailable",nil,nil,nil); return }
        guard ProjectMCP.enabled(project.id,kind) else {
            log("MCP disabled · Client launch prevented",.stopped)
            finish(id,"MCP off",nil,nil,nil)
            return
        }
        for source in operation.sources where operation != .custom || plan.policy[source] == .block {
            let decision: String
            switch plan.policy[source] {
            case .allow: decision = "Allowed by project"
            case .block: decision = "Blocked by project"
            case .ask: decision = plan.extra.contains(source) ? "Approval required" : "Skipped · no approval requested"
            }
            guard log("\(source.title) · \(decision)", plan.policy[source] == .block ? .stopped : .info,source:source)
                else { finish(id,"Audit unavailable",nil,nil,nil); return }
        }
        guard !plan.capabilities.isEmpty else { finish(id,"Blocked",nil,nil,nil); return }
        connection = .starting
        state = "Verifying " + kind.title + "…"
        let runner: InvestigationTransport
        do { runner = try InvestigationTransport(kind:kind,plan:plan,question:question,history:context) }
        catch { finish(id, "Client unavailable", [], nil, nil); return }
        root = runner.root
        timer = Timer.scheduledTimer(withTimeInterval:0.2,repeats:true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        DispatchQueue.global(qos:.userInitiated).async {
            defer { runner.clean() }
            var outcome = "Could not verify client"
            var answer: String?
            var complete = false
            do {
                let (fd, client) = try runner.connect(gate)
                defer { close(fd) }
                let accepted = DispatchQueue.main.sync {
                    guard self.valid, gate.live, self.runID == id else { return false }
                    guard client.kind == kind, (try? client.revalidate()) == true else { return false }
                    self.verifiedPID = client.pid
                    guard self.log("Signed client verified",.success) else { return false }
                    if operation != .custom && !plan.extra.isEmpty {
                        self.connection = .approval
                        self.state = "Awaiting approval"
                        self.prompted = plan.extra.map(\.rawValue)
                        guard self.log("Asked for " + plan.extra.map(\.title).joined(separator:", ")) else { return false }
                        guard InvestigationApproval.present(client,project:project,folder:runner.root,
                                                              details:plan.approvalText,recovery:operation == .recovery) else {
                            self.log("Approval declined or expired",.stopped)
                            return false
                        }
                    }
                    guard self.valid, gate.live, (try? client.revalidate()) == true else { return false }
                    let basis = operation == .custom || operation == .workflow ? "Check each tool on request" : plan.extra.isEmpty ? "Project rules · no prompt" : "Approved once"
                    guard self.log(basis + " · " + plan.budget,.success) else { return false }
                    self.expires = Date().addingTimeInterval(plan.accessLimit.seconds)
                    self.connection = .starting
                    self.state = operation == .workflow ? "Selecting project tools…" : operation == .custom ? "Choosing lab tools…" : "Preparing access"
                    return true
                }
                if accepted, let inventory {
                    outcome = "Tool session interrupted"
                    try InvestigationLab.workflow(inventory,rules:inventory.selection(plan.policy),client:client,transport:fd,gate:gate,accessLimit:plan.accessLimit) { event in
                        DispatchQueue.main.sync {
                            self.handleTool(event,id:id,client:client,folder:runner.root)
                        }
                    }
                    complete = true
                } else if accepted {
                    outcome = operation == .recovery ? "Recovery interrupted" : "Investigation interrupted"
                    let grant = operation == .recovery ? RecoveryGrant(Run:id.uuidString,
                        Health:plan.policy.health.rawValue,Restart:plan.policy[.restart].rawValue,
                        Confirmed:!plan.extra.isEmpty) : nil
                    let authorize: ((String)->Bool)? = operation == .custom ? { capability in
                        DispatchQueue.main.sync {
                            self.authorizeRead(capability,id:id,client:client,folder:runner.root)
                        }
                    } : nil
                    try InvestigationLab.run(project, client, runner.root, gate, transport:fd,
                                             capabilities:plan.capabilities,recovery:grant,authorize:authorize) { capability in
                        DispatchQueue.main.sync {
                            guard self.runID == id, self.valid, !self.stopped else { gate.end(); return }
                            self.connection = .active
                            if operation == .recovery {
                                guard let expiry = self.expires, expiry > Date(), gate.live,
                                      self.recoveryProgress(capability) else { gate.end(); return }
                                return
                            }
                            guard let source = DiagnosticSource(rawValue:capability),
                                  self.log("Read locally · " + source.title,source:source)
                            else { gate.end(); return }
                            self.reads.append(capability)
                            self.state = self.reads.count == plan.sources.count ? "Finishing operation" : "Read-only access active"
                            #if OLONGHON_DIALOG_TEST
                            WorkspaceTest.didRead()
                            #endif
                        }
                    }
                    complete = true
                } else { outcome = "Denied" }
            } catch {
                #if OLONGHON_DIALOG_TEST
                print("Session ended",error)
                #endif
            }
            if complete {
                DispatchQueue.main.sync {
                    guard self.runID == id, !self.stopped else { return }
                    self.expires = nil
                    self.connection = .ended
                    self.state = "Access ended · Waiting for answer"
                }
                answer = runner.finish()
            }
            let audit = try? JSONDecoder().decode(InvestigationAudit.self,from:Data(contentsOf:runner.root.appendingPathComponent("audit/events.json")))
            let actual = try? JSONDecoder().decode([String].self,from:Data(contentsOf:runner.root.appendingPathComponent("ssh-reads.json")))
            if operation == .workflow {
                DispatchQueue.main.sync {
                    self.workflowClosed = complete
                    if let sent = self.dispatchedTool, sent.hasPrefix("shurongo.") {
                        self.log("Check action outcome · " + sent,.failed)
                    }
                    let result = self.declined ? "Denied" : !complete || self.workflowFailed || self.dispatchedTool != nil || self.pendingTool != nil ? "Tool session interrupted" :
                        self.reads.isEmpty ? "No tools used" : answer == nil ? "Answer unavailable" : "Completed"
                    self.finish(id,result,self.reads,nil,answer)
                }
                return
            }
            if operation == .recovery {
                // Neither the model's answer nor a dispatch acknowledgment is proof.
                if complete, let audit, audit.closed, audit.Events.first?.Session == id.uuidString,
                   audit.delivered.map(\.Capability) == ["worker.restart"],
                   actual == ["worker.preflight","worker.started","worker.restart","worker.verify"] {
                    outcome = "Completed"
                    answer = "Olonghon verified recovery. The failed worker restarted once and processed both checks. The lab was then removed. No failed jobs were replayed."
                }
            } else if operation == .custom {
                outcome = "Read interrupted"
                if complete, let actual {
                    if actual.isEmpty && (audit?.Events.isEmpty ?? true) {
                        outcome = "No evidence"
                    } else if let audit, audit.dynamicClosed, !actual.isEmpty,
                              Set(actual).count == actual.count, Set(actual).isSubset(of:Set(plan.capabilities)),
                              audit.delivered.map(\.Capability) == actual,
                              audit.Events.filter({ $0.Reason == "approved" }).count == actual.count,
                              let answer, actual.allSatisfy({ name in
                                  guard let source = DiagnosticSource(rawValue:name) else { return false }
                                  return answer.lowercased().contains(source.evidence)
                              }) { outcome = "Completed" }
                }
            } else if complete, let audit, audit.closed, let actual, actual.sorted() == plan.capabilities.sorted(),
               audit.delivered.map(\.Capability).sorted() == actual.sorted(), let answer,
               plan.sources.allSatisfy({ answer.lowercased().contains($0.evidence) }) { outcome = "Completed" }
            DispatchQueue.main.sync {
                self.finish(id,outcome,actual,audit,answer)
            }
        }
    }

    private func handleTool(_ event:WorkflowEvent,id:UUID,client:InvestigationClient,folder:URL)->Bool {
        if event.Phase == "rejected" {
            rejected = true
            log(event.rejectionLabel,.stopped)
            return false
        }
        guard id == runID, valid, canStop, let active, let plan, let expires, expires > Date(),
              !declined, !workflowFailed, let inventory = plan.inventory, let tool = inventory.tools.first(where:{ $0.Name == event.Name && $0.Digest == event.Digest }),
              plan.policy[tool].rawValue == event.Mode, plan.policy[tool] != .block else { return false }
        let name = event.Name
        switch event.Phase {
        case "unavailable","unverified","withheld":
            guard pendingTool == name || dispatchedTool == name else { return false }
            pendingTool = nil
            dispatchedTool = nil
            if event.Phase == "unverified" || event.Phase == "withheld" { workflowFailed = true }
            log((event.Phase == "withheld" ? "Docker diagnostic failed or output withheld · " : event.Phase == "unverified" ? "Docker outcome unverified · " : "Live inventory unavailable or outside scope · ")+name,.stopped)
            return false
        case "request":
            guard pendingTool == nil, dispatchedTool == nil, requestedTools.count < 24, let args = event.Arguments else { return false }
            requestedTools.append(name)
            let asks = plan.policy[tool] == .ask || event.requiresApproval
            if asks {
                guard args.utf8.count <= (tool.resource?.action.dynamic == true ? 2048 : 512) else {
                    workflowFailed = true
                    log("Approval details too long · " + name,.stopped)
                    return false
                }
                prompted.append(name)
                connection = .approval
                state = "Awaiting approval"
                guard log("Asked for " + name) else { return false }
                let details = event.dockerDetails ?? tool.resource?.details(args,policy:plan.policy.resources) ?? "Server · \(URL(fileURLWithPath:inventory.provider.Command).lastPathComponent)\n\nArguments\n\(args)\n\nThis can affect the connected service. Results go to \(clientName)."
                guard InvestigationApproval.present(client,project:active,folder:folder,details:(chatLabel.map { $0+"\n\n" } ?? "")+details,tool:name,actionLabel:event.actionLabel ?? tool.resource?.action.label) else {
                    declined = true
                    log("Approval declined or expired",.stopped)
                    return false
                }
            }
            guard valid, canStop, expires > Date(), log("\(name) · " + (asks ? "Approved once" : "Allowed by project")+event.auditSuffix,.success) else { return false }
            pendingTool = name
            connection = .active
            state = "Using " + tool.label
            #if OLONGHON_DIALOG_TEST
            WorkspaceTest.beforeDispatch()
            #endif
            return true
        case "dispatch":
            guard pendingTool == name, dispatchedTool == nil, log("Dispatch · " + name) else { return false }
            pendingTool = nil
            dispatchedTool = name
            return true
        case "result":
            guard dispatchedTool == name, let bytes = event.Bytes, (1...16384).contains(bytes),
                  log((event.dockerDetails == nil ? "Result authorized · " : "Docker outcome verified · ") + name,.success,bytes:bytes) else { return false }
            dispatchedTool = nil
            workflowBytes += bytes
            reads.append(name)
            state = "Waiting for \(clientName)"
            return true
        default:
            workflowFailed = true
            log("Result withheld · " + name,.stopped)
            return false
        }
    }

    private func authorizeRead(_ capability:String, id:UUID, client:InvestigationClient, folder:URL) -> Bool {
        guard runID == id, valid, canStop, !declined, let expires, expires > Date(),
              let active, let plan, plan.operation == .custom,
              let source = DiagnosticSource(rawValue:capability), source != .restart,
              plan.sources.contains(source), !requestedTools.contains(capability) else { return false }
        requestedTools.append(capability)
        switch plan.policy[source] {
        case .block: return false
        case .allow:
            guard log("Allowed by project · " + source.title,source:source) else { return false }
        case .ask:
            connection = .approval
            state = "Awaiting approval"
            prompted.append(capability)
            guard log("Asked for " + source.title,source:source) else { return false }
            let details = "Allow one read · \(source.title)\n\n\(source.detail). Up to 1 KiB may go to \(clientName). Declining stops further access."
            guard InvestigationApproval.present(client,project:active,folder:folder,details:details) else {
                declined = true
                connection = .ended
                state = "Access declined"
                log("Approval declined or expired",.stopped,source:source)
                return false
            }
            guard log("Approved once · " + source.title,.success,source:source) else { return false }
        }
        guard runID == id, valid, canStop, expires > Date(), (try? client.revalidate()) == true else { return false }
        connection = .active
        state = "Reading " + source.title.lowercased()
        return true
    }

    private func recoveryProgress(_ step:String) -> Bool {
        switch step {
        case "before.worker.preflight":
            state = "Checking worker"
            return log("Checking worker status",source:.health)
        case "worker.preflight":
            guard log("Read locally · Worker offline, no prior start",source:.health) else { return false }
            reads.append(step)
            state = "Worker offline"
            #if OLONGHON_DIALOG_TEST
            WorkspaceTest.didRead()
            #endif
            return true
        case "before.worker.restart":
            guard !restartAttempted, reads == ["worker.preflight"],
                  log("Restart dispatch authorized · one attempt",source:.restart) else { return false }
            restartAttempted = true
            state = "Starting replacement"
            return true
        case "worker.restart":
            guard log("Lab accepted restart",source:.restart) else { return false }
            #if OLONGHON_DIALOG_TEST
            WorkspaceTest.didDispatch()
            #endif
            return true
        case "worker.unknown": return log("Dispatch reply missing · verify only",source:.restart)
        case "before.worker.verify":
            state = "Verifying replacement"
            return log("Checking two worker probes",source:.health)
        case "worker.verify":
            reads.append(step)
            state = "Checking Olonghon receipt"
            return log("Read locally · Worker online, one start, two probes passed",.success,source:.health)
        default: return false
        }
    }

    private func finish(_ id:UUID, _ result:String, _ actual:[String]?, _ audit:InvestigationAudit?, _ response:String?) {
        guard id == runID, let active else { return }
        timer?.invalidate()
        timer = nil
        gate?.end()
        let outcome: String
        let custom = plan?.operation == .custom
        let workflow = plan?.operation == .workflow
        let closed = workflow ? workflowClosed : custom ? audit?.dynamicClosed : audit?.closed
        let recovery = plan?.operation == .recovery
        let starts = actual?.filter { $0 == "worker.started" }.count
        if workflow && dispatchedTool != nil {
            outcome = "Tool outcome unknown"
        } else if workflow && stopped {
            outcome = "Revoked"
        } else if recovery && restartAttempted && (result != "Completed" || stopped) {
            outcome = "Needs review"
        } else if stopped {
            outcome = audit == nil && expires == nil && reads.isEmpty ? "Cancelled" :
                (closed == true && actual != nil ? "Revoked" : "Stopped · check audit")
        } else if workflow && chatID != nil && result=="No tools used" && !context.isEmpty &&
                    !rejected && requestedTools.isEmpty && closed==true && response != nil {
            outcome = "Discussion only"
        } else if custom && declined { outcome = "Denied" }
        else { outcome = result }
        // Preserve helper timestamps, never the rows, raw errors or model output.
        if let audit {
            let clock = ISO8601DateFormatter()
            clock.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            for event in audit.Events {
                let date = clock.date(from:event.At) ?? ISO8601DateFormatter().date(from:event.At) ?? Date()
                let source = DiagnosticSource(rawValue:event.Capability)
                let label: String
                let status: ActivityEvent.Outcome
                switch event.Reason {
                case "approved": label = "Olonghon opened access"; status = .success
                case "restart_claim": label = "Olonghon processing restart intent"; status = .info
                case "reconciling": label = "Olonghon checking an uncertain result"; status = .info
                case "restart_unverified": label = "Recovery could not be verified"; status = .failed
                case "authorized":
                    label = "\(source?.title ?? "Result") · \(event.Bytes) B authorized"
                    status = .success
                case "revoked":
                    label = stopped ? "Olonghon revoked access" : "Olonghon ended access"
                    status = stopped ? .stopped : .info
                case "session_ended": label = "Session closed"; status = .info
                default: label = "Olonghon declined a request"; status = .failed
                }
                log(label,status,source:source,bytes:event.Bytes,version:event.PolicyVersion,at:date)
            }
        }
        if recovery, let starts {
            log("Lab removed · Worker starts recorded · \(starts)",source:.restart)
        }
        if workflow, workflowClosed { log("Tool session closed") }
        let count = workflow ? reads.count : audit?.delivered.count ?? 0
        let summary = recovery && outcome == "Completed" ? "Recovery verified · one start and two successful probes" : outcome == "Completed" ? "Completed · \(count) \(count == 1 ? "result" : "results") authorized" : outcome
        log(summary,outcome == "Completed" ? .success : outcome == "Discussion only" ? .info : ["Denied","Blocked","Revoked","Cancelled","MCP off"].contains(outcome) ? .stopped : .failed)
        let row = InvestigationRecord(id:id,project:active.id,date:Date(),client:clientName,outcome:outcome,
            reads:workflow ? reads : (actual ?? []).filter { Self.titles[$0] != nil },delivered:count,
            bytes:workflow ? workflowBytes : audit?.delivered.reduce(0){$0+$1.Bytes} ?? 0, auditClosed:closed,
            requested:outcome == "MCP off" ? [] : (custom || workflow) ? requestedTools : plan?.capabilities,prompted:prompted,operation:plan?.operation,workerStarts:recovery ? starts : nil)
        let store = Self.shared
        store.records = Array(([row]+store.records).prefix(100))
        if let data = try? JSONEncoder().encode(store.records) {
            UserDefaults.standard.set(data,forKey:Self.storeKey)
        }
        answer = outcome == "Completed" || outcome == "Discussion only" ? response : nil
        if let chatID, let lastQuestion, store.sessions[chatID] === self {
            store.observersByChat[chatID]=nil
            store.sessions[chatID]=nil
            AgentChats.shared.finish(chatID,AgentTurn(question:lastQuestion,answer:answer,record:row))
            if workflow && outcome == "Completed" && count > 0 && closed == true {
                Usage.shared.observe(.agentCompleted)
            }
        }
        state = outcome
        expires = nil
        gate = nil
        owner = nil
        root = nil
        self.active = nil
        connection = .idle
        self.currentClient = nil
        self.plan = nil
        #if OLONGHON_DIALOG_TEST
        WorkspaceTest.finished(row, closed:closed == true, cleaned:actual != nil)
        #endif
    }
}
#endif
