import Foundation
import Darwin

@main struct TunnelSmoke {
    static func packet(_ body:[UInt8]) -> [UInt8] { [UInt8(body.count),0,0,0]+body }
    static func receive(_ bytes:[UInt8],keepOpen:Bool = false) -> MySQLCheck.Result {
        var pair = [Int32](repeating:-1,count:2)
        precondition(socketpair(AF_UNIX,SOCK_STREAM,0,&pair) == 0)
        defer { close(pair[0]); close(pair[1]) }
        if !bytes.isEmpty { precondition(write(pair[0],bytes,bytes.count) == bytes.count) }
        if !keepOpen { shutdown(pair[0],SHUT_WR) }
        let result = MySQLCheck.receive(pair[1],deadline:DispatchTime.now().uptimeNanoseconds+60_000_000)
        var reply:UInt8 = 0
        precondition(recv(pair[0],&reply,1,MSG_DONTWAIT) == -1 && errno == EAGAIN)
        return result
    }
    static func greetings() {
        var hello:[UInt8] = [10]+Array("8.4.0".utf8)+[0,1,0,0,0]
        hello += Array("12345678".utf8)+[0,255,255,45,2,0,255,129,21]
        hello += Array(repeating:0,count:10)
        hello += Array("123456789012\0caching_sha2_password\0".utf8)
        precondition(receive(packet(hello)) == .greeting)
        // Rebuild the header so the frame is complete even when the name is not.
        let prefix = Array(hello.dropLast("caching_sha2_password".utf8.count + 1))
        let badNames:[[UInt8]] = [[], [0], [1], [99], [255], [1,0], [128,0,42,1],
                                  [99,0,42,0], Array("caching_sha2_password".utf8)]
        for name in badNames { precondition(receive(packet(prefix + name)) == .unknown) }
        let native = Array("mysql_native_password".utf8) + [UInt8(0)]
        precondition(receive(packet(prefix + native)) == .greeting)
        print("PASS B7-08 complete frames with missing, malformed and unterminated plugin names")
        precondition(receive(packet([255,16,4,69])) == .error)
        precondition(receive(packet([10,0,1])) == .unknown)
        precondition(receive([0,16,1,0]) == .unknown)
        precondition(receive([0,0,0,0]) == .unknown)
        precondition(receive([3,0,0,1,10,0,1]) == .unknown)
        precondition(receive(Array(packet(hello).dropLast())) == .unknown)
        precondition(receive([]) == .unreachable)
        precondition(receive([3,0],keepOpen:true) == .timeout)
        precondition(receive([],keepOpen:true) == .timeout)
        hello[19] = 1  // Corrupt the required zero filler after the scramble.
        precondition(receive(packet(hello)) == .unknown)
        print("PASS B7-08 bounded socket reads, greeting, error, malformed, partial, closed, timeout and zero client bytes")
    }

    @MainActor static func main() throws {
        signal(SIGPIPE,SIG_IGN)
        greetings()
        func spin(_ seconds:Double) { RunLoop.current.run(until:Date().addingTimeInterval(seconds)) }
        func wait(_ condition:()->Bool,line:UInt = #line) {
            let limit = Date().addingTimeInterval(3)
            while !condition() && Date() < limit { spin(0.01) }
            precondition(condition(),"Timed out at line \(line)")
        }
        let owner = UUID(), other = UUID()
        var host = Host(name:"Jump",address:"test@jump.example",port:"2222")
        let raw = """
        [{"id":"00000000-0000-0000-0000-000000000001","hostID":"\(host.id)","name":"MySQL","database":true,"rule":{"kind":"Local","listen":"13306","destination":"db.example","port":"3306"}},
        {"id":"00000000-0000-0000-0000-000000000002","hostID":"\(host.id)","name":"Reverse","database":false,"rule":{"kind":"Remote","listen":"8080","destination":"localhost","port":"8000"}},
        {"id":"00000000-0000-0000-0000-000000000003","hostID":"\(owner)","name":"Proxy","database":false,"rule":{"kind":"SOCKS","listen":"1080","destination":"localhost","port":""},"server":{"id":"\(owner)","name":"Inline","address":"user@inline.example","port":"","group":"","favorite":false}}]
        """
        var saved = Tunnel.decode(Data(raw.utf8))
        let manager = TunnelManager()
        var events = [TunnelEvent]()
        manager.event = { _,event in events.append(event) }
        var uses = [UUID]()
        manager.recordUse = { uses.append($0) }
        manager.saved = { saved }
        manager.hosts = { [host] }
        manager.portStatus = { _ in .free }
        manager.jitter = { $0 }
        manager.delay = { _ in try await Task.sleep(for:.milliseconds(30)) }
        precondition(saved.count == 3 && saved.allSatisfy { $0.keepRunning == nil && $0.reconnect == nil && !$0.checksMySQL && $0.pinned == nil })
        precondition(!manager.busy && saved.map(\.rule.kind) == [.local,.remote,.dynamic])
        let roundtrip = try JSONEncoder().encode(saved)
        precondition(Tunnel.decode(roundtrip) == saved && saved[2].server?.id == owner)
        print("PASS B7-01 Beta 6 linked and inline rules preserve IDs, ports and routes, no starts or inferred checks")

        enum Mode { case healthy, loss }
        var mode = Mode.healthy
        var starts:[(String,Bool)] = []
        manager.launch = { server,background in
            starts.append((server.forwarding!.listen,background))
            let fixture = mode
            return try SSHRun(fixture:{ token in
                let command:String
                switch fixture {
                case .healthy: command = "printf %s "+token+"; exec /bin/sleep 30"
                case .loss: command = "printf %s "+token+"; sleep 0.08; echo 'client_loop: send disconnect: Broken pipe'; exit 1"
                }
                return ["/bin/sh","-c",command]
            })
        }
        let old = saved[0]
        manager.start(old,owner:nil)
        precondition(starts.isEmpty)
        saved[0].keepRunning = true
        saved[0].reconnect = true
        saved[0].check = .mysql
        saved[0].pinned = true
        let db = saved[0],id = db.id
        let copy = ConnectionCopies(hosts:[host],files:[],tunnels:saved).tunnel(db)
        precondition(copy.id != id && copy.pinned != true && !manager.active(copy.id))
        var invalid = copy
        invalid.rule.listen = "65536"
        var draft = copy
        let created = try manager.updating(draft,in:saved,using:[host],start:false)
        draft.name = "Edited database"
        let edited = try manager.updating(draft,in:Tunnel.decode(created),using:[host],start:false)
        precondition(Tunnel.decode(edited).last == draft)
        let removed = try manager.removing(draft.id,from:Tunnel.decode(edited))
        precondition(Tunnel.decode(removed) == saved)
        do {
            _ = try manager.updating(invalid,in:saved,using:[host],start:false)
            fatalError("Invalid port accepted")
        } catch is Failure {}
        saved.append(invalid)
        manager.start(invalid,owner:owner)
        precondition(manager.runs[invalid.id]?.attention == .missing && starts.isEmpty)
        manager.stop(invalid.id)
        saved.removeLast()
        manager.hosts = { [] }
        manager.start(db,owner:owner)
        precondition(manager.runs[id]?.attention == .missing && starts.isEmpty && saved.count == 3)
        manager.hosts = { [host] }
        manager.start(old,owner:other)
        precondition(starts.isEmpty)
        print("PASS B7-02 duplicate stopped, stale start rejected, invalid port and missing host isolated")
        manager.start(db,owner:owner)
        manager.start(db,owner:other)
        manager.start(db,owner:nil)
        manager.start(db,owner:owner)
        wait { manager.runs[id]?.running == true }
        precondition(starts.count == 1 && uses == [id])
        do {
            _ = try manager.updating(db,in:saved,using:[host],start:false)
            fatalError("Active edit accepted")
        } catch is Failure {}
        manager.start(saved[1],owner:owner)
        manager.start(saved[2],owner:other)
        wait { manager.runs.values.filter { $0.running }.count == 3 }
        manager.close(owner)
        wait { !manager.active(saved[1].id) }
        precondition(manager.runs[id]?.running == true && manager.runs[id]?.owner == nil && manager.active(saved[2].id))
        manager.close(other)
        wait { !manager.active(saved[2].id) }
        manager.start(saved[2],owner:nil,untilQuit:true)
        wait { manager.runs[saved[2].id]?.running == true }
        manager.sleep(); manager.wake(); manager.wake()
        manager.network(false); manager.network(true)
        precondition(starts.count == 4 && starts.last!.1 && manager.active(id))
        print("PASS B7-03/04 one child per ID, owner close, opt-in background, one-run menu choice and healthy wake")
        var checks = 0
        manager.inspect = { port in
            precondition(port == 13306)
            checks += 1
            try? await Task.sleep(for:.milliseconds(50))
            return .init(result:.unreachable,milliseconds:52,date:Date())
        }
        manager.check(saved[2].id)
        manager.check(id); manager.check(id)
        wait { manager.runs[id]?.report != nil }
        precondition(checks == 1 && manager.runs[id]?.running == true && starts.count == 4)
        manager.sleep()
        precondition(manager.runs[id]?.report == nil)
        manager.wake()
        manager.check(id)
        wait { checks == 2 }
        manager.stop(id); manager.stop(saved[2].id)
        manager.start(db,owner:other)
        wait { !manager.busy }
        manager.start(db,owner:other)
        wait { manager.runs[id]?.running == true }
        spin(0.08)
        precondition(manager.runs[id]?.report == nil && starts.count == 5)
        manager.stop(id)
        wait { !manager.busy }
        print("PASS B7-08 explicit local checks only, no SSH restart on failed check and no stale reports after sleep or stop")

        func drop() {
            manager.network(false)
            mode = .loss
            manager.start(db,owner:owner)
            wait { manager.runs[id]?.recovering == true }
            precondition(manager.busy && manager.runs[id]?.nextRetry == nil)
            mode = .healthy
        }
        events.removeAll()
        drop()
        let count = starts.count
        manager.network(true); manager.wake(); manager.wake()
        wait { manager.runs[id]?.running == true }
        precondition(starts.count == count+1 && starts.last!.1 && starts.last!.0 == "13306")
        manager.stop(id)
        wait { !manager.busy }
        precondition(events == [.connected,.interrupted,.restored,.stopped])
        print("PASS tunnel lifecycle emits one interruption and restoration across repeated wake callbacks")
        mode = .loss
        manager.start(saved[1],owner:owner)
        wait { manager.runs[saved[1].id]?.attention == .network }
        manager.stop(saved[1].id)
        precondition(uses.filter { $0 == id }.count == 3)
        print("PASS tunnel usage recorded only once per successful start, including recovery")
        print("PASS B7-05 offline deferral, same configured endpoint after repeated wake and recovery disabled")
        drop()
        manager.network(true)
        precondition(manager.runs[id]?.nextRetry != nil)
        manager.stop(id)
        let stoppedAt = starts.count
        manager.wake(); manager.wake(); spin(0.1)
        precondition(starts.count == stoppedAt && !manager.busy)
        drop()
        let afterRemove = try manager.removing(id,from:saved)
        let removedAt = starts.count
        manager.network(true); manager.wake(); spin(0.1)
        precondition(!manager.busy && starts.count == removedAt && !Tunnel.decode(afterRemove).contains { $0.id == id })
        drop()
        host.port = "2022"
        manager.network(true)
        wait { manager.runs[id]?.attention == .changed }
        host.port = "2222"
        drop()
        manager.portStatus = { _ in .busy }
        manager.network(true)
        wait { manager.runs[id]?.attention == .port }
        manager.portStatus = { _ in .free }
        events.removeAll()
        drop()
        var schedule:[Double] = []
        manager.jitter = { schedule.append($0); return 0.01 }
        manager.launch = { server,background in
            precondition(background && server.forwarding?.listen == "13306")
            return try SSHRun(fixture:{ _ in ["/bin/sh","-c","echo 'Connection timed out'; exit 1"] })
        }
        precondition(!TunnelManager().busy)
        manager.network(true)
        wait { manager.runs[id]?.attention == .exhausted }
        precondition(schedule == [2,5,10,20,30])
        precondition(events == [.connected,.interrupted,.attention(.exhausted)])
        print("PASS five attempts produce one interruption and one final attention event")
        manager.launch = { _,_ in try SSHRun(fixture:{ ["/bin/sh","-c","printf %s "+$0+"; exec /bin/sleep 30"] }) }
        manager.start(db,owner:owner)
        wait { manager.runs[id]?.running == true }
        manager.quit()
        wait { !manager.busy }
        precondition(events.last == .connected)
        manager.start(db,owner:owner); manager.wake()
        precondition(!manager.busy)
        print("PASS B7-06/09 stop beats retry, changed host, busy port, five delays, manual retry and confirmed quit")

        let args = try db.launch(using:[host]).tunnelArguments(LoginSignal(),background:true)
        precondition(args.contains("-oStrictHostKeyChecking=yes") && !args.contains("-oStrictHostKeyChecking=ask") && args.contains("-oBatchMode=yes"))
        precondition(TunnelIssue.classify("REMOTE HOST IDENTIFICATION HAS CHANGED!") == .trust)
        precondition(TunnelIssue.classify("Permission denied (password).") == .login)
        precondition(TunnelIssue.classify("channel 3: open failed: connect failed: Connection refused") == .unknown)
        precondition(TunnelIssue.classify("channel 3: open failed: connect failed: Connection refused\nBroken pipe") == .network)
        let ssh = Process(), output = Pipe()
        ssh.executableURL = URL(fileURLWithPath:args[0])
        ssh.arguments = ["-G","-F","/dev/null"] + Array(args.dropFirst())
        ssh.standardOutput = output
        ssh.standardError = FileHandle.nullDevice
        try ssh.run()
        let config = String(decoding:output.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        ssh.waitUntilExit()
        precondition(ssh.terminationStatus == 0 && config.contains("batchmode yes") &&
            (config.contains("stricthostkeychecking true") || config.contains("stricthostkeychecking yes")) &&
            config.contains("exitonforwardfailure yes") && config.contains("13306"))
        print("PASS B7-07 installed OpenSSH accepts noninteractive strict host checking and the original listener")
        precondition(TunnelIssue.classify("administratively prohibited") == .permission)
        let auth = TunnelManager()
        auth.saved = { saved }; auth.hosts = { [host] }; auth.portStatus = { _ in .free }
        var attempts = 0
        var command = ""
        auth.launch = { _,_ in
            attempts += 1
            return try SSHRun(fixture:{ _ in ["/bin/sh","-c",command] })
        }
        let history = ActivityLog.shared
        let before = history.events.count
        history.enabled = false
        for (fixture,issue) in [("stty -echo; printf 'Verification code: '; read value",TunnelIssue.login),
                               ("printf 'Are you sure you want to continue connecting (yes/no)? '; read value",.trust),
                               ("echo 'Permission denied'; exit 1",.login),("echo 'Connection timed out'; exit 1",.network)] {
            command = fixture
            auth.start(db,owner:nil)
            wait { auth.runs[id]?.attention == issue }
        }
        precondition(history.events.count == before && attempts == 4)
        history.enabled = true
        command = "echo 'sample-private-message'; exit 1"
        auth.start(db,owner:nil)
        wait { auth.runs[id]?.attention == .unknown }
        precondition(!history.events.contains { $0.target.contains("private") || $0.action.contains("private") })
        print("PASS B7-07/10 background trust and MFA stop, denied and unknown startup require attention, Activity pause and redaction")
    }
}
