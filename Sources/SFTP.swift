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
    mutating func attributes() throws -> (Int64?, UInt32) {
        let flags = try uint()
        let size: Int64? = flags & 1 != 0 ? try take(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }.exactSize : nil
        if flags & 2 != 0 { _ = try take(8) }
        let mode = flags & 4 != 0 ? try uint() : 0
        if flags & 8 != 0 { _ = try take(8) }
        if flags & 0x80000000 != 0 {
            let count = try uint()
            for _ in 0..<count { _ = try bytes(); _ = try bytes() }
        }
        return (size,mode)
    }
}
private extension UInt64 { var exactSize: Int64? { Int64(exactly: self) } }

// SFTP v3 over the system SSH client. No remote shell commands or password prompts.
final class SFTP {
    private let process = Process(), input = Pipe(), output = Pipe()
    private var id: UInt32 = 0
    convenience init(_ location:Location,listing:ListingControl? = nil) throws {
        try self.init(location.account,identityID:location.identityID,port:location.sftpPort,listing:listing,socket:location.fileLink?.socket)
    }
    init(_ host: String,identityID:UUID? = nil,port:UInt16? = nil,listing:ListingControl? = nil,socket:String? = nil) throws {
        try checkHost(host)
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
        if host == "fixture.invalid" {
            process.executableURL = URL(fileURLWithPath: "/usr/libexec/sftp-server")
            process.arguments = []
        }
        #endif
        process.standardInput = input
        process.standardOutput = output
        try process.run()
        do {
            try listing?.attach(process)
            try send(Data([1]) + number(UInt32(3)))
            var reply = try receive()
            guard try reply.take(1) == Data([2]), try reply.uint() == 3 else { throw Failure("Expected SFTP v3") }
        } catch {
            stop()
            if socket != nil { throw Failure("Couldn’t open SFTP. Check whether this server allows file access, then reconnect.") }
            throw Failure("SFTP unavailable. Check the host key, SSH agent and server in Terminal.")
        }
    }
    func stop() {
        try? input.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
    }
    deinit { stop() }
    private func send(_ data: Data) throws { try input.fileHandleForWriting.write(contentsOf: field(data)) }
    private func receive() throws -> Packet {
        let reader = output.fileHandleForReading
        var header = Packet(data: reader.readData(ofLength: 4))
        let size = try header.uint()
        guard size > 0, size <= 4_194_304 else { throw Failure("Invalid packet size") }
        return Packet(data: reader.readData(ofLength: Int(size)))
    }
    private func request(_ type: UInt8, _ body: Data, _ expected: UInt8) throws -> Packet? {
        id &+= 1
        try send(Data([type]) + number(id) + body)
        var response = try receive()
        let kind = try response.take(1).first!
        guard try response.uint() == id else { throw Failure("Invalid SFTP response ID") }
        if kind == 101 {
            let code = try response.uint()
            if code == 1 && (type == 5 || type == 12) { return nil }
            guard code == 0 && expected == 101 else { throw Failure("SFTP error \(code) • \((try? response.text()) ?? "Request failed")") }
        }
        guard kind == expected else { throw Failure("Unexpected SFTP response") }
        return response
    }
    private func openHandle(_ type: UInt8, _ body: Data) throws -> Data {
        var reply = try request(type,body,102)!
        return try field(reply.bytes())
    }
    func list(_ path: String) throws -> [Entry] {
        let handle = try openHandle(11,string(path))
        var rows = [Entry]()
        while var packet = try request(12,handle,104) {
            let count = try packet.uint()
            guard count > 0 else { break }
            for _ in 0..<count {
                let name = try packet.text()
                _ = try packet.bytes()
                let (size,mode) = try packet.attributes()
                if name == "." || name == ".." { continue }
                try validateName(name)
                let kind = mode & 0xf000
                if kind == 0x4000 || kind == 0x8000 { rows.append(Entry(name,kind == 0x4000,size)) }
            }
        }
        _ = try request(4,handle,101)
        return rows
    }
    func mkdir(_ path:String) throws {
        _ = try request(14,string(path) + number(UInt32(0)),101)
    }
    func transfer(_ remote: String, _ local: URL, upload: Bool, progress:(Int64)->Void = { _ in }) throws {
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
                try file.write(contentsOf: chunk)
                offset += UInt64(chunk.count)
            }
        }
        _ = try request(4,handle,101)
    }
}
