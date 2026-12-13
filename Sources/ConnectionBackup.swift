import Foundation
import CryptoKit
import CommonCrypto

// Positive allowlist: never encode Host, SavedConnection or the preference domain into a backup.
struct ConnectionBackup:Codable {
    struct Record:Codable,Hashable {
        enum Kind:String,Codable { case ssh = "SSH", sftp = "SFTP", s3 = "S3" }
        let kind:Kind
        let name:String
        let group:String
        let favorite:Bool
        let address:String
        let port:String
        let folder:String
        let region:String
        let passwordLogin:Bool

        init(_ host:Host) {
            kind = .ssh
            name = host.name
            group = host.group
            favorite = host.favorite
            address = host.address
            port = host.port
            folder = ""
            region = ""
            passwordLogin = false
        }
        init?(_ item:SavedConnection) {
            let l = item.location
            guard l.provider != .local,(l.endpoint ?? "").isEmpty else { return nil }
            kind = l.provider == .sftp ? .sftp : .s3
            name = item.name
            group = item.group ?? ""
            favorite = item.favorite
            address = kind == .sftp ? l.account : l.bucket
            port = kind == .sftp ? l.sftpPort.map(String.init) ?? "" : ""
            folder = l.path
            region = kind == .s3 ? l.region : ""
            passwordLogin = kind == .sftp && l.passwordLogin == true
        }
        var label:String {
            let target = kind == .s3 ? "s3://"+address+"/"+folder : address+(port.isEmpty ? "" : ":"+port)
            return kind.rawValue+"    "+(name.isEmpty ? "" : name+"    ")+target
        }
        func validate() throws {
            for value in [name,group,address,port,folder,region] {
                guard value.utf8.count <= 4096,value.rangeOfCharacter(from:.controlCharacters) == nil else { throw invalid }
            }
            if kind == .s3 {
                guard address.isEmpty || address.range(of:#"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z"#,options:.regularExpression) != nil,
                      region.isEmpty || region.range(of:#"^[a-z0-9-]{1,64}\z"#,options:.regularExpression) != nil else { throw invalid }
            } else {
                try checkHost(address)
                guard port.isEmpty || (UInt16(port) ?? 0) > 0 else { throw invalid }
            }
        }
    }
    let created:Date
    let records:[Record]
    static let maxBytes = 786432
    private static let invalid = Failure("This backup is damaged or uses an unsupported format.")
    private static let marker = Data("SHB1".utf8)
    private static let hostKey = "savedHosts.v1"
    private static let fileKey = "vault.connections.v1"

    private static func load<T:Decodable>(_ key:String,_ store:UserDefaults) throws -> [T] {
        guard store.object(forKey:key) != nil else { return [] }
        guard let data = store.data(forKey:key) else { throw invalid }
        if data.isEmpty { return [] }
        guard let list = try? JSONDecoder().decode([T].self,from:data) else {
            throw Failure("Couldn’t read the current connections. Nothing was changed.")
        }
        return list
    }
    static func capture(_ store:UserDefaults = .standard) throws -> Self {
        let hosts:[Host] = try load(hostKey,store)
        let files:[SavedConnection] = try load(fileKey,store)
        return Self(created:Date(),records:hosts.map(Record.init)+files.compactMap(Record.init))
    }
    // Re-read immediately before applying. Never reuse a backed-up ID or resolve credentials.
    @MainActor func merge(_ store:UserDefaults = .standard) throws -> Int {
        var hosts:[Host] = try Self.load(Self.hostKey,store)
        var files:[SavedConnection] = try Self.load(Self.fileKey,store)
        var known = Set(hosts.map(Record.init)+files.compactMap(Record.init))
        var added = 0
        for r in records where known.insert(r).inserted {
            try r.validate()
            switch r.kind {
            case .ssh:
                hosts.append(Host(name:r.name,address:r.address,port:r.port,group:r.group,favorite:r.favorite))
            case .sftp,.s3:
                let location = r.kind == .sftp
                    ? Location(provider:.sftp,account:r.address,path:r.folder,sftpPort:UInt16(r.port),passwordLogin:r.passwordLogin ? true : nil)
                    : Location(provider:.s3,path:r.folder,bucket:r.address,region:r.region)
                files.append(SavedConnection(name:r.name,location:location,favorite:r.favorite,group:r.group))
            }
            added += 1
        }
        if added > 0 {
            let h = try JSONEncoder().encode(hosts), f = try JSONEncoder().encode(files)
            store.set(h,forKey:Self.hostKey)
            store.set(f,forKey:Self.fileKey)
        }
        return added
    }
    private static func derive(_ phrase:String,salt:Data) throws -> SymmetricKey {
        let bytes = Array(phrase.precomposedStringWithCanonicalMapping.utf8)
        guard !bytes.isEmpty,bytes.count <= 4096 else { throw Failure("Check your backup password.") }
        var result = [UInt8](repeating:0,count:32)
        let status = salt.withUnsafeBytes { s in
            bytes.withUnsafeBytes { p in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),p.bindMemory(to:Int8.self).baseAddress,bytes.count,
                    s.bindMemory(to:UInt8.self).baseAddress,salt.count,CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),600_000,&result,32)
            }
        }
        guard status == kCCSuccess else { throw invalid }
        return SymmetricKey(data:result)
    }
    func encrypt(_ phrase:String,owner:String = "") throws -> Data {
        guard !records.isEmpty else { throw Failure("There are no supported connections to back up.") }
        guard phrase.trimmingCharacters(in:.whitespacesAndNewlines).count >= 12 else {
            throw Failure("Choose a separate backup password with at least 12 characters.")
        }
        for record in records { try record.validate() }
        let data = try JSONEncoder().encode(self)
        guard data.count <= Self.maxBytes-48 else { throw Failure("The backup is larger than 768 KB.") }
        let salt = SymmetricKey(size:.bits128).withUnsafeBytes { Data($0) }
        let key = try Self.derive(phrase,salt:salt)
        let box = try AES.GCM.seal(data,using:key,authenticating:Self.marker+Data(owner.utf8))
        guard let combined = box.combined else { throw Self.invalid }
        return Self.marker+salt+combined
    }
    static func decrypt(_ data:Data,_ phrase:String,owner:String = "") throws -> Self {
        guard (48...maxBytes).contains(data.count),data.starts(with:marker) else { throw invalid }
        let key = try derive(phrase,salt:Data(data.dropFirst(4).prefix(16)))
        let box = try AES.GCM.SealedBox(combined:data.dropFirst(20))
        guard let plain = try? AES.GCM.open(box,using:key,authenticating:marker+Data(owner.utf8)) else {
            throw Failure("Check your backup password. The backup may also have changed or been damaged.")
        }
        guard let backup = try? JSONDecoder().decode(Self.self,from:plain),!backup.records.isEmpty else { throw invalid }
        for record in backup.records { try record.validate() }
        return backup
    }
}
