import Foundation
import CryptoKit

struct SSHIdentity: Identifiable, Codable {
    static let storage = "ssh.identities.v1"
    var id = UUID()
    var name:String
    let path:String
    let publicKey:String
    let fingerprint:String
    private let fileDigest:Data
    var useKeychain:Bool
    var algorithm:String { String(publicKey.prefix { $0 != " " }) }

    static func decode(_ data:Data) -> [SSHIdentity] {
        (try? JSONDecoder().decode([SSHIdentity].self,from:data)) ?? []
    }
    static func resolve(_ id:UUID,defaults:UserDefaults = .standard) throws -> SSHIdentity {
        guard let identity = decode(defaults.data(forKey:storage) ?? Data()).first(where:{ $0.id == id }) else {
            throw Failure("This identity is missing. Choose a key in Shurongo Keychain.")
        }
        guard try digest(identity.path) == identity.fileDigest else {
            throw Failure("The private key file changed. Check the fingerprint and link it again.")
        }
        return identity
    }
    static func fileOptions(_ path:String) throws -> [String] {
        guard path.hasPrefix("/"), !path.contains("%"), !path.contains("$"),
              path.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw Failure("Choose an absolute key path without SSH expansion characters.")
        }
        return ["-i",path,"-oIdentitiesOnly=yes"]
    }
    func options() throws -> [String] {
        try Self.fileOptions(path) + (useKeychain ? ["-oUseKeychain=yes"] : [])
    }
    private static func digest(_ path:String) throws -> Data {
        _ = try fileOptions(path)
        var info = stat()
        guard lstat(path,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_uid == getuid(),
              info.st_size > 0,info.st_size <= 1024*1024 else {
            throw Failure("Choose a private key file owned by your account. Links and public keys aren’t supported.")
        }
        guard info.st_mode & 0o077 == 0 else { throw Failure("Other accounts can access this key. Restrict file permissions to your account first.") }
        return Data(SHA256.hash(data:try Data(contentsOf:URL(fileURLWithPath:path))))
    }
    // OpenSSH reads the passphrase through a private pipe, never through command arguments.
    private static func run(_ arguments:[String],passphrase:String,confirm:Bool = false) throws -> String {
        guard passphrase.utf8.count < 256,passphrase.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw Failure("Use a passphrase under 256 bytes without control characters.")
        }
        let process = Process(), input = Pipe(), output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh-keygen")
        process.arguments = arguments
        process.environment = ["SSH_ASKPASS_REQUIRE":"never","LC_ALL":"C"]
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try input.fileHandleForWriting.write(contentsOf:Data(String(repeating:passphrase+"\n",count:confirm ? 2 : 1).utf8))
        try input.fileHandleForWriting.close()
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure(confirm ? "Couldn’t create the key pair." : "Couldn’t unlock this private key. Check the file and its passphrase.")
        }
        return String(decoding:data,as:UTF8.self)
    }

    static func link(name:String,path:String,passphrase:String,useKeychain:Bool) throws -> SSHIdentity {
        let before = try digest(path)
        let fields = try run(["-y","-f",path],passphrase:passphrase).split(whereSeparator:{ $0.isWhitespace })
        guard fields.count >= 2,let blob = Data(base64Encoded:String(fields[1])),
              try digest(path) == before else { throw Failure("Couldn’t verify the key. Select the private file again.") }
        let fingerprint = Data(SHA256.hash(data:blob)).base64EncodedString().replacingOccurrences(of:"=",with:"")
        return SSHIdentity(name:name,path:path,publicKey:fields.prefix(2).joined(separator:" "),fingerprint:"SHA256:"+fingerprint,fileDigest:before,useKeychain:useKeychain)
    }

    static func generate(name:String,passphrase:String,useKeychain:Bool,allowPlain:Bool = false,
                         root:URL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/shurongo")) throws -> SSHIdentity {
        guard (allowPlain && passphrase.isEmpty) || !passphrase.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw Failure("Enter a passphrase to protect your new key.") }
        let attributes:[FileAttributeKey:Any] = [.posixPermissions:0o700]
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:attributes)
        let directory = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:directory,withIntermediateDirectories:false,attributes:attributes)
        let path = directory.appendingPathComponent("id_ed25519").path
        do {
            _ = try run(["-q","-t","ed25519","-f",path,"-C","Shurongo"],passphrase:passphrase,confirm:true)
            return try link(name:name,path:path,passphrase:passphrase,useKeychain:useKeychain)
        } catch {
            try? fm.removeItem(at:directory)
            throw error
        }
    }
}

struct PastedKey {
    let bytes:Data
    let format:String
    let encrypted:Bool

    init(_ text:String) throws {
        guard text.utf8.count <= 1024*1024 else { throw Failure("This is too large for an SSH key.") }
        let lines = text.trimmingCharacters(in:.whitespacesAndNewlines)
            .replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").components(separatedBy:"\n")
        guard let first = lines.first, let label = ["OPENSSH","RSA","EC","ENCRYPTED",""].first(where:{
            first == "-----BEGIN "+($0.isEmpty ? "" : $0+" ")+"PRIVATE KEY-----"
        }) else {
            if lines.first?.hasPrefix("ssh-") == true || lines.first?.hasPrefix("ecdsa-") == true {
                throw Failure("This is a public key. To sign in, paste the matching private key.")
            }
            throw Failure("Copy the entire private key, including the BEGIN and END lines.")
        }
        guard lines.count >= 3,lines.last == first.replacingOccurrences(of:"BEGIN",with:"END"),
              !lines.dropFirst().dropLast().contains(where:{ $0.contains("-----") }) else {
            throw Failure("Paste one complete private key, including the END line.")
        }
        if label == "OPENSSH" {
            guard let blob = Data(base64Encoded:lines.dropFirst().dropLast().joined()),
                  blob.starts(with:Data("openssh-key-v1\0".utf8)),blob.count >= 23 else {
                throw Failure("Incomplete OpenSSH key. Copy the entire block again.")
            }
            encrypted = !blob.dropFirst(15).starts(with:Data([0,0,0,4])+Data("none".utf8))
            format = "OpenSSH"
        } else {
            encrypted = label == "ENCRYPTED" || lines.contains { $0.contains("Proc-Type: 4,ENCRYPTED") }
            format = "PEM"
        }
        bytes = Data((lines.joined(separator:"\n")+"\n").utf8)
    }
}

extension SSHIdentity {
    static func importing(_ input:PastedKey,name:String,passphrase:String,useKeychain:Bool,existing:[SSHIdentity],allowPlain:Bool = false,
                          root:URL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/shurongo")) throws -> SSHIdentity {
        guard (allowPlain && !input.encrypted && passphrase.isEmpty) || !passphrase.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw Failure(input.encrypted ? "Enter this key’s passphrase." : "Set a passphrase to protect this key on disk.")
        }
        let attributes:[FileAttributeKey:Any] = [.posixPermissions:0o700]
        let staging = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false,attributes:attributes)
        defer { try? fm.removeItem(at:staging) }
        let file = staging.appendingPathComponent("identity")
        guard fm.createFile(atPath:file.path,contents:input.bytes,attributes:[.posixPermissions:0o600]) else {
            throw Failure("Couldn’t prepare a private key file.")
        }
        if !input.encrypted && !passphrase.isEmpty {
            _ = try run(["-q","-p","-P","","-f",file.path],passphrase:passphrase,confirm:true)
        }
        let identity = try link(name:name,path:file.path,passphrase:passphrase,useKeychain:useKeychain)
        if let same = existing.first(where:{ $0.fingerprint == identity.fingerprint }) {
            throw Failure("This key is already saved as "+same.name+".")
        }
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:attributes)
        let directory = root.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:directory,withIntermediateDirectories:false,attributes:attributes)
        let target = directory.appendingPathComponent("identity")
        do {
            try fm.moveItem(at:file,to:target)
            try (identity.publicKey+"\n").write(to:target.appendingPathExtension("pub"),atomically:true,encoding:.utf8)
            return SSHIdentity(name:name,path:target.path,publicKey:identity.publicKey,fingerprint:identity.fingerprint,fileDigest:identity.fileDigest,useKeychain:useKeychain)
        } catch {
            try? fm.removeItem(at:directory)
            throw error
        }
    }
}
