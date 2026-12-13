import Foundation
import Darwin

@main struct ShellSmoke {
    @MainActor static func main() throws {
        signal(SIGPIPE,SIG_IGN)
        try checkActivity()
        func waitFor(_ condition:()->Bool) {
            let deadline = Date().addingTimeInterval(4)
            while !condition() && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.02)) }
            precondition(condition())
        }
        let local = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:local,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:local) }
        try Data().write(to:local.appendingPathComponent("local.txt"))
        let pane = Browser(local.path)
        let remote = Location(provider:.sftp,account:"fixture.invalid",path:local.path)
        pane.navigate(remote)
        pane.disconnect()
        waitFor { !pane.loading }
        precondition(pane.location.provider == .local && pane.location.path == local.path && pane.error.isEmpty)
        precondition(pane.rows.map(\.name) == ["local.txt"] && pane.previous.isEmpty && pane.nextLocations.isEmpty)
        pane.navigate(remote)
        waitFor { !pane.loading }
        precondition(pane.location == remote && pane.error.isEmpty)
        pane.disconnect()
        waitFor { !pane.loading }
        precondition(pane.location.provider == .local && pane.previous.isEmpty)
        let server = Host(address:"fixture.invalid",port:"2222",forwarding:Forward(listen:"15432",port:"5432"),filesFolder:local.path,terminalFolder:"/tmp")
        try pane.browse(server)
        waitFor { !pane.loading }
        precondition(pane.error.isEmpty && pane.location.sftpPort == 2222 && pane.location.path == local.path)
        precondition(pane.rows.map(\.name) == ["local.txt"])
        let session = pane.location.fileLink!.run
        let socket = pane.location.fileLink!.socket
        let serialized = try JSONEncoder().encode(pane.location)
        precondition(!String(decoding:serialized,as:UTF8.self).contains(socket))
        let child = pane.location.entering("test")
        precondition(child.fileLink?.run === session)
        try pane.location.makeFolder("fixture-dir")
        precondition(fm.fileExists(atPath:local.appendingPathComponent("fixture-dir").path))
        pane.disconnect()
        waitFor { !pane.loading }
        precondition(pane.location.fileLink == nil && pane.location.provider == .local)
        withExtendedLifetime(child) { precondition(session.phase == .running) }
        try pane.browse(server)
        let other = pane.location.fileLink!.run
        pane.disconnect()
        waitFor { !pane.loading && other.phase == .stopped }
        precondition(pane.location.provider == .local && pane.error.isEmpty)
        let events = ActivityLog.shared.events
        precondition(events.contains { $0.area == .files && $0.action == "Opened file location" && $0.outcome == .success })
        precondition(events.first?.outcome == .stopped && events.allSatisfy { !$0.target.contains(local.path) })
        print("PASS SFTP browser activity events and local path exclusion")
        print("PASS saved SSH host opens SFTP in selected folder, attached transfer retains login, disconnect cancels pending authentication")
        let listing = ListingControl()
        listing.cancel()
        do {
            _ = try Location(provider:.s3).list(control:listing)
            fatalError("Cancelled S3 listing should not start")
        } catch is CancellationError {}
        print("PASS disconnect while loading and after SFTP listing, local folder restoration and S3 listing cancellation")
        let run = try SSHRun(fixture:{ token in
            ["/bin/sh","-c","printf 'Are you sure you want to continue connecting (yes/no)? '; read answer; test x$answer = xyes || exit 1; stty -echo; printf 'Password: '; read value; stty echo; test x$value = xfixture || exit 1; printf %s "+token+"; exec /bin/sleep 20"]
        })
        waitFor { run.confirmHost }
        run.reply("yes")
        waitFor { run.secretPrompt }
        run.reply("fixture")
        waitFor { run.phase == .running }
        precondition(!run.message.contains("fixture") && !run.needsReply)
        run.stop()
        run.stop()
        waitFor { run.phase == .stopped }
        let failed = try SSHRun(fixture:{ _ in ["/bin/sh","-c","echo 'Port in use'; exit 1"] })
        waitFor { failed.phase == .failed }
        precondition(failed.message.contains("Port in use"))
        let cancelled = try SSHRun(fixture:{ _ in ["/bin/sleep","30"] })
        cancelled.stop()
        waitFor { cancelled.phase == .stopped }
        print("PASS tunnel host verification, hidden reply, running, stop, failure and cancel")
        let shell = Shell()
        var transcript = Data()
        var finished = false
        try shell.start(args:["/bin/sh","-i"],directory:"/tmp",cols:86,rows:30,output:{ transcript.append($0) },ended:{ status in
            precondition(status == 0)
            finished = true
        })
        shell.resize(94,32)
        shell.send("stty size; printf 'shurongo-%d\\n' 123; exit\n")
        let until = Date().addingTimeInterval(5)
        while !finished && Date() < until { RunLoop.current.run(until:Date().addingTimeInterval(0.05)) }
        let text = String(decoding:transcript,as:UTF8.self)
        precondition(finished && text.contains("32 94") && text.contains("shurongo-123"),text)
        print("PASS interactive PTY input, output, resize and exit")
        let ssh = Shell()
        var login = LoginSignal()
        var result:Int32?
        let args = ["/usr/bin/ssh","-F","/dev/null","-oBatchMode=yes","-oProxyCommand=/usr/bin/false"] + login.options + ["fixture.invalid"]
        try ssh.start(args:args,directory:"/tmp",cols:80,rows:24,output:{ _ = login.consume($0) },ended:{ result = $0 })
        let timeout = Date().addingTimeInterval(4)
        while result == nil && Date() < timeout { RunLoop.current.run(until:Date().addingTimeInterval(0.02)) }
        precondition(result != nil && result != 0 && !login.connected)
        print("PASS offline OpenSSH failure exits without signaling connected")
        for script in ["trap '' HUP; echo started; while :; do :; done","echo started; exec /bin/sleep 30"] {
            let blocked = Shell()
            var stopped = 0, ready = false
            try blocked.start(args:["/bin/sh","-c",script],directory:"/tmp",cols:80,rows:24,output:{ bytes in
                if String(decoding:bytes,as:UTF8.self).contains("started") { ready = true }
            },ended:{ _ in stopped += 1 })
            let deadline = Date().addingTimeInterval(4)
            while !ready && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.02)) }
            blocked.stop()
            blocked.stop()
            while stopped == 0 && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.02)) }
            precondition(ready && stopped == 1)
        }
        print("PASS disconnect, repeated stop, and forced cleanup of an unresponsive PTY child")
    }
}
