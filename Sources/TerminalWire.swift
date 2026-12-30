import Foundation
import Darwin

// The GUI, CLI and helper share only these value types and a framed local stream.
struct TerminalFault:LocalizedError {
    let message:String
    init(_ message:String) { self.message = message }
    var errorDescription:String? { message }
}

struct TerminalBlock:Codable,Identifiable {
    let id:UUID
    let session:UUID
    var window:UUID
    var directory:String
    var state = "idle"
    var reason:String?
    var axis:String?
    var studio:Bool?
    var name:String { (studio == true ? "Studio " : "Shell ") + id.uuidString.suffix(5).lowercased() }
    var activity:String {
        switch state {
        case "blocked": return ["login":"Sign in","question":"Question","permission":"Permission"][reason ?? ""] ?? "Waiting"
        case "errored": return "Error"
        default: return state.capitalized
        }
    }
}
struct TerminalRequest:Codable {
    var method:String = ""
    enum CodingKeys:String,CodingKey { case block,directory,text,args,axis,cols,rows,studio,compact,hints,recentHints,personalProfile }
    var block:UUID?
    var directory:String?
    var text:String?
    var args:[String]?
    var axis:String?
    var cols:Int?
    var rows:Int?
    var studio:Bool?
    var compact:Bool?
    var hints:Bool?
    var recentHints:Bool?
    var personalProfile:Bool?
    var usesBundledProfile:Bool { studio == true && personalProfile != true }

    static func hintMode(enabled:Bool?,recent:Bool?) -> String {
        enabled == false ? "off" : (recent == true ? "session" : "on")
    }
}
struct TerminalCall:Codable {
    var jsonrpc = "2.0"
    var id = 1
    var method:String
    var params:TerminalRequest?
}
struct TerminalResult:Codable {
    var blocks:[TerminalBlock]?
    var client:UUID?
    var text:String?
    var event:String?
    var status:Int?
    var truncated:Bool?
}
struct TerminalReply:Codable {
    struct Problem:Codable { let code:Int; let message:String }
    var jsonrpc = "2.0"
    var id:Int
    var result:TerminalResult?
    var error:Problem?
}

enum TerminalFrame:UInt8 { case json = 1, history, output, input, size, focus, reply }

// A single reader consumes frames, independent producers serialize writes.
// The descriptor is immutable and only closes after the last reference.
final class TerminalWire:Sendable {
    static var path:String {
        let base = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        return base+"/shurongo-mux-v1/server.sock"
    }
    static func checkDirectory(_ path:String,create:Bool) throws {
        let dir = (path as NSString).deletingLastPathComponent
        guard path.hasPrefix("/"),!path.utf8.contains(0),path.utf8.count < 104,
              (path as NSString).lastPathComponent == "server.sock" else {
            throw TerminalFault("Use an absolute private directory ending in /server.sock (under 104 bytes).")
        }
        if create && mkdir(dir,0o700) != 0 && errno != EEXIST { throw TerminalFault("Cannot create the terminal directory.") }
        var info = stat()
        guard lstat(dir,&info) == 0,(info.st_mode & S_IFMT) == S_IFDIR,info.st_uid == getuid(),
              info.st_mode & 0o777 == 0o700 else { throw TerminalFault("Terminal directory must be private (0700) and owned by you.") }
    }
    static func address(_ path:String,_ body:(UnsafePointer<sockaddr>,socklen_t)->Int32) -> Int32 {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of:&addr.sun_path) { $0.copyBytes(from:path.utf8) }
        return withUnsafePointer(to:&addr) { p in
            p.withMemoryRebound(to:sockaddr.self,capacity:1) { body($0,socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }
    let fd:Int32
    private let mutex = NSLock()
    static let limit = 2*1024*1024
    init(connected fd:Int32) throws {
        self.fd = fd
        var uid:uid_t = 0, gid:gid_t = 0
        guard getpeereid(fd,&uid,&gid) == 0,uid == getuid() else { throw TerminalFault("Unknown terminal peer.") }
        _ = fcntl(fd,F_SETFD,FD_CLOEXEC)
        var yes:Int32 = 1
        setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&yes,4)
        var timeout = timeval(tv_sec:5,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
        streaming(false)
    }
    func streaming(_ on:Bool) {
        var timeout = timeval(tv_sec:on ? 0 : 5,tv_usec:0)
        setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
    }
    convenience init(path:String) throws {
        try Self.checkDirectory(path,create:false)
        var info = stat()
        guard lstat(path,&info) == 0,info.st_mode & S_IFMT == S_IFSOCK,info.st_uid == getuid(),
              info.st_mode & 0o077 == 0 else { throw TerminalFault("No private terminal socket.") }
        let s = socket(AF_UNIX,SOCK_STREAM,0)
        guard s >= 0 else { throw TerminalFault("Cannot open socket.") }
        guard Self.address(path,{ connect(s,$0,$1) }) == 0 else {
            close(s)
            throw TerminalFault("The terminal server is offline.")
        }
        try self.init(connected:s)
    }
    func stop() { shutdown(fd,SHUT_RDWR) }
    deinit { close(fd) }

    func write(_ kind:TerminalFrame,_ data:Data) throws {
        guard data.count <= Self.limit else { throw TerminalFault("Frame too large.") }
        var count = UInt32(data.count).bigEndian
        var packet = Data([kind.rawValue])
        withUnsafeBytes(of:&count) { packet.append(contentsOf:$0) }
        packet.append(data)
        mutex.lock(); defer { mutex.unlock() }
        try packet.withUnsafeBytes { buf in
            var offset = 0
            while offset < buf.count {
                let n = Darwin.write(fd,buf.baseAddress!+offset,buf.count-offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TerminalFault("Terminal stream closed.") }
                offset += n
            }
        }
    }
    private func read(_ count:Int) throws -> Data {
        var data = Data(count:count)
        try data.withUnsafeMutableBytes { buf in
            var offset = 0
            while offset < count {
                let n = Darwin.read(fd,buf.baseAddress!+offset,count-offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw TerminalFault("Terminal stream closed.") }
                offset += n
            }
        }
        return data
    }
    func next(max:Int = limit) throws -> (TerminalFrame,Data) {
        let header = try read(5)
        let length = header.dropFirst().reduce(0) { $0*256+Int($1) }
        guard let kind = TerminalFrame(rawValue:header[0]),length <= max else { throw TerminalFault("Invalid frame.") }
        return (kind,try read(length))
    }
    func request(_ request:TerminalRequest) throws -> TerminalResult {
        let call = TerminalCall(method:request.method,params:request)
        try write(.json,JSONEncoder().encode(call))
        let (type,body) = try next()
        guard type == .json else { throw TerminalFault("Missing terminal response.") }
        let reply = try JSONDecoder().decode(TerminalReply.self,from:body)
        guard reply.id == call.id,reply.jsonrpc == "2.0",let result = reply.result else {
            throw TerminalFault(reply.error?.message ?? "Unexpected terminal response.")
        }
        return result
    }
}

extension TerminalWire {
    static func start(path:String,executable:URL) throws {
        if (try? TerminalWire(path:path).request(TerminalRequest(method:"ls"))) != nil { return }
        try checkDirectory(path,create:true)
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--socket",path,"serve"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        // Never pass the launching client's entire environment (API tokens,
        // deployment credentials, etc.) to later, unrelated shells.
        let inherited = ["HOME","USER","LOGNAME","SHELL","TMPDIR","LANG","LC_ALL","LC_CTYPE","PATH","__CF_USER_TEXT_ENCODING"]
        process.environment = ProcessInfo.processInfo.environment.filter { inherited.contains($0.key) }
        process.currentDirectoryURL = URL(fileURLWithPath:"/")
        try process.run()
        for _ in 0..<80 {
            Thread.sleep(forTimeInterval:0.025)
            if (try? TerminalWire(path:path).request(TerminalRequest(method:"ls"))) != nil { return }
        }
        throw TerminalFault("The local terminal helper did not start.")
    }
}
