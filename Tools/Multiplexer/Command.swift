import Foundation
import Darwin

@main enum TerminalCommand {
    static let usage = """
    shurongo [--socket /private/directory/server.sock] COMMAND [--json]
      start | ls | new [directory] | split ID [right|down] | end ID
      layout ID right|down|separate
      attach ID | send ID TEXT | capture ID [--format=text|html]
      run --wait -- /absolute/program [args ...]
      events | api list | api describe METHOD | llms.txt
    """
    static func main() {
        signal(SIGPIPE,SIG_IGN)
        do { try run() }
        catch {
            FileHandle.standardError.write(Data((error.localizedDescription+"\n").utf8))
            exit(1)
        }
    }
    static func run() throws {
        var args = Array(CommandLine.arguments.dropFirst())
        var path = TerminalWire.path
        if let url = ProcessInfo.processInfo.environment["SHURONGO_SERVER"],url.hasPrefix("unix://") {
            path = String(url.dropFirst(7))
        }
        if args.first == "--socket",args.count >= 2 { path = args[1]; args.removeFirst(2) }
        let cut = args.firstIndex(of:"--") ?? args.count
        let json = args[..<cut].contains("--json")
        let argv = Array(args.dropFirst(cut+1))
        args = args[..<cut].filter { $0 != "--json" }
        guard let command = args.first,command != "--help" else { print(usage); return }
        args.removeFirst()
        if command == "serve" { try TerminalServer(path:path).serve() }
        var q = TerminalRequest(method:command)
        func target() throws -> UUID {
            guard let value=args.first,let id=UUID(uuidString:value) else { throw Failure("Expected a terminal UUID.") }
            args.removeFirst()
            return id
        }
        switch command {
        case "start": q.method = "ls"
        case "new": q.directory = args.isEmpty ? FileManager.default.currentDirectoryPath : args.removeFirst()
        case "split","layout":
            q.block = try target()
            if !args.isEmpty { q.axis = args.removeFirst() }
        case "end","attach": q.block = try target()
        case "send":
            q.block = try target()
            guard args.count == 1 else { throw Failure(usage) }
            q.text = args.removeFirst()
        case "capture":
            q.block = try target()
            if args.first == "--format=html" { q.text = "html";args.removeFirst() }
            if args.first == "--format=text" { args.removeFirst() }
        case "run":
            guard args == ["--wait"],!argv.isEmpty else { throw Failure(usage) }
            args = []; q.args = argv; q.directory = FileManager.default.currentDirectoryPath
        case "ls","events": break
        case "api":
            if args == ["list"] { q.method = "api.list"; args = [] }
            else if args.count == 2,args.first == "describe" { q.method = "api.describe";q.text = args[1];args = [] }
            else { throw Failure(usage) }
        case "llms.txt": q.method = "/llms.txt"
        default: throw Failure(usage)
        }
        guard args.isEmpty,argv.isEmpty || command == "run" else { throw Failure(usage) }
        if ["start","new","run"].contains(command) {
            guard let url=Bundle.main.executableURL else { throw Failure("Missing helper executable.") }
            try TerminalWire.start(path:path,executable:url)
        }
        let wire = try TerminalWire(path:path)
        let result = try wire.request(q)
        func emit<T:Encodable>(_ value:T) throws {
            var bytes = try JSONEncoder().encode(value)
            bytes.append(10)
            FileHandle.standardOutput.write(bytes)
        }
        if json { try emit(result) }
        else if let text = result.text { print(text,terminator:command == "capture" ? "" : "\n") }
        else if !["run","attach"].contains(command) {
            for block in result.blocks ?? [] { print(block.id,block.activity) }
        }
        guard ["events","attach","run"].contains(command) else { return }
        wire.streaming(true)
        var saved = termios()
        let interactive = command == "attach" && !json
        if interactive {
            guard tcgetattr(0,&saved) == 0 else { throw Failure("Attach requires a terminal. Press Ctrl-] to detach.") }
            var raw = saved
            cfmakeraw(&raw)
            var size = winsize()
            _ = ioctl(0,TIOCGWINSZ,&size)
            let cols = max(3,size.ws_col),rows = max(2,size.ws_row)
            try wire.write(.focus,Data([UInt8(cols>>8),UInt8(truncatingIfNeeded:cols),UInt8(rows>>8),UInt8(truncatingIfNeeded:rows)]))
            guard tcsetattr(0,TCSANOW,&raw) == 0 else { throw Failure("Cannot configure the terminal.") }
            DispatchQueue.global().async {
                while true {
                    let bytes = FileHandle.standardInput.availableData
                    if bytes.isEmpty || bytes.contains(29) { wire.stop();return }
                    do { try wire.write(.input,bytes) } catch { return }
                }
            }
        }
        defer { if interactive { tcsetattr(0,TCSANOW,&saved) } }
        while true {
            let frame:(TerminalFrame,Data)
            do { frame = try wire.next() } catch { if interactive { return };throw error }
            switch frame.0 {
            case .history,.output:
                if json { try emit(["bytes":frame.1.base64EncodedString()]) }
                else { FileHandle.standardOutput.write(frame.1) }
            case .json:
                let event = try JSONDecoder().decode(TerminalResult.self,from:frame.1)
                if json || command == "events" { try emit(event) }
                if let status=event.status,command != "events" {
                    if command == "run" { exit(Int32(status)) }
                    return
                }
            default: throw Failure("Unexpected terminal frame.")
            }
        }
    }
}
