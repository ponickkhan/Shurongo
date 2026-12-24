import AppKit
import Darwin

// Use independent AppKit windows so close notifications exercise the
// same lifetime boundary as a workspace, without launching the full app.
@MainActor private final class TestWindow: NSObject, NSWindowDelegate {
    let shell = Shell()
    let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:480),
                          styleMask:.borderless,backing:.buffered,defer:false)
    private(set) var closed = false
    override init() {
        super.init()
        window.isReleasedWhenClosed = false
        window.delegate = self
    }
    func windowWillClose(_ notification:Notification) {
        closed = true
        shell.stop()
    }
}

// test.sh launches this executable in its own process group. A libdispatch
// trap or a blocked reader fails the suite without taking down the app.
@main struct PTYLifecycle {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        signal(SIGPIPE,SIG_IGN)
        let cwd = FileManager.default.temporaryDirectory.path
        func wait(_ label: String, _ ready: () -> Bool) {
            let deadline = Date().addingTimeInterval(5)
            while !ready() && deadline.timeIntervalSinceNow > 0 {
                RunLoop.main.run(until:Date().addingTimeInterval(0.005))
            }
            precondition(ready(),label)
        }
        let descriptor = open("/dev/null",O_RDONLY)
        let inherited = fcntl(descriptor,F_DUPFD,100)
        precondition(inherited >= 100)
        close(descriptor)
        defer { close(inherited) }
        // A process can lower its soft limit after opening files. A close loop
        // capped at the current limit would leak this descriptor into the shell.
        var original = rlimit()
        precondition(getrlimit(RLIMIT_NOFILE,&original) == 0)
        var lowered = original
        lowered.rlim_cur = 96
        precondition(setrlimit(RLIMIT_NOFILE,&lowered) == 0)
        let isolated = Shell()
        var fdOutput = "",fdDone = false
        try isolated.start(args:["/bin/sh","-c","if [ -e /dev/fd/\(inherited) ]; then echo leaked; else echo isolated; fi"],
                           directory:cwd,cols:80,rows:24,output:{ fdOutput += String(decoding:$0,as:UTF8.self) },ended:{ _ in fdDone = true })
        precondition(setrlimit(RLIMIT_NOFILE,&original) == 0)
        wait("descriptor check did not finish") { fdDone }
        precondition(fdOutput.contains("isolated") && !fdOutput.contains("leaked"))
        print("PASS terminal child closes unrelated descriptors")
        // Printing a command or changing the window title must not set a job icon.
        let jobs = Shell()
        var jobOutput = "", jobDone = false
        precondition(jobs.foregroundJob == nil && TerminalJob("zsh") == nil)
        for name in ["caffeinate","nvim","ssh","top","psql","git","docker","node","codex","tmux","tail","npm","rsync","fish","rg"] {
            guard let job = TerminalJob(name) else { preconditionFailure(name) }
            precondition(NSImage(systemSymbolName:job.symbol,accessibilityDescription:nil) != nil, job.symbol)
        }
        try jobs.start(args:["/bin/zsh","-dfi"],directory:cwd,cols:80,rows:24,
                       environment:["ZDOTDIR":cwd,"HISTFILE":"/dev/null","PS1":"prompt> "],
                       deliver:{ bytes,ack in jobOutput += String(decoding:bytes,as:UTF8.self); ack() },
                       ended:{ _ in jobDone = true })
        defer { jobs.stop() }
        jobs.send("printf '\\033]0;caffeinate\\007'; print command-marker\n")
        wait("shell prompt") { jobOutput.contains("command-marker") && jobOutput.contains("prompt>") }
        precondition(jobs.foregroundJob == nil)
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:repo) }
        let folder = repo.appendingPathComponent("my folder")
        let git = repo.appendingPathComponent(".git")
        let head = git.appendingPathComponent("HEAD")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        try FileManager.default.createDirectory(at:git,withIntermediateDirectories:false)
        try Data("ref: refs/heads/feature/tabs\n".utf8).write(to:head)
        precondition(TerminalBranch.read(folder.path) == "feature/tabs")
        try Data("ref: refs/heads/bad\u{202e}branch\n".utf8).write(to:head)
        precondition(TerminalBranch.read(folder.path) == nil)
        try Data((String(repeating:"a",count:40)+"\n").utf8).write(to:head)
        precondition(TerminalBranch.read(folder.path) == "aaaaaaaa")
        try FileManager.default.removeItem(at:head)
        try FileManager.default.createSymbolicLink(at:head,withDestinationURL:repo)
        precondition(TerminalBranch.read(folder.path) == nil)
        jobs.send("cd '\(folder.path.replacingOccurrences(of:"'",with:"'\\''"))'; printf '\\033]7;file://localhost/false\\007'\n")
        // Foundation can spell /private/var as /var. Compare the physical
        // paths, just as the vnode lookup does.
        let physical = realpath(folder.path,nil)!
        let expected = String(cString:physical)
        free(physical)
        var live:String?
        Task { @MainActor in
            for _ in 0..<100 {
                live = await jobs.currentDirectory()
                if live == expected { break }
                try? await Task.sleep(for:.milliseconds(10))
            }
        }
        wait("live folder ignored output") { live == expected }
        print("PASS live local cwd with spaces, spoofed OSC ignored, branch and detached HEAD")
        jobs.send("/usr/bin/caffeinate -t 1\n")
        wait("caffeinate icon") { jobs.foregroundJob?.symbol == "cup.and.saucer.fill" }
        wait("return to shell icon") { jobs.foregroundJob == nil }
        jobs.send("exit\n")
        wait("icon test closed") { jobDone }
        precondition(jobs.foregroundJob == nil)
        print("PASS local foreground icons, title isolation and shell restoration")
        let survivor = TestWindow()
        let peer = survivor.shell
        var transcript = "", peerEnded = 0
        try peer.start(args:["/bin/sh","-c","stty -echo; echo READY; while read line; do echo reply-$line; done"],
                       directory:cwd,cols:80,rows:24,output:{ transcript += String(decoding:$0,as:UTF8.self) },
                       ended:{ _ in peerEnded += 1 })
        defer { peer.stop() }
        wait("peer ready") { transcript.contains("READY") }
        for n in 0..<12 {
            let closing = TestWindow()
            let busy = closing.shell
            var pending = [()->Void](), ended = 0, delivered = 0
            try busy.start(args:["/usr/bin/yes","fixture"],directory:cwd,cols:80,rows:24,environment:[:],
                deliver:{ bytes,ack in
                    precondition(!bytes.isEmpty && ended == 0)
                    pending.append(ack)
                    delivered += 1
                },ended:{ _ in ended += 1 })
            wait("fill reader") { pending.count == 8 }
            RunLoop.main.run(until:Date().addingTimeInterval(0.015))
            precondition(delivered == 8)
            if n % 3 == 2 {
                let done = pending.removeFirst()
                done(); done()
                wait("exactly one slot reopened") { delivered >= 9 }
                RunLoop.main.run(until:Date().addingTimeInterval(0.015))
                precondition(delivered == 9)
            }
            closing.window.close()
            precondition(closing.closed && !survivor.closed)
            busy.stop()
            // Stop with a reader already waiting, then either wake that wait,
            // keep all acknowledgements pending, or discard a renderer callback.
            if n % 3 == 0 { pending.removeFirst()() }
            if n % 3 == 2 { pending.removeAll() }
            wait("reap despite pending acknowledgements") { ended == 1 }
            pending.forEach { $0() }
            pending.removeAll()
            peer.send("ping\(n)\n")
            wait("other session survived") { transcript.split(whereSeparator:\.isNewline).contains(Substring("reply-ping\(n)")) }
            precondition(ended == 1 && peerEnded == 0)
        }
        survivor.window.close()
        precondition(survivor.closed)
        wait("peer reaped") { peerEnded == 1 }
        print("PASS PTY capacity, repeated window shutdown, pending, discarded and duplicate acknowledgements, independent peer")

        let ordered = Shell()
        var bytes = Data(), finished = false
        try ordered.start(args:["/bin/sh","-c","i=0; while [ $i -lt 5000 ]; do echo $i; i=$((i+1)); done"],
                          directory:cwd,cols:80,rows:24,environment:[:],
                          deliver:{ data,_ in bytes.append(data) },ended:{ _ in finished = true })
        wait("discarded acknowledgements returned capacity") { finished }
        let lines = String(decoding:bytes,as:UTF8.self).split(whereSeparator:\.isNewline)
        precondition(lines.map(String.init) == (0..<5000).map(String.init))
        print("PASS complete ordered PTY delivery across 5000 lines")
    }
}
