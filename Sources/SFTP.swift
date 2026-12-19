import Foundation

struct Failure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

func checkHost(_ host: String) throws {
    guard host.range(of: #"^([A-Za-z0-9_][A-Za-z0-9_.-]*@)?[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil else {
        throw Failure("Enter an SSH config alias or user@hostname.")
    }
}

func number<T: FixedWidthInteger>(_ n: T) -> Data {
    withUnsafeBytes(of: n.bigEndian) { Data($0) }
}
func field(_ bytes: Data) -> Data { number(UInt32(bytes.count)) + bytes }
func string(_ value: String) -> Data { field(Data(value.utf8)) }

struct Packet {
    var data: Data
    mutating func take(_ count: Int) throws -> Data {
        guard count <= data.count else { throw Failure("Truncated SFTP packet") }
        defer { data.removeFirst(count) }
        return data.prefix(count)
    }
    mutating func uint() throws -> UInt32 { try take(4).reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func bytes() throws -> Data { let size = try uint(); return try take(Int(size)) }
    mutating func text() throws -> String {
        guard let value = String(data: try bytes(), encoding: .utf8) else { throw Failure("Invalid UTF-8 filename") }
        return value
    }
    mutating func attributes() throws -> (Int64?, UInt32, Entry.Metadata) {
        let flags = try uint()
        let size: Int64? = flags & 1 != 0 ? try take(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }.exactSize : nil
        var metadata = Entry.Metadata()
        if flags & 2 != 0 {
            metadata.userID = try uint()
            metadata.groupID = try uint()
        }
        let mode = flags & 4 != 0 ? try uint() : 0
        if flags & 4 != 0 { metadata.permissions = mode & 0o7777 }
        if flags & 8 != 0 {
            _ = try uint() // SFTP v3 sends access time first.
            metadata.modified = Date(timeIntervalSince1970:Double(try uint()))
        }
        if flags & 0x80000000 != 0 {
            let count = try uint()
            for _ in 0..<count { _ = try bytes(); _ = try bytes() }
        }
        return (size,mode,metadata)
    }
}
private extension UInt64 { var exactSize: Int64? { Int64(exactly: self) } }

// Requests within a window can complete in any order. Match replies by ID,
// and retry only the unreturned portion of a short read.
struct SFTPWindow {
    static let packetSize = 32 * 1024
    static let depth = 32
    var pending = [UInt32:Range<Int>]()
    mutating func accept(_ packet:inout Packet,upload:Bool,into data:inout Data) throws -> (count:Int,gap:Range<Int>?) {
        let kind = try packet.take(1).first
        let id = try packet.uint()
        guard let range = pending.removeValue(forKey:id) else { throw Failure("Unexpected SFTP response ID.") }
        if kind == 101 {
            let code = try packet.uint()
            guard code == 0 && upload else { throw Failure("SFTP transfer failed (status \(code)).") }
            return (range.count,nil)
        }
        guard !upload,kind == 103 else { throw Failure("Unexpected SFTP block response.") }
        let bytes = try packet.bytes()
        guard !bytes.isEmpty,bytes.count <= range.count,packet.data.isEmpty else { throw Failure("Invalid SFTP block.") }
        let filled = range.lowerBound..<(range.lowerBound+bytes.count)
        data.replaceSubrange(filled,with:bytes)
        return (filled.count,filled.upperBound < range.upperBound ? filled.upperBound..<range.upperBound : nil)
    }
}

// Keep one idle subsystem on the pane's authenticated SSH connection. A
// checked-out stream belongs to exactly one operation, including its replies.
final class SFTPIdleChannel {
    private let condition = NSCondition()
    private var available:SFTPStream?
    private var probing:SFTPStream?
    private var generation:UInt64 = 0
    private var closed = false
    private let started = ProcessInfo.processInfo.systemUptime
    private var replies = 0
    private var lastReply:TimeInterval?
    private var lastFailure:String?
    // Session-local counters only. Never capture filenames or server responses.
    var diagnostics:String {
        condition.lock(); defer { condition.unlock() }
        let now = ProcessInfo.processInfo.systemUptime
        var lines = ["Session duration: \(Int(now-started))s", "Idle checks answered: \(replies)"]
        if let lastReply { lines.append("Last reply: \(Int(now-lastReply))s before disconnect") }
        if let lastFailure { lines.append(lastFailure) }
        return lines.joined(separator:"\n")
    }
    private let interval:TimeInterval
    init(interval:TimeInterval = 30) { self.interval = interval }

    fileprivate func take() throws -> SFTPStream? {
        condition.lock(); defer { condition.unlock() }
        // Never interleave a file request with the probe on a single-channel server.
        let deadline = Date().addingTimeInterval(6)
        while probing != nil && !closed {
            if !condition.wait(until:deadline) { throw URLError(.timedOut) }
        }
        generation &+= 1
        defer { available = nil }
        guard let stream = available,stream.process.isRunning else { return nil }
        return stream
    }

    fileprivate func put(_ stream:SFTPStream) {
        condition.lock(); defer { condition.unlock() }
        guard !closed,available == nil,probing == nil,stream.reusable else { return }
        available = stream
        schedule()
    }

    private func schedule() {
        generation &+= 1
        let ticket = generation
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+interval) { [weak self] in
            self?.probe(ticket)
        }
    }

    private func probe(_ ticket:UInt64) {
        condition.lock()
        guard !closed,ticket == generation,let stream = available else { condition.unlock(); return }
        available = nil
        probing = stream
        condition.unlock()

        // Bound a stalled subsystem even if the SSH transport is still alive.
        DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+5) { [weak self] in
            guard let self else { return }
            self.condition.lock(); defer { self.condition.unlock() }
            if self.generation == ticket,let stream = self.probing {
                self.generation &+= 1
                self.lastFailure = "The last idle check timed out."
                stream.interrupt()
            }
        }
        // SFTP v3 REALPATH "." only. Never list files, reconnect or replay work.
        let accepted = (try? stream.request(16,string("."),104)) != nil
        condition.lock(); defer { condition.unlock() }
        probing = nil
        condition.broadcast()
        if !closed,ticket == generation {
            if accepted {
                replies += 1
                lastReply = ProcessInfo.processInfo.systemUptime
                lastFailure = nil
            } else { lastFailure = "The last idle check did not succeed." }
        }
        if !closed,ticket == generation,accepted,stream.reusable {
            available = stream
            schedule()
        }
    }

    func close() {
        condition.lock(); defer { condition.unlock() }
        closed = true
        generation &+= 1
        available = nil
        probing?.interrupt()
        condition.broadcast()
    }

    #if TESTING
    var idleProcess:Process? {
        condition.lock(); defer { condition.unlock() }
        return available?.process
    }
    var lastRequest:UInt32? {
        condition.lock(); defer { condition.unlock() }
        return available?.id
    }
    #endif
}

// Transport state stays with the child process, including negotiated extensions
// and request IDs. A failed exchange or an outstanding handle retires it.
private final class SFTPStream {
    let process = Process(), input = Pipe(), output = Pipe()
    var id:UInt32 = 0
    var atomicReplace = false
    private var handles = 0
    private var healthy = true
    var reusable:Bool { healthy && handles == 0 && process.isRunning }
    func interrupt() {
        if process.isRunning { process.terminate() }
    }
    func stop() {
        healthy = false
        try? input.fileHandleForWriting.close()
        interrupt()
    }
    deinit { stop() }
    func send(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: field(data)) }
    func receive() throws -> Packet {
        let reader = output.fileHandleForReading
        let prefix = reader.readData(ofLength:4)
        guard prefix.count == 4 else { throw URLError(.networkConnectionLost) }
        var header = Packet(data:prefix)
        let size = try header.uint()
        guard size > 0, size <= 4_194_304 else { throw Failure("Invalid packet size") }
        let data = reader.readData(ofLength:Int(size))
        guard data.count == Int(size) else { throw URLError(.networkConnectionLost) }
        return Packet(data:data)
    }
    func request(_ type: UInt8, _ body: Data, _ expected: UInt8) throws -> Packet? {
        var received = false
        defer { if !received { healthy = false } }
        id &+= 1
        try send(Data([type]) + number(id) + body)
        var response = try receive()
        let kind = try response.take(1).first!
        guard try response.uint() == id else { throw Failure("Invalid SFTP response ID") }
        if kind == 101 {
            let code = try response.uint()
            received = true
            if code == 1 && (type == 5 || type == 12) { return nil }
            guard code == 0 && expected == 101 else { throw Failure("SFTP error \(code) • \((try? response.text()) ?? "Request failed")") }
        }
        guard kind == expected else { throw Failure("Unexpected SFTP response") }
        received = true
        if kind == 102 { handles += 1 }
        if type == 4 { handles -= 1 }
        return response
    }
}

// A short-lived exclusive lease. The pane owns the cache, never the worker.
final class SFTP {
    private let stream:SFTPStream
    private weak var idle:SFTPIdleChannel?
    private weak var listing:ListingControl?
    private weak var transferControl:DownloadControl?
    convenience init(_ location:Location,listing:ListingControl? = nil) throws {
        try self.init(location.account,identityID:location.identityID,port:location.sftpPort,listing:listing,
                      socket:location.fileLink?.socket,idle:location.fileLink?.idle)
    }
    convenience init(_ host:String,identityID:UUID? = nil,port:UInt16? = nil,listing:ListingControl? = nil,socket:String? = nil) throws {
        try self.init(host,identityID:identityID,port:port,listing:listing,socket:socket,idle:nil)
    }
    private init(_ host:String,identityID:UUID?,port:UInt16?,listing:ListingControl?,
                 socket:String?,idle:SFTPIdleChannel?) throws {
        try checkHost(host)
        self.idle = idle
        self.listing = listing
        if let existing = try idle?.take() {
            stream = existing
            try listing?.attach(existing.process)
            return
        }
        stream = SFTPStream()
        let process = stream.process
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        var options:[String]
        if let socket {
            // Never fall back to another account or connection if the master has exited.
            options = ["-F","/dev/null","-S",socket,"-oProxyCommand=/usr/bin/false"]
        } else { options = try identityID.map { try SSHIdentity.resolve($0).options() } ?? [] }
        if let port { options += ["-p",String(port)] }
        process.arguments = options + ["-oBatchMode=yes","-oStrictHostKeyChecking=yes","-oConnectTimeout=10",
                             "-oClearAllForwardings=yes","-oForwardAgent=no","-s",host,"sftp"]
        #if TESTING
        if host == "fixture.invalid" || host == "demo@fixture.invalid" {
            process.executableURL = URL(fileURLWithPath: "/usr/libexec/sftp-server")
            process.arguments = []
        }
        #endif
        process.standardInput = stream.input
        process.standardOutput = stream.output
        try process.run()
        do {
            try listing?.attach(process)
            try stream.send(Data([1]) + number(UInt32(3)))
            var reply = try stream.receive()
            guard try reply.take(1) == Data([2]), try reply.uint() == 3 else { throw Failure("Expected SFTP v3") }
            while !reply.data.isEmpty {
                let ext = try reply.text(), value = try reply.bytes()
                if ext == "posix-rename@openssh.com", value == Data("1".utf8) { stream.atomicReplace = true }
            }
        } catch {
            stop()
            if socket != nil { throw Failure("Couldn’t open SFTP. Check whether this server allows file access, then reconnect.") }
            throw Failure("SFTP unavailable. Check the host key, SSH agent and server in Terminal.")
        }
    }
    func bind(_ control:DownloadControl) throws {
        transferControl = control
        try control.attachSubsystem(stream.process)
    }
    func stop() { stream.stop() }
    deinit {
        // A cancelled listing or transfer must never kill a subsequent user's process.
        let listed = listing?.detach(stream.process) ?? true
        let transferred = transferControl?.detachSubsystem(stream.process) ?? true
        if listed && transferred { idle?.put(stream) }
    }
    private func request(_ type:UInt8,_ body:Data,_ expected:UInt8) throws -> Packet? {
        try stream.request(type,body,expected)
    }
    private func openHandle(_ type: UInt8, _ body: Data) throws -> Data {
        var reply = try request(type,body,102)!
        return try field(reply.bytes())
    }
    func checkFolder(_ path:String) throws {
        let handle = try openHandle(11,string(path))
        _ = try request(4,handle,101)
    }
    func requireKind(_ path:String,folder:Bool) throws {
        guard var reply = try request(7,string(path),105) else { throw Failure("Missing SFTP item.") }
        let (_,mode,_) = try reply.attributes()
        guard mode & 0xf000 == (folder ? 0x4000 : 0x8000) else {
            throw Failure("The SFTP item changed type or is a symbolic link. Review the folder again.")
        }
    }
    func list(_ path: String,listing:ListingControl? = nil) throws -> [Entry] {
        let handle = try openHandle(11,string(path))
        var rows = [Entry]()
        while var packet = try request(12,handle,104) {
            let count = try packet.uint()
            guard count > 0 else { break }
            for _ in 0..<count {
                let name = try packet.text()
                _ = try packet.bytes()
                let (size,mode,metadata) = try packet.attributes()
                if name == "." || name == ".." { continue }
                try validateName(name)
                let kind = mode & 0xf000
                if kind == 0x4000 || kind == 0x8000 {
                    var item = Entry(name,kind == 0x4000,size)
                    item.metadata = metadata
                    rows.append(item)
                } else { listing?.excluded += 1 }
            }
        }
        _ = try request(4,handle,101)
        return rows
    }
    func mkdir(_ path:String) throws {
        _ = try request(14,string(path) + number(UInt32(0)),101)
    }
    // V3 LSTAT, never follow a staged symlink. Require explicit type and size.
    func snapshot(_ path:String) throws -> (Int64,Date?) {
        guard var packet = try request(7,string(path),105) else { throw Failure("Missing SFTP attributes.") }
        let (size,mode,meta) = try packet.attributes()
        guard let size,mode & 0xf000 == 0x8000 else { throw Failure("Expected a regular SFTP file with a known size.") }
        return (size,meta.modified)
    }
    // Drain replies while writing. A pipe in either direction may hold less
    // than a full window. On failure discard this stream and all pending IDs.
    private func exchange(_ frames:Data,count:Int,consume:(inout Packet)throws -> Void) throws {
        let writer = DispatchWorkItem { [self] in
            do { try stream.input.fileHandleForWriting.write(contentsOf:frames) }
            catch { stream.interrupt() }
        }
        DispatchQueue.global(qos:.userInitiated).async(execute:writer)
        defer { writer.wait() }
        do {
            for _ in 0..<count {
                var packet = try stream.receive()
                try consume(&packet)
            }
        } catch {
            stream.interrupt()
            throw error
        }
    }

    // The caller owns one SFTP stream. Only a fully acknowledged block can
    // advance its journal. Short reads may leave several noncontiguous holes.
    private func blocks(_ handle:Data,at start:Int64,count:Int,upload:Data?,
                        progress:(Int)->Void,check:() throws -> Void) throws -> Data {
        guard handle.count <= 260 else { throw Failure("Invalid SFTP handle.") }
        var output = Data(count:upload == nil ? count : 0)
        var next = 0
        var holes = [Range<Int>]()
        while next < count || !holes.isEmpty {
            try check()
            try autoreleasepool {
                var window = SFTPWindow()
                var frames = Data()
                while window.pending.count < SFTPWindow.depth {
                    let range:Range<Int>
                    if let gap = holes.popLast() { range = gap }
                    else if next < count {
                        range = next..<min(count,next+SFTPWindow.packetSize)
                        next = range.upperBound
                    } else { break }
                    stream.id &+= 1
                    let id = stream.id
                    window.pending[id] = range
                    var request = Data([upload == nil ? 5 : 6])
                    request.append(number(id))
                    request.append(handle)
                    request.append(number(UInt64(start)+UInt64(range.lowerBound)))
                    request.append(number(UInt32(range.count)))
                    if let upload { request.append(upload[range]) }
                    frames.append(number(UInt32(request.count)))
                    frames.append(request)
                }
                try exchange(frames,count:window.pending.count) { packet in
                    let filled = try window.accept(&packet,upload:upload != nil,into:&output)
                    progress(filled.count)
                    if let gap = filled.gap { holes.append(gap) }
                }
            }
        }
        return output
    }

    func readBlock(_ path:String,at start:Int64,count:Int,received:(Int)->Void = { _ in },check:() throws -> Void) throws -> Data {
        let handle = try openHandle(3,string(path)+number(UInt32(1))+number(UInt32(0)))
        let data = try blocks(handle,at:start,count:count,upload:nil,progress:received,check:check)
        _ = try request(4,handle,101)
        return data
    }
    func writeBlock(_ path:String,at start:Int64,bytes:Data,create:Bool,sent:(Int)->Void = { _ in },check:() throws -> Void) throws {
        let handle = try openHandle(3,string(path)+number(UInt32(create ? 42 : 2))+number(UInt32(4))+number(UInt32(0o600)))
        _ = try blocks(handle,at:start,count:bytes.count,upload:bytes,progress:sent,check:check)
        _ = try request(4,handle,101)
    }
    func publishStage(_ stage:String,to destination:String) throws {
        // Standard RENAME fails if the name already exists.
        _ = try request(18,string(stage)+string(destination),101)
    }
    func removeStage(_ stage:String) throws { _ = try request(13,string(stage),101) }

    func checkEntry(_ entry:Entry,at path:String,allowDirectoryChanges:Bool = false) throws {
        guard var response = try request(7,string(path),105) else { throw Failure("SFTP item disappeared.") }
        let (size,mode,metadata) = try response.attributes()
        guard mode & 0xf000 == (entry.folder ? 0x4000 : 0x8000),
              entry.folder || size == entry.size,
              (entry.folder && allowDirectoryChanges) || metadata == entry.metadata else {
            throw Failure("The SFTP item changed. Refresh and select it again.")
        }
    }
    func removeItem(_ path:String,folder:Bool) throws {
        _ = try request(folder ? 15 : 13,string(path),101)
    }

    func transfer(_ remote: String, _ local: URL, upload: Bool, limit:Int64 = RemoteFile.unknownLimit, progress:(Int64)->Void = { _ in }) throws {
        let file = try upload ? FileHandle(forReadingFrom: local) : FileHandle(forWritingTo: local)
        defer { try? file.close() }
        // WRITE | CREAT | EXCL prevents replacing a destination.
        let handle = try openHandle(3,string(remote) + number(UInt32(upload ? 42 : 1)) + number(UInt32(0)))
        var offset: UInt64 = 0
        while true {
            progress(Int64(offset))
            let pos = handle + number(offset)
            if upload {
                let chunk = file.readData(ofLength: 32768)
                if chunk.isEmpty { break }
                _ = try request(6,pos + field(chunk),101)
                offset += UInt64(chunk.count)
            } else {
                guard var reply = try request(5,pos + number(UInt32(32768)),103) else { break }
                let chunk = try reply.bytes()
                guard !chunk.isEmpty else { throw Failure("Empty SFTP response") }
                guard chunk.count <= 32768, Int64(chunk.count) <= limit - Int64(offset) else {
                    throw Failure("The file exceeds its download limit. Refresh the folder and retry.")
                }
                try file.write(contentsOf: chunk)
                offset += UInt64(chunk.count)
            }
        }
        _ = try request(4,handle,101)
    }
}

extension SFTP {
    private struct Attributes:Equatable {
        let size:UInt64,owner:UInt64
        let mode:UInt32
        let modified:UInt32?
    }
    private func inspect(_ type:UInt8,_ path:Data) throws -> Attributes {
        var packet = try request(type,path,105)!
        let flags = try packet.uint()
        guard flags & 7 == 7 else { throw Failure("Server didn’t report file size, owner and permissions.") }
        let size = UInt64(try packet.uint()) << 32 | UInt64(try packet.uint())
        let owner = UInt64(try packet.uint()) << 32 | UInt64(try packet.uint())
        let mode = try packet.uint()
        guard size <= TextFile.limit,mode & 0xf000 == 0x8000,mode & 0o7000 == 0 else { throw TextFile.unsupported }
        if flags & 8 != 0 { _ = try packet.uint() }
        return Attributes(size:size,owner:owner,mode:mode & 0o777,modified:flags & 8 != 0 ? try packet.uint() : nil)
    }

    func readText(_ path:String) throws -> TextFile {
        let attrs = try inspect(7,string(path)) // LSTAT excludes links
        let handle = try openHandle(3,string(path)+number(UInt32(1))+number(UInt32(0)))
        defer { _ = try? request(4,handle,101) }
        guard try inspect(8,handle) == attrs else { throw TextFile.conflict }
        var bytes = Data()
        while bytes.count < attrs.size {
            let count = min(65536,Int(attrs.size)-bytes.count)
            guard var reply = try request(5,handle+number(UInt64(bytes.count))+number(UInt32(count)),103) else { throw TextFile.conflict }
            let chunk = try reply.bytes()
            guard !chunk.isEmpty,chunk.count <= count else { throw TextFile.conflict }
            bytes.append(chunk)
        }
        guard try inspect(7,string(path)) == attrs else { throw TextFile.conflict }
        try TextFile.check(bytes)
        return TextFile(bytes:bytes,mode:attrs.mode,owner:attrs.owner)
    }

    func saveText(_ path:String,bytes:Data,original:TextFile?) throws -> TextFile {
        guard original == nil || stream.atomicReplace else { throw Failure("This server doesn’t support atomic replacement. Save a new file instead.") }
        let temp = (path.lastIndex(of:"/").map { String(path[...$0]) } ?? "")+".shurongo-"+UUID().uuidString
        let handle = try openHandle(3,string(temp)+number(UInt32(42))+number(UInt32(4))+number(UInt32(0o600)))
        var committed = false,closed = false
        defer {
            if !closed { _ = try? request(4,handle,101) }
            if !committed { _ = try? request(13,string(temp),101) }
        }
        let staged = try inspect(8,handle)
        guard staged.mode == 0o600 else { throw Failure("Server couldn’t create a private file.") }
        if let original {
            guard staged.owner == original.owner,original.mode & 0o200 != 0 else {
                throw Failure("Can’t preserve ownership or write permissions on this server.")
            }
        }
        for start in stride(from:0,to:bytes.count,by:32768) {
            let chunk = bytes.subdata(in:start..<min(start+32768,bytes.count))
            _ = try request(6,handle+number(UInt64(start))+field(chunk),101)
        }
        if let original {
            guard try readText(path) == original else { throw TextFile.conflict }
            _ = try request(10,handle+number(UInt32(4))+number(original.mode),101)
        }
        _ = try request(4,handle,101)
        closed = true
        let result = try inspect(7,string(temp))
        guard result.mode == (original?.mode ?? 0o600), result.owner == staged.owner, result.size == bytes.count else { throw TextFile.conflict }
        let paths = string(temp)+string(path)
        if original != nil { _ = try request(200,string("posix-rename@openssh.com")+paths,101) }
        else { _ = try request(18,paths,101) }
        committed = true
        return TextFile(bytes:bytes,mode:result.mode,owner:result.owner)
    }
}
