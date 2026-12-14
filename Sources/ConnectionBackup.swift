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
        var environment:SessionEnvironment?

        init(_ host:Host) {
            kind = .ssh
            environment = host.environment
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
    var projects:[Project]?
    var layouts:[Project] { projects ?? [] }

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
        let saved:[Project] = try load(ProjectStore.key,store)
        let layouts = try saved.map { try $0.portable() }
        return Self(created:Date(),records:hosts.map(Record.init)+files.compactMap(Record.init),projects:layouts.isEmpty ? nil : layouts)
    }
    // Re-read immediately before applying. Never reuse a backed-up ID or resolve credentials.
    @MainActor func merge(_ store:UserDefaults = .standard,includeProjects:Bool = true,
                          replacements:[UUID:ProjectLink] = [:]) throws -> Int {
        var hosts:[Host] = try Self.load(Self.hostKey,store)
        var files:[SavedConnection] = try Self.load(Self.fileKey,store)
        var known = Set(hosts.map(Record.init)+files.compactMap(Record.init))
        var added = 0
        for r in records where known.insert(r).inserted {
            try r.validate()
            switch r.kind {
            case .ssh:
                hosts.append(Host(name:r.name,address:r.address,port:r.port,group:r.group,favorite:r.favorite,environment:r.environment))
            case .sftp,.s3:
                let location = r.kind == .sftp
                    ? Location(provider:.sftp,account:r.address,path:r.folder,sftpPort:UInt16(r.port),passwordLogin:r.passwordLogin ? true : nil)
                    : Location(provider:.s3,path:r.folder,bucket:r.address,region:r.region)
                files.append(SavedConnection(name:r.name,location:location,favorite:r.favorite,group:r.group))
            }
            added += 1
        }
        let h = try JSONEncoder().encode(hosts), f = try JSONEncoder().encode(files)
        let connections = added
        if includeProjects && !layouts.isEmpty {
            let library = store === UserDefaults.standard ? ProjectStore.shared : ProjectStore(defaults:store)
            let catalog = ProjectCatalog(hosts:hosts,files:files,tunnels:Tunnel.decode(store.data(forKey:Tunnel.storage) ?? Data()))
            let incoming = try layouts.map { try $0.portable(home:fm.homeDirectoryForCurrentUser.path,resolve:{ link in
                guard let chosen = replacements[link.id] else { return nil }
                guard link.kind == chosen.kind,catalog.available(chosen) else {
                    throw Failure("A selected connection changed. Review the backup again.")
                }
                return chosen
            }) }
            added += try library.importLayouts(incoming)
        }
        if connections > 0 {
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
        guard !records.isEmpty || !layouts.isEmpty else { throw Failure("There are no supported connections or projects to back up.") }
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
        guard let backup = try? JSONDecoder().decode(Self.self,from:plain),!backup.records.isEmpty || !backup.layouts.isEmpty else { throw invalid }
        let references = backup.layouts.flatMap(\.links)
        guard Set(references.map(\.id)).count == references.count,
              Set(backup.layouts.map(\.id)).count == backup.layouts.count else { throw invalid }
        for layout in backup.layouts { _ = try layout.portable() }
        for record in backup.records { try record.validate() }
        return backup
    }
}

// Backup IDs only join the review controls to their placeholders. Neither IDs
// nor route fingerprints from a file can identify a live connection on this Mac.
extension Project {
    fileprivate func portable(home:String = "~",resolve:(ProjectLink)throws -> ProjectLink? = { _ in nil }) throws -> Project {
        let invalid = Failure("A project in this backup has an invalid layout or folder.")
        guard valid,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              ([name]+links.map(\.name)).allSatisfy({ $0.utf8.count <= 4096 && $0.rangeOfCharacter(from:.controlCharacters) == nil })
        else { throw invalid }
        func reference(_ link:ProjectLink) throws -> ProjectLink {
            if let replacement = try resolve(link) { return replacement }
            return ProjectLink(kind:link.kind,id:UUID(),name:link.name,fingerprint:Data(),environment:link.environment)
        }
        var result = Project(name:name,pinned:pinned,splits:splits,stacked:stacked,selected:selected,focused:focused)
        for pane in terminals {
            switch pane {
            case .local(_,let studio): result.terminals.append(.local(path:home,studio:studio))
            case .ssh(let link):
                guard link.kind == .ssh else { throw invalid }
                result.terminals.append(.ssh(try reference(link)))
            }
        }
        for var folder in folders {
            folder.id = UUID()
            if let link = folder.target {
                guard link.kind != .tunnel,folder.problem == nil,folder.path.utf8.count <= 4096,
                      folder.bucket.utf8.count <= 255,link.kind == .s3 || folder.bucket.isEmpty else { throw invalid }
                folder.target = try reference(link)
            } else {
                folder.path = home
                folder.bucket = ""
            }
            result.folders.append(folder)
        }
        result.tunnels = try tunnels.map(reference)
        guard result.valid else { throw invalid }
        return result
    }
}
