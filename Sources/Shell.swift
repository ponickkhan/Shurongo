import Foundation
import Darwin

final class Shell {
    private var master: FileHandle?
    private let queue = DispatchQueue(label:"shurongo.input")
    private var process:Child?
    // Serialize signals with reaping. A stale timer must never signal a reused PID.
    private final class Child {
        let pid:Int32
        let lock = NSLock()
        var alive = true
        var stopping = false
        init(_ pid:Int32) { self.pid = pid }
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
            guard alive,!stopping else { return }
            stopping = true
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
        var env = ProcessInfo.processInfo.environment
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
            var drained = 0
            while true {
                if status == nil { status = child.status() }
                var event = pollfd(fd:handle.fileDescriptor,events:Int16(POLLIN),revents:0)
                let ready = poll(&event,1,status == nil ? 100 : 0)
                if ready > 0 && event.revents & Int16(POLLIN) != 0 {
                    let n = read(handle.fileDescriptor,&bytes,bytes.count)
                    if n > 0 {
                        let data = Data(bytes.prefix(n))
                        DispatchQueue.main.async { output(data) }
                        if status != nil { drained += n; if drained > 1024*1024 { break } }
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
    var echoDisabled:Bool {
        guard let fd = master?.fileDescriptor else { return false }
        var attributes = termios()
        return tcgetattr(fd,&attributes) == 0 && (attributes.c_lflag & tcflag_t(ECHO)) == 0
    }
    func send(_ input: String) {
        guard let handle = master else { return }
        queue.async { try? handle.write(contentsOf:Data(input.utf8)) }
    }
    func resize(_ cols:Int32,_ rows:Int32) {
        if let fd = master?.fileDescriptor { resize_terminal(fd,cols,rows) }
    }
    func stop() {
        if let fd = master?.fileDescriptor { process?.terminate(fd) }
    }
    deinit { stop() }
}
