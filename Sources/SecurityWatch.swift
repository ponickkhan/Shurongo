#if OLONGHON_WORKSPACE
import SwiftUI
import UserNotifications

/// One session per project. Only explicit user actions start polling.
@MainActor final class SecurityWatch:ObservableObject {
    struct Server {
        let target:ResourceHost
        var scope:WatchScope?
        var includeMetrics=false
        var metrics=MetricEvaluator()
        var lastUpdate:Date?
        var metricIssue=false
        var history=SecurityHistory()
        var busy=false
        var interval:Int?
        var next:Date?
        var problem:String?
        var needsReview:Bool { problem != nil || metricIssue || !metrics.firing.isEmpty || !history.findings.isEmpty }
    }
    private struct Job {
        let gate:MonitorGate
        let task:Task<Void,Never>
        func cancel() { gate.cancel(); task.cancel() }
    }
    var changed:(()->Void)?
    var watching:Bool { servers.values.contains { $0.interval != nil } }
    @Published private(set) var servers=[UUID:Server]() {
        didSet { changed?() }
    }
    @Published var selected:UUID?
    @Published private(set) var alerts=false
    @Published private(set) var requesting=false
    @Published private(set) var warning:String?
    private var jobs=[UUID:Job]()
    let session=UUID()
    private var closed=false

    enum Reading { case changed, result(SecuritySnapshot?) }
    typealias Reader = @Sendable (UUID, ResourceHost, MonitorGate) -> Reading
    private let reader:Reader
    var archive=WatchStore.shared
    typealias Sampler = @Sendable (UUID,ResourceHost,MonitorGate)->ServerMetrics?
    var sampler:Sampler = { project,target,gate in
        guard let bytes=try? target.runSSH(ServerMetrics.command,input:nil,limit:ServerMetrics.limit,gate:gate,current:{
            gate.live && ResourceCatalog.load(project).hosts.contains(target)
        }) else { return nil }
        return try? ServerMetrics(bytes)
    }
    #if PROJECT_TEST
    var testNotice:((UUID,String)->Void)?
    #endif
    init(reader:@escaping Reader = { project,target,gate in
        func valid()->Bool { gate.live && ResourceCatalog.load(project).hosts.contains(target) }
        guard valid() else { return .changed }
        let bytes=try? target.runSSH(SecuritySnapshot.command,input:nil,limit:256,gate:gate,current:valid)
        guard valid() else { return .changed }
        return .result(bytes.flatMap(SecuritySnapshot.init))
    }) { self.reader=reader }

    func start(_ target:ResourceHost,project:UUID,interval:Int?,includeMetrics:Bool=false) {
        let id=target.id
        guard !closed, jobs[id]==nil, interval.map({[60,300,600].contains($0)}) ?? true else { return }
        var state=servers[id].flatMap { $0.target==target ? $0 : nil } ?? Server(target:target)
        let scope=WatchScope(project,target)
        guard interval==nil || !ServerWatches.shared.tracks(scope) else { return }
        state.scope=scope
        state.includeMetrics=interval != nil && includeMetrics
        state.metrics=MetricEvaluator()
        state.metricIssue=false
        state.interval=interval
        state.busy=true
        servers[id]=state
        ActivityLog.shared.record(.ssh,interval==nil ? "Ran security check" : "Started security watch",target.host.logTarget)
        let gate=MonitorGate(), read=reader, collect=sampler
        let task=Task { [weak self] in
            var failures=0
            while gate.live && !Task.isCancelled {
                let started=Date.now
                self?.servers[id]?.busy=true
                let (result,metrics)=await Task.detached(priority:.utility) { ()->(Reading,ServerMetrics?) in
                    let security=read(project,target,gate)
                    guard case .result=security,interval != nil,includeMetrics,gate.live else { return (security,nil) }
                    return (security,collect(project,target,gate))
                }.value
                guard gate.live,!Task.isCancelled,let self, var server=self.servers[id] else { return }
                guard case .result(let sample)=result else {
                    self.stop(id)
                    self.servers[id]=nil
                    ActivityLog.shared.record(.ssh,"Security check stopped. Connection changed",target.host.logTarget,.stopped)
                    if interval != nil { self.notify(project,id,events:[.connectionChanged],body:"A saved connection changed. Its security watch stopped.") }
                    return
                }
                server.busy=false
                failures=sample==nil ? failures+1 : 0
                server.problem=failures>0 ? "No reading. Check the SSH key, trusted host and Linux tools." : nil
                var events=[SecurityEvent]()
                do {
                    let rules=try self.archive.rules(scope)
                    let prior=try self.archive.reference(scope)
                    var history=server.history.baseline==prior ? server.history : SecurityHistory(reference:prior)
                    history.failureLimit=rules.failures
                    events=history.observe(sample)
                    if server.includeMetrics,let interval {
                        if let metrics {
                            try self.archive.append(metrics,scope)
                        }
                        server.metricIssue=metrics==nil
                        events+=server.metrics.sample(metrics,rules:rules,interval:interval)
                    }
                    try self.archive.cleanup(at:.now)
                    try self.archive.transaction {
                        if prior != history.baseline {
                            try self.archive.put(scope.id+"/files",history.baseline)
                            try self.archive.record(scope,history.baseline.keys.filter { prior[$0]==nil }.map { "First reference · "+$0.rawValue })
                        }
                        try self.archive.record(scope,events.map(\.label))
                    }
                    server.history=history
                    server.lastUpdate = .now
                } catch {
                    server.metrics=MetricEvaluator()
                    server.problem="Local history unavailable. No reference was replaced. Check storage and permissions."
                    events=server.history.observe(nil)
                }
                for event in events {
                    ActivityLog.shared.record(.ssh,"Security · "+event.label,target.host.logTarget,server.history.failed ? .failed : .info)
                }
                if interval != nil && !events.isEmpty {
                    self.notify(project,id,events:events,body:server.history.failed ? "Couldn’t check a watched server. Open Security for details." :
                        "A watched server needs review. Open Security for details.")
                }
                guard let interval else {
                    self.servers[id]=server
                    self.jobs[id]=nil
                    return
                }
                let delay=max(interval,min(600,60 << min(failures,4)))
                let seconds=max(1,Double(delay)-max(0,Date.now.timeIntervalSince(started)))
                server.next=Date.now.addingTimeInterval(seconds)
                self.servers[id]=server
                do { try await Task.sleep(for:.seconds(seconds)) } catch { return }
            }
        }
        jobs[id]=Job(gate:gate,task:task)
    }

    func stop(_ id:UUID) {
        guard let job=jobs.removeValue(forKey:id) else { return }
        job.cancel()
        if var server=servers[id] {
            let action=server.interval==nil ? "Cancelled security check" : "Stopped security watch"
            ActivityLog.shared.record(.ssh,action,server.target.host.logTarget,.stopped)
            server.busy=false; server.interval=nil; server.next=nil
            server.includeMetrics=false; server.metrics=MetricEvaluator(); server.metricIssue=false
            servers[id]=server
        }
    }
    func discardManualChecks() {
        for id in Array(servers.keys) where servers[id]?.interval==nil {
            stop(id)
            servers[id]=nil
        }
    }
    func close() {
        closed=true
        for id in Array(jobs.keys) { stop(id) }
        servers.removeAll()
    }
    func accept(_ id:UUID,reading:Date) {
        guard let server=servers[id], server.history.date==reading, !server.busy,
              !server.history.failed,server.history.changed else { return }
        guard let scope=server.scope else { return }
        var accepted=server.history
        accepted.acceptChanges()
        do {
            try archive.transaction {
                guard try archive.reference(scope)==server.history.baseline else { throw WatchStore.Problem.damaged }
                let changes=accepted.baseline.keys.filter { accepted.baseline[$0] != server.history.baseline[$0] }
                try archive.put(scope.id+"/files",accepted.baseline)
                try archive.record(scope,changes.map { "Accepted new reference · "+$0.rawValue })
            }
            servers[id]?.history=accepted
            servers[id]?.lastUpdate = .now
        } catch { warning="Unable to save this reference. Check storage and run a fresh check."; return }
        ActivityLog.shared.record(.ssh,"Accepted security reference changes",server.target.host.logTarget)
    }

    func liveEvents(_ events:[SecurityEvent],project:UUID,target:ResourceHost) {
        guard !events.isEmpty else { return }
        for event in events { ActivityLog.shared.record(.ssh,"Monitor · "+event.label,target.host.logTarget) }
        notify(project,target.id,events:events,body:"A monitor rule changed state. Open Monitor for details.")
    }
    func enableAlerts(_ enabled:Bool) {
        guard !closed,!requesting else { return }
        warning=nil
        guard enabled else { alerts=false; return }
        requesting=true
        Task {
            defer { requesting=false }
            let allowed=try? await UNUserNotificationCenter.current().requestAuthorization(options:[.alert])
            guard !closed else { return }
            alerts=allowed==true
            if !alerts { warning="Allow Shurongo in System Settings → Notifications to receive banners." }
        }
    }
    var channels=SecurityChannels.shared
    private func notify(_ project:UUID,_ id:UUID,events:[SecurityEvent],body:String) {
        guard !closed else { return }
        channels.publish(project:project,events:events)
        #if PROJECT_TEST
        if let testNotice { testNotice(id,body); return }
        #endif
        guard alerts,!closed else { return }
        let content=UNMutableNotificationContent()
        content.title="Shurongo Security"
        content.body=body
        let key="shurongo.security."+session.uuidString+"."+id.uuidString
        let request=UNNotificationRequest(identifier:key,content:content,trigger:nil)
        UNUserNotificationCenter.current().add(request) { [weak self] error in
            if error != nil { Task { @MainActor in self?.warning="Alert delivery failed. Check System Settings → Notifications." } }
        }
    }
    static func open(_ key:String) {
        let parts=key.components(separatedBy:".")
        guard parts.count==4,let owner=UUID(uuidString:parts[2]),let host=UUID(uuidString:parts[3]) else { return }
        SecurityBackground.shared.open(session:owner,host:host)
    }
}
#endif
