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
    var closed: Bool {
        Events.first?.Reason == "approved" && Events.suffix(2).map(\.Reason) == ["revoked","session_ended"]
            && Set(Events.map(\.Session)).count == 1
    }
}

// A single coordinator spans the project windows. Authority belongs to the
// initiating workspace instance. A second window can inspect history only.
@MainActor final class WorkspaceInvestigation: ObservableObject {
    static let shared = WorkspaceInvestigation()
    static let storeKey = "olonghon.history.v1"
    static let sampleID = UUID(uuidString:"218A157A-8D43-4676-970F-AB942D421E42")!
    nonisolated static let titles = ["server.health":"Worker health","logs.search":"Sync error log","jobs.history":"Job history"]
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
    private var prompted: [String] = []
    private var verifiedPID: Int32?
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

    private init() {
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
        for source in DiagnosticSource.allCases where old[source] != policy[source] {
            let change = AgentEvent(project:project,agent:client.title,policy:policy,source:source,previous:old[source])
            guard journal.append("\(source.title) · \(old[source].rawValue) → \(policy[source].rawValue)",change) else { return }
        }
        policy.save(project,client)
        objectWillChange.send()
    }
    var busy: Bool { owner != nil }
    var canStop: Bool { busy && !stopped && gate?.live == true }
    func revoke(_ workspace: UUID? = nil, reason: String = "Workspace closed or changed") {
        guard busy, !stopped, workspace == nil || owner == workspace else { return }
        stopped = true
        gate?.end()
        expires = nil
        state = "Stopping access…"
        log("Stop requested · " + reason,.stopped)
    }
    private var valid: Bool {
        guard let tabs, let active, let currentClient, let plan,
              InvestigationPolicy.load(active.id,currentClient) == plan.policy else { return false }
        return tabs.workspaceID == owner && tabs.isForeground && tabs.projectID == active.id &&
            tabs.projectStore.find(active.id) == active
    }
    private func tick() {
        guard valid, let root, !stopped else { revoke(); return }
        if let expires, expires <= Date() { revoke(reason:"Time limit reached"); return }
        if state == "Preparing access", fm.fileExists(atPath:root.appendingPathComponent("audit/events.json").path) {
            state = "Read-only access active"
        }
    }
    func start(_ kind: InvestigationClient.Kind, in tabs:Tabs, includeAsk: Bool, operation: AgentOperation = .investigation) {
        guard !busy, tabs.isForeground, let project = tabs.projectStore.find(tabs.projectID) else { return }
        let plan = InvestigationPlan(.load(project.id,kind),includeAsk:includeAsk,operation:operation)
        self.plan = plan
        currentClient = kind
        prompted = []
        verifiedPID = nil
        let id = UUID(), gate = SessionGate()
        runID = id
        self.gate = gate
        owner = tabs.workspaceID
        self.tabs = tabs
        active = project
        stopped = false
        reads = []
        answer = nil
        lastProject = project.id
        clientName = kind.title
        guard log("Operation requested") else { finish(id,"Audit unavailable",nil,nil,nil); return }
        for source in operation.sources {
            let decision: String
            switch plan.policy[source] {
            case .allow: decision = "Allowed by project"
            case .block: decision = "Blocked by project"
            case .ask: decision = plan.extra.contains(source) ? "Approval required" : "Skipped · allowed only"
            }
            guard log("\(source.title) · \(decision)", plan.policy[source] == .block ? .stopped : .info,source:source)
                else { finish(id,"Audit unavailable",nil,nil,nil); return }
        }
        guard !plan.sources.isEmpty else { finish(id,"Blocked",nil,nil,nil); return }
        state = "Verifying " + kind.title + "…"
        let runner: InvestigationTransport
        do { runner = try InvestigationTransport(kind:kind,plan:plan) }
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
                    if !plan.extra.isEmpty {
                        self.state = "Awaiting approval"
                        self.prompted = plan.extra.map(\.rawValue)
                        guard self.log("Asked for " + plan.extra.map(\.title).joined(separator:", ")) else { return false }
                        guard InvestigationApproval.present(client,project:project,folder:runner.root,
                                                              details:plan.approvalText) else {
                            self.log("Approval declined or expired",.stopped)
                            return false
                        }
                    }
                    guard self.valid, gate.live, (try? client.revalidate()) == true else { return false }
                    let basis = plan.extra.isEmpty ? "Project rules · no prompt" : "Approved once"
                    guard self.log(basis + " · " + plan.budget,.success) else { return false }
                    self.expires = Date().addingTimeInterval(300)
                    self.state = "Preparing access"
                    return true
                }
                if accepted {
                    outcome = "Investigation interrupted"
                    try InvestigationLab.run(project, client, runner.root, gate, transport:fd, capabilities:plan.capabilities) { capability in
                        DispatchQueue.main.sync {
                            guard self.runID == id, self.valid, !self.stopped else { gate.end(); return }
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
                    self.state = "Access ended · Waiting for answer"
                }
                answer = runner.finish()
            }
            let audit = try? JSONDecoder().decode(InvestigationAudit.self,from:Data(contentsOf:runner.root.appendingPathComponent("audit/events.json")))
            let actual = try? JSONDecoder().decode([String].self,from:Data(contentsOf:runner.root.appendingPathComponent("ssh-reads.json")))
            if complete, let audit, audit.closed, let actual, actual.sorted() == plan.capabilities.sorted(),
               audit.delivered.map(\.Capability).sorted() == actual.sorted(), let answer,
               plan.sources.allSatisfy({ answer.lowercased().contains($0.evidence) }) { outcome = "Completed" }
            DispatchQueue.main.sync {
                self.finish(id,outcome,actual,audit,answer)
            }
        }
    }

    private func finish(_ id:UUID, _ result:String, _ actual:[String]?, _ audit:InvestigationAudit?, _ response:String?) {
        guard id == runID, let active else { return }
        timer?.invalidate()
        timer = nil
        gate?.end()
        let outcome: String
        if stopped {
            outcome = audit == nil && expires == nil && reads.isEmpty ? "Cancelled" :
                (audit?.closed == true && actual != nil ? "Revoked" : "Stopped · check audit")
        } else { outcome = result }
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
        let count = audit?.delivered.count ?? 0
        let summary = outcome == "Completed" ? "Completed · \(count) \(count == 1 ? "result" : "results") authorized" : outcome
        log(summary,outcome == "Completed" ? .success : ["Denied","Blocked","Revoked","Cancelled"].contains(outcome) ? .stopped : .failed)
        let row = InvestigationRecord(id:id,project:active.id,date:Date(),client:clientName,outcome:outcome,
            reads:(actual ?? []).filter { Self.titles[$0] != nil },delivered:audit?.delivered.count ?? 0,
            bytes:audit?.delivered.reduce(0){$0+$1.Bytes} ?? 0, auditClosed:audit?.closed,
            requested:plan?.capabilities,prompted:prompted,operation:plan?.operation)
        records = Array(([row]+records).prefix(100))
        if let data = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(data,forKey:Self.storeKey)
        }
        answer = outcome == "Completed" ? response : nil
        state = outcome
        expires = nil
        gate = nil
        owner = nil
        root = nil
        self.active = nil
        self.currentClient = nil
        self.plan = nil
        #if OLONGHON_DIALOG_TEST
        WorkspaceTest.finished(row, closed:audit?.closed == true, cleaned:actual != nil)
        #endif
    }
}
#endif
