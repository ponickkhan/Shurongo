import Foundation
import Darwin

@main struct ShellSmoke {
    @MainActor static func main() throws {
        signal(SIGPIPE,SIG_IGN)
        try checkActivity()
        func waitFor(line:UInt = #line,_ condition:()->Bool) {
            let deadline = Date().addingTimeInterval(4)
            while !condition() && Date() < deadline { RunLoop.current.run(until:Date().addingTimeInterval(0.02)) }
            precondition(condition(),"Timed out waiting at line \(line)")
        }
        let local = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:local,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:local) }
        try Data().write(to:local.appendingPathComponent("local.txt"))
        let pane = Browser(local.path)
        var older = Entry("older",false), newer = Entry("newer",false)
        older.metadata.modified = Date(timeIntervalSince1970:1000)
        newer.metadata.modified = Date(timeIntervalSince1970:2000)
        pane.rows = [Entry("unknown",false),older,newer]
        pane.ordering = .newest
        precondition(pane.shown.map(\.name) == ["newer","older","unknown"])
        pane.ordering = .oldest
        precondition(pane.shown.map(\.name) == ["older","newer","unknown"])
        pane.ordering = .name
        pane.rows = []
        print("PASS file ordering by date in both directions with missing dates last")
        let remote = Location(provider:.sftp,account:"fixture.invalid",path:local.path)
        let check = try SFTP(remote)
        try check.checkFolder(local.path)
        do { try check.checkFolder(local.path+"/absent"); fatalError("Missing SFTP folder accepted") } catch {}
        check.stop()
        print("PASS read-only SFTP folder check and missing folder rejection")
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
        // Use a real local OpenSSH SFTP child, with an accelerated idle interval.
        // No TCP, saved credentials, remote login or system idle settings.
        do {
            let login = try FileLink(server)
            defer { login.run.stop() }
            waitFor { login.run.phase == .running }
            let cache = SFTPIdleChannel(interval:0.08)
            login.idle = cache
            var folder = remote
            folder.fileLink = login
            let first = ListingControl()
            _ = try folder.list(control:first)
            guard let process = cache.idleProcess,let before = cache.lastRequest else { fatalError("No idle channel") }
            first.cancel()
            waitFor { (cache.lastRequest ?? 0) >= before+3 }
            precondition(cache.idleProcess === process && process.isRunning)
            let gate = DownloadControl()
            do {
                let client = try SFTP(folder)
                try client.bind(gate)
                precondition(cache.idleProcess == nil)
                Thread.sleep(forTimeInterval:0.2)
                try client.checkFolder(local.path)
                precondition(cache.idleProcess == nil)
            }
            gate.set(paused:false,cancel:true)
            precondition(cache.idleProcess === process && process.isRunning)
            _ = try folder.list()
            precondition(cache.idleProcess === process)
            let active = ListingControl()
            do {
                let client = try SFTP(folder,listing:active)
                active.cancel()
                withExtendedLifetime(client) { precondition(cache.idleProcess == nil) }
            }
            waitFor { !process.isRunning }
            precondition(cache.idleProcess == nil)
            _ = try folder.list()
            guard let other = cache.idleProcess else { fatalError("Fresh subsystem unavailable") }
            precondition(other !== process)
            other.terminate()
            waitFor { !other.isRunning && cache.idleProcess == nil }
            Thread.sleep(forTimeInterval:0.2)
            precondition(cache.idleProcess == nil)
            cache.close()
        }
        print("PASS SFTP idle probes reuse one OpenSSH child, isolate cancellations and never reconnect after failure")
        try pane.browse(server)
        waitFor { !pane.loading }
        precondition(pane.error.isEmpty && pane.location.sftpPort == 2222 && pane.location.path == local.path)
        precondition(pane.rows.map(\.name) == ["local.txt"])
        guard let paneProcess = pane.location.fileLink?.idle?.idleProcess else { fatalError("No pane channel") }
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
        waitFor { !paneProcess.isRunning }
        withExtendedLifetime(child) { precondition(session.phase == .running && child.fileLink?.idle == nil) }
        print("PASS closing pane ends SFTP keepalive while an editor retains the login")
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
        // Model a server ending an already listed pane. Match both an empty
        // folder and a populated one, and refresh through a new authenticated link.
        do {
            let root = local.appendingPathComponent("snapshot")
            let nested = root.appendingPathComponent("child")
            try fm.createDirectory(at:nested,withIntermediateDirectories:true)
            defer { try? fm.removeItem(at:root) }
            let browser = Browser(local.path)
            try browser.browse(server,folder:root.path)
            waitFor { browser.ready }
            let original = browser.location
            let listingDate = browser.lastListing
            let child = browser.rows.first!
            browser.selectItems()
            original.fileLink!.run.stop()
            waitFor { browser.showingSnapshot && !browser.loading }
            precondition(!browser.ready && browser.canBrowse && browser.rows == [child])
            precondition(browser.selection == [child.id] && browser.lastListing == listingDate)
            precondition(!browser.sessionDetail.isEmpty && !browser.sessionDetail.contains(local.path))
            browser.refreshAfterTransfer(original,highlight:nil)
            RunLoop.current.run(until:Date().addingTimeInterval(0.2))
            precondition(browser.location == original && browser.showingSnapshot && !browser.loading)
            browser.openFolder(child)
            let fresh = browser.location.fileLink
            browser.refresh()
            precondition(fresh !== original.fileLink && browser.location.fileLink === fresh)
            waitFor { browser.ready && browser.location.path == nested.path }
            precondition(browser.rows.isEmpty && browser.lastListing != nil && browser.selection.isEmpty)
            fresh!.run.stop()
            waitFor { browser.showingSnapshot }
            precondition(browser.rows.isEmpty && !browser.ready)
            browser.history(back:true)
            waitFor { browser.ready && browser.location.path == root.path }
            precondition(browser.location.fileLink !== fresh && browser.rows == [child])
            browser.location.fileLink!.run.stop()
            waitFor { browser.showingSnapshot }
            try fm.removeItem(at:nested)
            try Data().write(to:nested)
            browser.openFolder(child)
            waitFor { browser.ready && browser.refreshNote != nil }
            precondition(browser.location.path == root.path && !browser.rows[0].folder)
            browser.refreshNote = nil
            browser.location.fileLink!.run.stop()
            waitFor { browser.showingSnapshot }
            browser.disconnect()
            waitFor { browser.ready }
            precondition(browser.location.provider == .local && browser.lastListing == nil && browser.sessionDetail.isEmpty)
        }
        print("PASS idle listing retained, on-demand child and history login, stale folder rejection, empty folder and disconnect")
        var form = FileLogin(server:"fixture.invalid",port:"2222")
        form.password = "temporary value"
        for character in "demo" { form.username.append(character) }
        precondition(form.password == "temporary value" && !form.passwordCleared)
        let fileSite = try form.resolve(Location(provider:.sftp,path:local.path))
        try pane.browseSFTP(fileSite,name:"Test SFTP",password:form.password)
        waitFor { !pane.loading }
        precondition(pane.ready && pane.location.passwordLogin == true && pane.location.sftpPort == 2222)
        precondition(pane.rows.contains { $0.name == "local.txt" })
        let authenticated = pane.location.fileLink!.run
        precondition(authenticated.phase == .running && authenticated.message.isEmpty)
        let sessionMetadata = try JSONEncoder().encode(pane.location)
        precondition(!String(decoding:sessionMetadata,as:UTF8.self).contains(form.password))
        pane.load(pane.location,reset:false)
        waitFor { !pane.loading }
        precondition(pane.ready && pane.location.fileLink?.run === authenticated)
        let snapshot = pane.rows
        pane.filter = "local"
        authenticated.stop()
        waitFor { pane.showingSnapshot }
        pane.refresh()
        let replacement = pane.location.fileLink!.run
        waitFor { replacement.passwordPrompt }
        precondition(replacement !== authenticated && pane.rows == snapshot && pane.showingSnapshot && !pane.ready)
        replacement.reply(form.password)
        waitFor { pane.ready }
        precondition(pane.shown.map(\.name) == ["local.txt"] && !pane.showingSnapshot && pane.filter == "local")
        print("PASS SFTP password reconnect keeps listing during prompt without replaying a one-time password")
        pane.disconnect()
        waitFor { !pane.loading && replacement.phase == .stopped }
        precondition(pane.location.provider == .local && pane.location.path == local.path)
        print("PASS password-only SFTP pane login, local OpenSSH listing, session reuse and disconnect")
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
        // A first-use fingerprint challenge precedes the password prompt.
        // Trust must not consume the password, and cancelling must never read it.
        let firstVisit = "printf 'The authenticity of host cannot be established.\\nED25519 key fingerprint is SHA256:fixture.\\nAre you sure you want to continue connecting (yes/no/[fingerprint])? '; read answer; test \"$answer\" = yes || exit 1; "
        let declinedTrust = try SSHRun(password:{ fatalError("Password requested before trust") },account:"qa@127.0.0.1",fixture:{ _ in
            ["/bin/sh","-c",firstVisit+"exit 1"]
        })
        waitFor { declinedTrust.confirmHost }
        precondition(declinedTrust.passwordPendingTrust && !declinedTrust.secretPrompt)
        declinedTrust.stop()
        waitFor { declinedTrust.phase == .stopped }
        precondition(!declinedTrust.passwordPendingTrust)
        var fills = 0
        let trusted = try SSHRun(password:{ fills += 1; return "fixture only" },account:"qa@127.0.0.1",fixture:{ token in
            ["/bin/sh","-c",firstVisit+"printf 'Warning: Permanently added the test host.\\n'; stty -echo; printf \"qa@127.0.0.1's password: \"; read value; test \"$value\" = 'fixture only' || exit 1; stty echo; printf %s "+token+"; exec /bin/sleep 20"]
        })
        waitFor { trusted.confirmHost }
        precondition(trusted.passwordPendingTrust && trusted.message.contains("SHA256:fixture") && fills == 0)
        trusted.reply("yes")
        waitFor { trusted.phase == .running }
        precondition(fills == 1 && !trusted.needsReply && !trusted.passwordPendingTrust && trusted.passwordIssue.isEmpty)
        trusted.stop()
        waitFor { trusted.phase == .stopped }
        print("PASS SFTP trust shows the fingerprint first, cancel skips password access and trust fills exactly once")
        var fetches = 0
        var replacements:[String] = []
        let fileLogin = try SSHRun(password:{ fetches += 1; return "temporary value" },account:"demo@fixture.invalid",replace:{ replacements.append($0) },fixture:{ token in
            ["/bin/sh","-c","printf 'Are you sure you want to continue connecting (yes/no/[fingerprint])? '; read answer; test x$answer = xyes || exit 1; stty -echo; printf \"demo@fixture.invalid's pass\"; sleep .1; printf 'word: '; read value; test \"$value\" = 'temporary value' || exit 1; printf 'Password: '; read retry; test x$retry = xmanual || exit 1; stty echo; printf %s "+token+"; exec /bin/sleep 20"]
        })
        waitFor { fileLogin.confirmHost }
        precondition(fetches == 0)
        fileLogin.reply("yes")
        waitFor { fetches == 1 && fileLogin.secretPrompt }
        precondition(!fileLogin.message.contains("temporary value") && !fileLogin.passwordIssue.isEmpty)
        precondition(fileLogin.canReplacePassword)
        fileLogin.reply("manual",updateSaved:true)
        precondition(replacements.isEmpty)
        waitFor { fileLogin.phase == .running }
        precondition(fetches == 1 && fileLogin.message.isEmpty && replacements == ["manual"])
        let denied = try SSHRun(password:{ "stale" },replace:{ _ in fatalError("Never save a failed retry") },fixture:{ _ in
            ["/bin/sh","-c","stty -echo; printf 'Password: '; read old; printf 'Password: '; read retry; exit 1"]
        })
        waitFor { denied.canReplacePassword }
        denied.reply("invalid",updateSaved:true)
        waitFor { denied.phase == .failed }
        print("PASS SFTP password replacement only after confirmed login, rejection keeps previous password")
        fileLogin.stop()
        waitFor { fileLogin.phase == .stopped }
        let account = "demo@fixture.invalid"
        for prompt in ["Password: ", "demo@fixture.invalid's password: ", "(demo@fixture.invalid) Password: ",
                       "Banner\r\n(demo@fixture.invalid) Enter your password: ", "\u{1B}[1mPASSWORD :\u{1B}[0m ", "Password for demo: "] {
            precondition(SSHRun.asksForPassword(prompt,account:account))
        }
        for prompt in ["(demo@fixture.invalid) OTP: ", "One-time password: ", "New password: ",
                       "other@fixture.invalid's password: ", "Enter passphrase for key: ", "Verification code: ", "Password expired"] {
            precondition(!SSHRun.asksForPassword(prompt,account:account))
        }
        let keyboard = try SSHRun(password:{ fetches += 1; return "temporary value" },account:account,fixture:{ token in
            ["/bin/sh","-c","stty -echo; printf 'Welcome\\n(demo@fixture.invalid) Pass'; sleep .1; printf 'word: '; read value; test \"$value\" = 'temporary value' || exit 1; printf 'Verification code: '; read code; test x$code = xmanual || exit 1; stty echo; printf %s "+token+"; exec /bin/sleep 20"]
        })
        waitFor { keyboard.message.contains("Verification code:") && keyboard.secretPrompt }
        precondition(fetches == 2 && !keyboard.passwordPrompt && keyboard.passwordIssue.isEmpty)
        keyboard.reply("manual")
        waitFor { keyboard.phase == .running }
        keyboard.stop()
        waitFor { keyboard.phase == .stopped }
        print("PASS SFTP keyboard-interactive password autofill, banner, account matching and separate verification code")
        let otp = try SSHRun(password:{ fatalError("Unexpected password access") },fixture:{ _ in
            ["/bin/sh","-c","stty -echo; printf 'Verification code: '; read response; exit 1"]
        })
        waitFor { otp.secretPrompt }
        otp.stop()
        waitFor { otp.phase == .stopped }
        let missing = try SSHRun(password:{ throw Failure("fixture") },fixture:{ _ in
            ["/bin/sh","-c","stty -echo; printf 'Password: '; read response; exit 1"]
        })
        waitFor { !missing.passwordIssue.isEmpty }
        precondition(missing.secretPrompt && !missing.passwordIssue.contains("fixture"))
        missing.stop()
        waitFor { missing.phase == .stopped }
        print("PASS SFTP host confirmation, split password prompt, single fill, manual retry, OTP isolation and Keychain fallback")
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
        let studio = Shell()
        let profile = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("Terminal/Studio")
        let git = local.appendingPathComponent(".git")
        try fm.createDirectory(at:git,withIntermediateDirectories:true)
        try Data("ref: refs/heads/sample-branch\n".utf8).write(to:git.appendingPathComponent("HEAD"))
        try Data().write(to:local.appendingPathComponent("completion-example.txt"))
        var output = Data(), studioExit:Int32?
        try studio.start(args:["/bin/zsh","-i"],directory:local.path,cols:100,rows:30,
                         environment:["HOME":local.path,"ZDOTDIR":profile.path,"LANG":"en_US.UTF-8"],
                         deliver:{ data,ack in output.append(data); ack() },ended:{ studioExit = $0 })
        func contains(_ needle:String) -> Bool { String(decoding:output,as:UTF8.self).contains(needle) }
        waitFor { contains("git:sample-branch") }
        studio.send("gi")
        waitFor { contains("t status") }
        // Accept a harmless command name and print the buffer without executing it.
        studio.send("\u{1b}[C\u{1}print -r -- \r")
        waitFor { contains("\u{1b}]133;C\u{7}git status\r\n") }
        studio.send("print -r -- completion-ex\t\r")
        waitFor { contains("\u{1b}]133;C\u{7}completion-example.txt\r\n") }
        studio.send("false\r")
        waitFor { contains("exit 1") && contains("\u{1b}]133;D;1\u{7}") }
        try Data().write(to:local.appendingPathComponent("go.mod"))
        studio.send("\rgo t")
        waitFor { contains("est ./...") }
        studio.send("\u{15}")
        studio.send("exit 0\r")
        waitFor { studioExit == 0 }
        print("PASS Studio zsh branch, inline hint, right-arrow acceptance, Tab completion and exit status")

        let burst = Shell()
        var bytesReceived = 0, deliveries = 0, burstExit:Int32?
        try burst.start(args:["/bin/sh","-c","/usr/bin/head -c 524288 /dev/zero"],directory:local.path,cols:80,rows:24,
                        environment:[:],deliver:{ data,ack in
            precondition(data.count <= 65536 && data.allSatisfy { $0 == 0 })
            bytesReceived += data.count
            deliveries += 1
            DispatchQueue.main.asyncAfter(deadline:.now()+0.003) { ack() }
        },ended:{ burstExit = $0 })
        waitFor { burstExit != nil }
        precondition(bytesReceived == 524288 && burstExit == 0)
        print("PASS bounded PTY burst · 512 KiB in \(deliveries) deliveries")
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
