import Foundation
import Darwin

// A display hint only. Never substitute the foreground job for the session
// identity used by search, connections, policy or command targeting.
struct TerminalJob:Equatable {
    let name:String
    let symbol:String

    init?(_ executable:String) {
        switch executable {
        case "npm","pnpm","yarn","npx","cargo","make","cmake","xcodebuild": symbol = "shippingbox"
        case "curl","wget","rsync": symbol = "arrow.up.arrow.down"
        case "bash","fish","nu","sh": symbol = "terminal"
        case "man","bat","cat","rg","grep","fzf": symbol = "text.magnifyingglass"
        case "caffeinate": symbol = "cup.and.saucer.fill"
        case "vi","vim","nvim","nano","emacs": symbol = "pencil.line"
        case "ssh","sftp","scp","mosh": symbol = "network"
        case "top","htop","btop": symbol = "waveform.path.ecg"
        case "psql","mysql","sqlite3","redis-cli","mongosh": symbol = "cylinder.split.1x2"
        case "git","lazygit": symbol = "arrow.triangle.branch"
        case "docker","podman","kubectl": symbol = "shippingbox.fill"
        case "python","python3","node","ruby","php","swift","go","deno","bun":
            symbol = "chevron.left.forwardslash.chevron.right"
        case "claude","codex": symbol = "sparkles"
        case "tmux","screen": symbol = "rectangle.split.2x1"
        case "tail","less","more": symbol = "text.alignleft"
        default: return nil
        }
        name = executable
    }
}

final class Shell {
    private var master: FileHandle?
    private let queue = DispatchQueue(label:"shurongo.input",qos:.userInitiated)
    private var process:Child?

    // One token owns exactly one successful wait. The renderer can acknowledge
    // explicitly, discard its callback during teardown, or finish more than once.
    private final class Delivery {
        private let lock = NSLock()
        private var credit: DispatchSemaphore?
        init?(_ capacity: DispatchSemaphore, child: Child) {
            while !child.isStopping {
                if capacity.wait(timeout:.now()+0.05) == .success {
                    credit = capacity
                    return
                }
            }
            return nil
        }
        func acknowledge() {
            lock.lock()
            let acquired = credit
            credit = nil
            lock.unlock()
            acquired?.signal()
        }
        deinit { acknowledge() }
    }
    // Serialize signals with reaping. A stale timer must never signal a reused PID.
    private final class Child {
        let pid:Int32
        let lock = NSLock()
        var alive = true
        var stopping = false
        init(_ pid:Int32) { self.pid = pid }
        var isStopping:Bool {
            lock.lock(); defer { lock.unlock() }
            return stopping
        }
        func directory() -> String? {
            lock.lock()
            guard alive, !stopping else { lock.unlock(); return nil }
            lock.unlock()
            var bytes = [CChar](repeating:0,count:Int(MAXPATHLEN))
            guard terminal_cwd(pid,&bytes,Int32(bytes.count)) > 0 else { return nil }
            lock.lock(); defer { lock.unlock() }
            return alive && !stopping ? String(validatingUTF8:bytes) : nil
        }
        func status() -> Int32? {
            lock.lock(); defer { lock.unlock() }
            var value:Int32 = 0
            let result = waitpid(pid,&value,WNOHANG)
            if result == 0 || (result < 0 && errno == EINTR) { return nil }
            alive = false
            return result < 0 ? -1 : value
        }
        func terminate(_ fd:Int32) {
            lock.lock(); defer { lock.unlock() }
            guard !stopping else { return }
            stopping = true
            // The leader may already have exited while its output is draining.
            guard alive else { return }
            let group = tcgetpgrp(fd)
            if group > 0 && group != getpgrp() { kill(-group,SIGHUP) }
            kill(pid,SIGHUP)
            DispatchQueue.global().asyncAfter(deadline:.now()+1) { [self] in
                lock.lock(); defer { lock.unlock() }
                if alive { kill(pid,SIGKILL) }
            }
        }
    }

    func start(args:[String], directory:String, cols:Int32, rows:Int32,
               output:@escaping (Data)->Void, ended:@escaping (Int32)->Void) throws {
        try start(args:args,directory:directory,cols:cols,rows:rows,environment:[:],
                  deliver:{ bytes,ack in output(bytes); ack() },ended:ended)
    }

    func start(args:[String],directory:String,cols:Int32,rows:Int32,environment:[String:String],
               deliver:@escaping (Data,@escaping ()->Void)->Void,ended:@escaping (Int32)->Void) throws {
        var env = ProcessInfo.processInfo.environment
        env.merge(environment) { _,new in new }
        env["TERM"] = "xterm-256color"
        env["TERM_PROGRAM"] = "Shurongo"
        env["COLORTERM"] = "truecolor"
        var argv = args.map { strdup($0) } + [nil]
        var envp = env.map { strdup($0.key + "=" + $0.value) } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }
        var fd: Int32 = -1
        let pid = start_terminal(&fd,&argv,&envp,directory,cols,rows)
        guard pid > 0 else { throw Failure("Could not open a pseudo-terminal.") }
        let child = Child(pid)
        process = child
        _ = fcntl(fd,F_SETFD,FD_CLOEXEC)
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        master = handle
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            // A descendant can keep the slave open after the session leader exits.
            var status:Int32?
            var bytes = [UInt8](repeating:0,count:65536)
            // Bound data queued for the renderer. Read immediately available bursts
            // together, without adding a timer to interactive keystrokes.
            let capacity = DispatchSemaphore(value:8)
            var drained = 0
            while true {
                if status == nil { status = child.status() }
                var event = pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
                let ready = poll(&event,1,status == nil ? 100 : 0)
                if ready > 0 && event.revents & Int16(POLLIN) != 0 {
                    let n = read(handle.fileDescriptor,&bytes,bytes.count)
                    if n > 0 {
                        var batch = Data(bytes.prefix(n))
                        while batch.count < 65536 && poll(&event,1,0) > 0 && event.revents & Int16(POLLIN) != 0 {
                            let more = read(handle.fileDescriptor,&bytes,65536-batch.count)
                            guard more > 0 else { break }
                            batch.append(contentsOf:bytes.prefix(more))
                        }
                        let data = batch
                        if let delivery = Delivery(capacity,child:child) {
                            DispatchQueue.main.async {
                                guard !child.isStopping else { delivery.acknowledge(); return }
                                deliver(data) { delivery.acknowledge() }
                            }
                        }
                        if status != nil { drained += data.count; if drained > 1024*1024 { break } }
                        continue
                    }
                }
                if status != nil { break }
                if ready != 0 { Thread.sleep(forTimeInterval:0.02) }
            }
            let code = status ?? -1
            DispatchQueue.main.async {
                self?.process = nil
                self?.master = nil
                ended(code)
            }
        }
    }
    // Only the foreground process group leader of this PTY. No arguments,
    // command history, terminal titles, process listings or shell integration.
    // Capture the process on the main thread. Looking up a vnode can block
    // on network volumes, so do that work away from keyboard handling.
    @MainActor func currentDirectory() async -> String? {
        guard let child = process else { return nil }
        let value = await Task.detached(priority:.utility) { child.directory() }.value
        return process === child ? value : nil
    }
    var foregroundJob:TerminalJob? {
        guard let fd = master?.fileDescriptor else { return nil }
        let group = tcgetpgrp(fd)
        guard group > 0 else { return nil }
        var bytes = [CChar](repeating:0,count:64)
        guard proc_name(group,&bytes,UInt32(bytes.count)) > 0 else { return nil }
        return TerminalJob(String(cString:bytes))
    }
    var echoDisabled:Bool {
        guard let fd = master?.fileDescriptor else { return false }
        var attributes = termios()
        return tcgetattr(fd,&attributes) == 0 && (attributes.c_lflag & tcflag_t(ECHO)) == 0
    }
    func send(_ input: String) { sendBytes(Data(input.utf8)) }
    func sendBytes(_ bytes:Data) {
        guard let handle = master else { return }
        queue.async { try? handle.write(contentsOf:bytes) }
    }
    func resize(_ cols:Int32,_ rows:Int32) {
        if let fd = master?.fileDescriptor { resize_terminal(fd,cols,rows) }
    }
    func stop() {
        if let fd = master?.fileDescriptor { process?.terminate(fd) }
    }
    deinit { stop() }
}

// Read the same short, local HEAD hint as Studio. Never invoke Git or run
// repository hooks. Ignore redirects, special files and malformed metadata.
#if !TERMINAL_HELPER
enum TerminalBranch {
    static func read(_ folder:String) -> String? {
        var dir = folder as NSString
        guard dir.isAbsolutePath else { return nil }
        for _ in 0..<32 {
            guard dir != "/" else { break }
            let git = dir.appendingPathComponent(".git")
            var item = stat()
            if lstat(git,&item) == 0 {
                guard (item.st_mode & S_IFMT) == S_IFDIR else { return nil }
                let fd = open(git+"/HEAD", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { return nil }
                defer { close(fd) }
                guard fstat(fd,&item) == 0, (item.st_mode & S_IFMT) == S_IFREG,
                      item.st_size > 0, item.st_size <= 512 else { return nil }
                var bytes = [UInt8](repeating:0,count:512)
                let n = Darwin.read(fd,&bytes,bytes.count)
                guard n == item.st_size, var ref = String(bytes:bytes.prefix(n),encoding:.utf8) else { return nil }
                if ref.last == "\n" { ref.removeLast() }
                let prefix = "ref: refs/heads/"
                if ref.hasPrefix(prefix) {
                    let branch = String(ref.dropFirst(prefix.count))
                    guard !branch.isEmpty,branch == branch.safeDisplay,!branch.contains(" ") else { return nil }
                    return branch
                }
                if [40,64].contains(ref.count),ref.allSatisfy({ $0.isHexDigit }) { return String(ref.prefix(8)) }
                return nil
            }
            guard errno == ENOENT else { break }
            dir = dir.deletingLastPathComponent as NSString
        }
        return nil
    }
}
#endif
