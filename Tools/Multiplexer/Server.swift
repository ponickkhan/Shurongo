import Foundation
import Darwin

typealias Failure = TerminalFault

// All model changes and PTY callbacks are serialized on the main queue.
// Socket reads and writes never wait on it while holding an I/O lock.
private final class Viewer {
    let id = UUID.terminalID()
    let wire:TerminalWire
    var block:UUID?
    var events = false
    var pending = 0
    var finished = false
    private let queue = DispatchQueue(label:"shurongo.viewer")
    init(_ wire:TerminalWire) { self.wire = wire }
    func push(_ kind:TerminalFrame,_ bytes:Data,final:Bool = false) {
        guard !finished else { return }
        // Disconnect a stalled viewer instead of holding up the other viewers.
        let size = bytes.count+5
        guard size <= 4*1024*1024-pending else { finished = true; wire.stop(); return }
        pending += size
        finished = final
        queue.async { [self] in
            do { try wire.write(kind,bytes) } catch { wire.stop() }
            if final { wire.stop() }
            DispatchQueue.main.async { self.pending -= size }
        }
    }
    func json<T:Encodable>(_ object:T,final:Bool = false) {
        guard let data = try? JSONEncoder().encode(object) else { wire.stop(); return }
        push(.json,data,final:final)
    }
}

private final class Pane {
    var info:TerminalBlock
    var owner:UUID?
    let shell = Shell()
    var history = TerminalHistory()
    var parser = ProgramStatus()
    var ending = false
    var checkingDirectory = false
    init(_ info:TerminalBlock) { self.info = info }
}

final class TerminalServer {
    private let path:String
    private let session = UUID.terminalID()
    private var panes:[Pane] = []
    private var clients:[UUID:Viewer] = [:]
    private var listener:DispatchSourceRead?
    private var lockFD:Int32 = -1
    private var generation = 0
    init(path:String) { self.path = path }
    static let api = [
        "ls":"List running local blocks in layout order.",
        "new":"Start a login shell. Optional directory, cols, rows.",
        "split":"Start a shell beside block. Optional axis right or down.",
        "layout":"Set a split axis to right, down or separate for block.",
        "run":"Start an absolute executable with args and stream through exit.",
        "attach":"Stream history and live bytes for block. Focus to acquire input.",
        "events":"Subscribe to lifecycle and status changes without terminal bytes.",
        "send":"Write exact UTF-8 text to block.",
        "capture":"Read recent transcript for block. Optional text = html.",
        "end":"End block including its running shell.",
        "api.list":"List supported methods.",
        "api.describe":"Describe the method named by text.",
        "/llms.txt":"List usage for local clients."
    ]
    func serve() throws -> Never {
        signal(SIGPIPE,SIG_IGN)
        _ = setsid()
        let previous = umask(0o077)
        try TerminalWire.checkDirectory(path,create:true)
        lockFD = open(path+".lock",O_CREAT|O_RDWR|O_NOFOLLOW|O_CLOEXEC,0o600)
        guard lockFD >= 0,flock(lockFD,LOCK_EX|LOCK_NB) == 0 else { throw Failure("Terminal server already running.") }
        var st = stat()
        if lstat(path,&st) == 0 {
            guard st.st_mode & S_IFMT == S_IFSOCK,st.st_uid == getuid(),unlink(path) == 0 else { throw Failure("Refusing to replace a non-socket.") }
        }
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        guard fd >= 0, TerminalWire.address(path,{ bind(fd,$0,$1) }) == 0,
              chmod(path,0o600) == 0,listen(fd,16) == 0,fcntl(fd,F_SETFL,O_NONBLOCK) == 0 else {
            throw Failure("Cannot listen on the local terminal socket.")
        }
        umask(previous)
        let source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:.main)
        listener = source
        source.setEventHandler { [self] in
            let socket = accept(fd,nil,nil)
            guard socket >= 0 else { return }
            guard clients.count < 32 else { close(socket); return }
            _ = fcntl(socket,F_SETFL,0)
            guard let wire = try? TerminalWire(connected:socket) else { return }
            let viewer = Viewer(wire)
            clients[viewer.id] = viewer
            DispatchQueue.global(qos:.userInitiated).async { self.read(viewer) }
        }
        source.resume()
        idle()
        dispatchMain()
    }
    private func idle() {
        guard panes.isEmpty else { return }
        let token = generation
        DispatchQueue.main.asyncAfter(deadline:.now()+15) { [self] in
            if generation == token && panes.isEmpty { unlink(path); exit(0) }
        }
    }
    private func read(_ v:Viewer) {
        defer {
            DispatchQueue.main.async { [self] in
                clients[v.id] = nil
                for pane in panes where pane.owner == v.id { pane.owner = nil }
            }
        }
        do {
            let (type,data) = try v.wire.next(max:65536)
            guard type == .json else { return }
            let call = try JSONDecoder().decode(TerminalCall.self,from:data)
            let stream = DispatchQueue.main.sync { handle(call,v) }
            guard stream else { return }
            v.wire.streaming(true)
            while true {
                let (type,bytes) = try v.wire.next(max:65536)
                guard DispatchQueue.main.sync(execute:{ input(v,type,bytes) }) else { v.wire.stop(); return }
            }
        } catch { v.wire.stop() }
    }
    private func input(_ v:Viewer,_ type:TerminalFrame,_ bytes:Data) -> Bool {
        guard !v.finished,let pane=panes.first(where:{ $0.info.id == v.block }),!pane.ending else { return false }
        switch type {
        case .focus,.size:
            guard bytes.count == 4 else { return false }
            let w = Int(bytes[0])*256+Int(bytes[1]), h = Int(bytes[2])*256+Int(bytes[3])
            guard (3...4096).contains(w),(2...4096).contains(h) else { return false }
            if type == .focus { pane.owner = v.id }
            if pane.owner == v.id { pane.shell.resize(Int32(w),Int32(h)) }
        case .input,.reply:
            if pane.owner == v.id { pane.shell.sendBytes(bytes) }
        default: return false
        }
        return true
    }
    private func handle(_ call:TerminalCall,_ v:Viewer) -> Bool {
        let q = call.params ?? TerminalRequest()
        func respond(_ result:TerminalResult,stream:Bool = false) -> Bool {
            v.json(TerminalReply(id:call.id,result:result),final:!stream)
            return stream
        }
        func target() throws -> Pane {
            guard let p=panes.first(where:{ $0.info.id == q.block }),!p.ending else { throw Failure("Unknown or ended terminal.") }
            return p
        }
        do {
            guard call.jsonrpc == "2.0" else { throw Failure("Expected JSON-RPC 2.0.") }
            switch call.method {
            case "ls": return respond(TerminalResult(blocks:panes.map(\.info)))
            case "api.list","/llms.txt":
                let lines = Self.api.sorted { $0.key < $1.key }.map { $0.key+"  "+$0.value }
                return respond(TerminalResult(text:lines.joined(separator:"\n")))
            case "api.describe":
                guard let key=q.text,let value=Self.api[key] else { throw Failure("Unknown method.") }
                return respond(TerminalResult(text:value))
            case "events":
                v.events = true
                return respond(TerminalResult(blocks:panes.map(\.info),client:v.id,event:"ready"),stream:true)
            case "attach":
                let pane = try target()
                v.block = pane.info.id
                _ = respond(TerminalResult(blocks:[pane.info],client:v.id,truncated:pane.history.truncated),stream:true)
                v.push(.history,pane.history.snapshot)
                return true
            case "capture":
                let pane = try target()
                return respond(TerminalResult(text:pane.history.capture(html:q.text == "html"),truncated:pane.history.truncated || pane.history.snapshot.count > 192*1024))
            case "send":
                guard let text=q.text else { throw Failure("Missing text.") }
                try target().shell.send(text)
                return respond(TerminalResult())
            case "layout":
                let pane=try target()
                guard let axis=q.axis,["down","right","separate"].contains(axis),
                      let other=panes.first(where:{ $0 !== pane && $0.info.window == pane.info.window }) else {
                    throw Failure("Expected a split and right, down or separate.")
                }
                if axis == "separate" {
                    pane.info.window = .terminalID()
                    pane.info.axis = nil
                    other.info.axis = nil
                } else {
                    pane.info.axis = axis
                    other.info.axis = axis
                }
                notify("layout",pane)
                notify("layout",other)
                return respond(TerminalResult(blocks:[pane.info,other.info]))
            case "end":
                let pane = try target()
                pane.ending = true
                pane.shell.stop()
                return respond(TerminalResult())
            case "new","split","run":
                guard panes.count < 16 else { throw Failure("End a terminal first. The preview supports 16.") }
                let partner = call.method == "split" ? try target() : nil
                let axis = q.axis ?? "right"
                guard ["right","down"].contains(axis), partner?.info.axis == nil else { throw Failure("Choose an unsplit terminal and right or down.") }
                let dir = q.directory ?? partner?.info.directory ?? FileManager.default.homeDirectoryForCurrentUser.path
                let w=q.cols ?? 100,h=q.rows ?? 30
                var isDir:ObjCBool = false
                guard dir.hasPrefix("/"),dir.utf8.count < 4096,!dir.utf8.contains(0),
                      FileManager.default.fileExists(atPath:dir,isDirectory:&isDir),isDir.boolValue,
                      (3...4096).contains(w),(2...4096).contains(h) else { throw Failure("Invalid directory or terminal size.") }
                let run = call.method == "run"
                let studio = !run && q.studio == true
                let args = run ? (q.args ?? []) : ["/bin/zsh",q.usesBundledProfile ? "-i" : "-l"]
                guard let first=args.first,first.hasPrefix("/"),args.allSatisfy({ !$0.utf8.contains(0) }) else { throw Failure("Use an absolute executable path.") }
                let id = UUID.terminalID()
                let info = TerminalBlock(id:id,session:session,window:partner?.info.window ?? .terminalID(),directory:dir,axis:partner == nil ? nil : axis,studio:studio)
                let pane = Pane(info)
                var env = [
                    "SHURONGO_CLI":Bundle.main.executableURL?.path ?? "",
                    "SHURONGO_SERVER":"unix://"+path,"SHURONGO_BLOCK":id.uuidString
                ]
                if studio && q.usesBundledProfile {
                    guard let folder=Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent()
                        .deletingLastPathComponent().appendingPathComponent("Resources/Terminal/Studio"),
                        FileManager.default.isReadableFile(atPath:folder.appendingPathComponent(".zshrc").path)
                    else { throw Failure("Missing bundled Studio profile.") }
                    env["ZDOTDIR"] = folder.path
                    env["SHURONGO_PROMPT"] = q.compact == true ? "compact" : "studio"
                    env["SHURONGO_SUGGEST"] = TerminalRequest.hintMode(enabled:q.hints,recent:q.recentHints)
                }
                try pane.shell.start(args:args,directory:dir,cols:Int32(w),rows:Int32(h),environment:env,deliver:{ [weak self,weak pane] bytes,ack in
                    defer { ack() }
                    if let pane { self?.output(pane,bytes) }
                },ended:{ [weak self,weak pane] code in
                    if let pane { self?.ended(pane,code) }
                })
                generation += 1
                if let partner,let i=panes.firstIndex(where:{ $0 === partner }) {
                    partner.info.axis = axis
                    panes.insert(pane,at:i+1)
                } else { panes.append(pane) }
                if let partner { notify("layout",partner) }
                notify("created",pane)
                if run { v.block = id }
                return respond(TerminalResult(blocks:[pane.info],client:run ? v.id : nil),stream:run)
            default: throw Failure("Unknown method.")
            }
        } catch {
            v.json(TerminalReply(id:call.id,error:.init(code:Self.api[call.method] == nil ? -32601 : -32602,message:error.localizedDescription)),final:true)
            return false
        }
    }
    private func output(_ pane:Pane,_ bytes:Data) {
        pane.history.add(bytes)
        // One directory lookup after a burst, no polling or per-key socket round trips.
        if !pane.checkingDirectory {
            pane.checkingDirectory = true
            Task { @MainActor [weak self,weak pane] in
                try? await Task.sleep(for:.milliseconds(160))
                guard let self,let pane else { return }
                pane.checkingDirectory = false
                if let path=await pane.shell.currentDirectory(),path != pane.info.directory,
                   self.panes.contains(where:{ $0 === pane }) {
                    pane.info.directory = path
                    self.notify("directory",pane)
                }
            }
        }
        var updates:[(String,String?)] = []
        _ = pane.parser.consume(bytes) { state,reason in
            if updates.count == 16 { updates.removeLast() }
            updates.append((state,reason))
        }
        for (state,reason) in updates where state != pane.info.state || reason != pane.info.reason {
            pane.info.state = state
            pane.info.reason = reason
            notify("status",pane)
        }
        for client in clients.values where client.block == pane.info.id { client.push(.output,bytes) }
    }
    private func notify(_ event:String,_ pane:Pane,status:Int? = nil) {
        for c in clients.values where c.events || c.block == pane.info.id {
            c.json(TerminalResult(blocks:[pane.info],event:event,status:status),final:status != nil && !c.events)
        }
    }
    private func ended(_ pane:Pane,_ raw:Int32) {
        let code = raw < 0 ? 1 : raw & 127 == 0 ? raw >> 8 : 128+(raw & 127)
        notify("exit",pane,status:Int(code))
        panes.removeAll { $0 === pane }
        for other in panes where other.info.window == pane.info.window { other.info.axis = nil; notify("layout",other) }
        idle()
    }
}
