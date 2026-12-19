import Foundation
import Observation

enum TunnelEvent:Equatable {
    case connected, interrupted, restored, stopped, attention(TunnelIssue)
}

enum TunnelIssue:String {
    case login = "Sign in from Port forwarding"
    case trust = "Review the SSH host fingerprint"
    case changed = "SSH host or identity changed. Review the connection."
    case port = "Local port in use. Edit the Mac port or free it."
    case permission = "Forwarding denied. Review permissions."
    case missing = "Check the saved host, identity and ports."
    case network = "SSH connection lost"
    case exhausted = "Five reconnect attempts failed. Retry when ready."
    case unknown = "SSH stopped unexpectedly. Review the connection."

    static func classify(_ message:String) -> Self {
        // Destination failures are channel diagnostics. They say nothing about
        // the SSH transport and can precede a later, unrelated exit.
        let text = message.lowercased().split(whereSeparator:\.isNewline)
            .filter { !$0.hasPrefix("channel ") && !$0.contains("open failed: connect failed:") }
            .joined(separator:"\n")
        func contains(_ terms:[String]) -> Bool { terms.contains { text.contains($0) } }
        if contains(["host key verification","host identification has changed","fingerprint","strict checking","offending key"]) { return .trust }
        if contains(["administratively prohibited","forwarding failed","operation not permitted"]) ||
            (text.contains("bind") && text.contains("permission denied")) { return .permission }
        if contains(["address already in use","cannot listen to port"]) { return .port }
        if contains(["permission denied","authentication failed","authentication failures","password:","verification code","passphrase","keyboard-interactive"]) { return .login }
        if contains(["connection timed out","timeout, server","connection reset by peer","broken pipe",
                     "network is unreachable","network is down","no route to host","connection refused",
                     "connection closed by remote host","closed by remote host","operation timed out","connection reset by "]) {
            return .network
        }
        return .unknown
    }
}

// A replacement entry has its own identity. A callback must match both that
// entry and its current child process or scheduled operation before committing.
@MainActor @Observable final class TunnelRun {
    let tunnel:Tunnel
    var owner:UUID?
    var child:SSHRun?
    var attention:TunnelIssue?
    var attempt = 0
    var recovering = false
    var nextRetry:Date?
    var report:MySQLCheck.Report?
    var checking = false
    fileprivate var route:Route?
    fileprivate var background = false
    fileprivate var stopping = false
    fileprivate var denied:TunnelIssue?
    fileprivate var connected = false
    @ObservationIgnored fileprivate var retry:Task<Void,Never>?
    @ObservationIgnored fileprivate var probe:Task<Void,Never>?
    @ObservationIgnored fileprivate var ticket = UUID()
    @ObservationIgnored fileprivate var checkID = UUID()
    init(_ tunnel:Tunnel,owner:UUID?) { self.tunnel = tunnel; self.owner = owner }

    struct Route:Equatable {
        let address:String
        let port:String
        let identity:UUID?
        let keyPath:String?
        let keychain:Bool?
        let digest:Data?
        init(_ host:Host,verify:Bool) throws {
            address = host.address
            port = host.port
            identity = host.identityID
            if let id = identity {
                let key = try SSHIdentity.resolve(id)
                keyPath = key.path
                keychain = key.useKeychain
                digest = Data(key.fingerprint.utf8)
            } else {
                keyPath = host.keyPath
                keychain = host.keychain
                digest = verify ? try host.keyPath.map(SSHIdentity.digest) : nil
            }
        }
    }
    var active:Bool { child != nil || recovering }
    var isStopping:Bool { stopping || child?.phase == .stopping }
    var running:Bool { child?.phase == .running && !stopping }
    var needsReply:Bool { child?.needsReply == true && !background }
    var status:String {
        if isStopping { return "Stopping…" }
        if needsReply { return "Sign in" }
        if attention != nil { return "Attention" }
        if running { return "SSH connected" }
        if recovering { return "Retrying" }
        return child == nil ? "Stopped" : "Starting"
    }
    var detail:String? {
        if let attention { return attention.rawValue }
        guard recovering else { return nil }
        let label = "Reconnecting · attempt \(attempt + (child == nil ? 1 : 0)) of 5"
        if let nextRetry { return label+" · "+nextRetry.formatted(date:.omitted,time:.standard) }
        return child == nil ? "Waiting for network" : label
    }
}

@MainActor @Observable final class TunnelManager {
    static let shared = TunnelManager()
    private(set) var runs:[UUID:TunnelRun] = [:]
    var busy:Bool { runs.values.contains { $0.active } }
    private var online = true
    private var sleeping = false
    private var quitting = false
    private static let delays:[Double] = [2,5,10,20,30]
    @ObservationIgnored var changed:()->Void = {}
    @ObservationIgnored var event:(UUID,TunnelEvent)->Void = { _,_ in }
    @ObservationIgnored var saved:()->[Tunnel] = Tunnel.saved
    @ObservationIgnored var hosts:()->[Host] = Host.saved
    @ObservationIgnored var recordUse:(UUID)->Void = { id in
        ConnectionArrangement.record(id,known:Set(Tunnel.saved().map(\.id)),storage:ConnectionArrangement.tunnelStorage)
    }
    @ObservationIgnored var portStatus:(UInt16)->LocalPort.Status = LocalPort.status
    @ObservationIgnored var launch:(Host,Bool)throws->SSHRun = { try SSHRun(host:$0,background:$1) }
    @ObservationIgnored var now:()->Date = Date.init
    @ObservationIgnored var jitter:(Double)->Double = { $0 * Double.random(in:0.9...1.1) }
    @ObservationIgnored var delay:(Double)async throws->Void = { try await Task.sleep(for:.seconds($0)) }
    @ObservationIgnored var inspect:(UInt16)async->MySQLCheck.Report = { await MySQLCheck.check(port:$0) }

    func active(_ id:UUID) -> Bool { runs[id]?.active == true }
    private func current(_ entry:TunnelRun) -> Bool { runs[entry.tunnel.id] === entry }
    private func log(_ entry:TunnelRun,_ message:String,_ outcome:ActivityEvent.Outcome = .info) {
        ActivityLog.shared.record(.tunnels,message,entry.tunnel.logTarget,outcome)
    }

    func updating(_ tunnel:Tunnel,in records:[Tunnel],using hosts:[Host],start:Bool) throws -> Data {
        guard !active(tunnel.id) else { throw Failure("Stop this tunnel before changing it.") }
        _ = try tunnel.launch(using:hosts)
        if start,tunnel.rule.kind != .remote,let port = UInt16(tunnel.rule.listen),portStatus(port) == .busy {
            throw Failure("Port "+String(port)+" is in use. Choose another Mac port or save without starting.")
        }
        var updated = records
        if let index = updated.firstIndex(where:{ $0.id == tunnel.id }) { updated[index] = tunnel }
        else { updated.append(tunnel) }
        return try JSONEncoder().encode(updated)
    }
    func removing(_ id:UUID,from records:[Tunnel]) throws -> Data {
        let data = try JSONEncoder().encode(records.filter { $0.id != id })
        stop(id)
        return data
    }

    func start(_ tunnel:Tunnel,owner:UUID?,untilQuit:Bool = false) {
        guard !quitting,!active(tunnel.id),owner != nil || tunnel.keepRunning == true || untilQuit,
              saved().first(where:{ $0.id == tunnel.id }) == tunnel else { return }
        let entry = TunnelRun(tunnel,owner:owner)
        runs[tunnel.id] = entry
        begin(entry,background:owner == nil)
    }

    private func begin(_ entry:TunnelRun,background:Bool) {
        let tunnel = entry.tunnel
        guard !quitting,current(entry),!entry.stopping,entry.child == nil else { return }
        guard saved().first(where:{ $0.id == tunnel.id }) == tunnel else { fail(entry,.changed); return }
        do {
            let host = try tunnel.launch(using:hosts())
            let route = try TunnelRun.Route(host,verify:tunnel.reconnect == true)
            if let previous = entry.route,previous != route { fail(entry,.changed); return }
            entry.route = route
            if tunnel.rule.kind != .remote,let port = UInt16(tunnel.rule.listen),portStatus(port) == .busy {
                fail(entry,.port)
                return
            }
            let child = try launch(host,background)
            entry.child = child
            entry.background = background
            log(entry,entry.recovering ? "Reconnecting tunnel" : "Starting tunnel")
            child.changed = { [weak self,weak entry,weak child] phase in
                guard let self,let entry,let child,self.current(entry),entry.child === child else { return }
                self.transition(entry,child,phase)
            }
            child.challenge = { [weak self,weak entry,weak child] in
                guard let self,let entry,let child,self.current(entry),entry.child === child else { return }
                if entry.background || entry.owner == nil {
                    entry.denied = child.confirmHost ? .trust : .login
                    child.stop()
                }
                self.changed()
            }
            changed()
        } catch { fail(entry,entry.route == nil ? .missing : .changed) }
    }

    private func transition(_ entry:TunnelRun,_ child:SSHRun,_ phase:SSHRun.Phase) {
        defer { changed() }
        switch phase {
        case .running:
            clearCheck(entry)
            let restored = entry.recovering
            if !entry.connected { recordUse(entry.tunnel.id) }
            entry.connected = true
            entry.attempt = 0
            entry.recovering = false
            log(entry,"SSH tunnel connected",.success)
            event(entry.tunnel.id,restored ? .restored : .connected)
        case .stopping:
            clearCheck(entry)
        case .failed,.stopped:
            entry.child = nil
            clearCheck(entry)
            if entry.stopping || quitting {
                runs.removeValue(forKey:entry.tunnel.id)
                log(entry,"Tunnel stopped",.stopped)
                if !quitting && entry.connected { event(entry.tunnel.id,.stopped) }
            } else if let denied = entry.denied {
                fail(entry,denied)
            } else if phase == .stopped {
                runs.removeValue(forKey:entry.tunnel.id)
                log(entry,"Tunnel stopped",.stopped)
            } else {
                let reason = TunnelIssue.classify(child.message)
                if reason == .network,entry.connected,entry.tunnel.reconnect == true {
                    if entry.attempt >= Self.delays.count { fail(entry,.exhausted); return }
                    if !entry.recovering { event(entry.tunnel.id,.interrupted) }
                    entry.recovering = true
                    log(entry,"SSH transport lost",.failed)
                    schedule(entry)
                } else { fail(entry,reason) }
            }
        case .starting: break
        }
    }

    private func fail(_ entry:TunnelRun,_ reason:TunnelIssue) {
        entry.attention = reason
        entry.recovering = false
        log(entry,"Tunnel needs attention",.failed)
        event(entry.tunnel.id,.attention(reason))
        changed()
    }
    private func cancelRetry(_ entry:TunnelRun) {
        entry.ticket = UUID()
        entry.retry?.cancel()
        entry.retry = nil
        entry.nextRetry = nil
    }
    private func schedule(_ entry:TunnelRun) {
        guard !quitting,!sleeping,online,current(entry),entry.recovering,!entry.stopping,
              entry.retry == nil,entry.child == nil,entry.attempt < Self.delays.count else { return }
        let seconds = jitter(Self.delays[entry.attempt])
        let ticket = UUID()
        entry.ticket = ticket
        entry.nextRetry = now().addingTimeInterval(seconds)
        let wait = delay
        entry.retry = Task { [weak self,weak entry] in
            do { try await wait(seconds) } catch { return }
            guard !Task.isCancelled,let self,let entry,self.current(entry),entry.ticket == ticket,
                  self.online,!self.sleeping,entry.recovering,!entry.stopping else { return }
            entry.retry = nil
            entry.nextRetry = nil
            entry.attempt += 1
            self.begin(entry,background:true)
        }
    }
    func network(_ available:Bool) {
        online = available
        for entry in runs.values where entry.recovering {
            if online { schedule(entry) } else { cancelRetry(entry) }
        }
        changed()
    }
    func sleep() {
        sleeping = true
        for entry in runs.values { cancelRetry(entry); clearCheck(entry) }
        changed()
    }
    func wake() {
        sleeping = false
        network(online)
    }
    func close(_ owner:UUID) {
        for entry in Array(runs.values) where entry.owner == owner {
            entry.owner = nil
            if entry.tunnel.keepRunning != true { stop(entry.tunnel.id) }
            else if let child = entry.child,child.phase == .starting,!entry.background {
                // An interactive login cannot outlive its visible owner.
                entry.denied = child.confirmHost ? .trust : .login
                child.stop()
            }
        }
        changed()
    }
    func stop(_ id:UUID) {
        guard let entry = runs[id] else { return }
        entry.stopping = true
        cancelRetry(entry)
        clearCheck(entry)
        entry.recovering = false
        if let child = entry.child { child.stop() }
        else {
            runs.removeValue(forKey:id)
            log(entry,"Tunnel stopped",.stopped)
            if !quitting && entry.connected && entry.attention == nil { event(id,.stopped) }
        }
        changed()
    }
    func quit() {
        quitting = true
        for id in Array(runs.keys) { stop(id) }
    }
    func clearInactive(_ id:UUID) {
        if !active(id) { runs.removeValue(forKey:id) }
        changed()
    }
    private func clearCheck(_ entry:TunnelRun) {
        entry.checkID = UUID()
        entry.probe?.cancel()
        entry.probe = nil
        entry.checking = false
        entry.report = nil
    }
    func check(_ id:UUID) {
        guard !sleeping,!quitting,let entry = runs[id],entry.running,!entry.checking,
              entry.tunnel.checksMySQL,let port = UInt16(entry.tunnel.rule.listen),
              saved().first(where:{ $0.id == id }) == entry.tunnel else { return }
        clearCheck(entry)
        entry.checking = true
        let token = entry.checkID, inspect = inspect
        entry.probe = Task { [weak self,weak entry] in
            let report = await inspect(port)
            guard !Task.isCancelled,let self,let entry,self.current(entry),entry.running,
                  entry.checkID == token else { return }
            entry.checking = false
            entry.probe = nil
            entry.report = report
            self.log(entry,report.result.rawValue,report.result == .greeting ? .success : .failed)
            self.changed()
        }
        changed()
    }
}
