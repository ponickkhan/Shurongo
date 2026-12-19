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
}

private struct InvestigationAudit: Decodable {
    struct Event: Decodable {
        let Session, Capability, Reason: String
        let Bytes: Int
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
                MainActor.assumeIsolated { self?.revoke() }
            })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName:NSNotification.Name("com.apple.screenIsLocked"),object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.revoke() }
        })
    }
    func setPolicy(_ policy: InvestigationPolicy, project: UUID, client: InvestigationClient.Kind) {
        guard !busy else { return }
        policy.save(project,client)
        objectWillChange.send()
    }
    var busy: Bool { owner != nil }
    var canStop: Bool { busy && !stopped && gate?.live == true }
    func revoke(_ workspace: UUID? = nil) {
        guard busy, !stopped, workspace == nil || owner == workspace else { return }
        stopped = true
        gate?.end()
        expires = nil
        state = "Stopping access…"
    }
    private var valid: Bool {
        guard let tabs, let active, let currentClient, let plan,
              InvestigationPolicy.load(active.id,currentClient) == plan.policy else { return false }
        return tabs.workspaceID == owner && tabs.isForeground && tabs.projectID == active.id &&
            tabs.projectStore.find(active.id) == active
    }
    private func tick() {
        guard valid, let root, !stopped else { revoke(); return }
        if let expires, expires <= Date() { revoke(); return }
        if state == "Preparing access", fm.fileExists(atPath:root.appendingPathComponent("audit/events.json").path) {
            state = "Read-only access active"
        }
    }
    func start(_ kind: InvestigationClient.Kind, in tabs:Tabs, includeAsk: Bool) {
        guard !busy, tabs.isForeground, let project = tabs.projectStore.find(tabs.projectID) else { return }
        let plan = InvestigationPlan(.load(project.id,kind),includeAsk:includeAsk)
        self.plan = plan
        currentClient = kind
        prompted = []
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
                    if !plan.extra.isEmpty {
                        self.state = "Awaiting approval"
                        self.prompted = plan.extra.map(\.rawValue)
                        guard InvestigationApproval.present(client,project:project,folder:runner.root,
                                                              details:plan.approvalText) else { return false }
                    }
                    guard self.valid, gate.live, (try? client.revalidate()) == true else { return false }
                    self.expires = Date().addingTimeInterval(300)
                    self.state = "Preparing access"
                    return true
                }
                if accepted {
                    outcome = "Investigation interrupted"
                    try InvestigationLab.run(project, client, runner.root, gate, transport:fd, capabilities:plan.capabilities) { capability in
                        DispatchQueue.main.sync {
                            guard self.runID == id, self.valid, !self.stopped else { gate.end(); return }
                            self.reads.append(capability)
                            self.state = self.reads.count == plan.sources.count ? "Finishing investigation" : "Read-only access active"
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
        let row = InvestigationRecord(id:id,project:active.id,date:Date(),client:clientName,outcome:outcome,
            reads:(actual ?? []).filter { Self.titles[$0] != nil },delivered:audit?.delivered.count ?? 0,
            bytes:audit?.delivered.reduce(0){$0+$1.Bytes} ?? 0, auditClosed:audit?.closed,
            requested:plan?.capabilities,prompted:prompted)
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
