import Foundation
import CryptoKit

struct DirectoryIdentity:Codable,Equatable {
    let device:dev_t
    let inode:ino_t
    init(_ path:String) throws {
        var info = stat()
        guard lstat(path,&info) == 0,info.st_mode & S_IFMT == S_IFDIR else {
            throw Failure("A folder is unavailable or has been replaced. Review the transfer.")
        }
        device = info.st_dev
        inode = info.st_ino
    }
}

// No live Location, authentication material, UI labels or error strings on disk.
struct TransferEndpoint:Codable {
    let provider:Provider
    let path:String
    let binding:Data
    let savedID:UUID?
    let settings:Data?
    let directory:DirectoryIdentity?

    init(_ location:Location,link:ProjectLink?) throws {
        provider = location.provider
        path = location.path
        savedID = link?.id
        settings = link?.fingerprint
        directory = provider == .local ? try DirectoryIdentity(path) : nil
        let json = JSONEncoder()
        json.outputFormatting = [.sortedKeys]
        var hash = SHA256()
        hash.update(data:try json.encode(location)) // Location.CodingKeys excludes keys and FileLink
        if let login = location.fileLink {
            var host = login.host
            host.id = UUID(uuidString:"00000000-0000-0000-0000-000000000000")!
            hash.update(data:ProjectLink.ssh(host).fingerprint)
        }
        if let keys = location.credentials { hash.update(data:Data(keys.access.utf8)) }
        else if provider == .s3 {
            let env = ProcessInfo.processInfo.environment
            let (keys,region) = try AWSProfiles.local(env).resolve(location.account,env:env)
            hash.update(data:Data(keys.access.utf8))
            if location.region.isEmpty { hash.update(data:Data(region.utf8)) }
        }
        binding = Data(hash.finalize())
    }
    func require(_ location:Location,link:ProjectLink?) throws {
        let other = try TransferEndpoint(location,link:link)
        guard provider == other.provider,binding == other.binding,directory == other.directory,
              savedID == other.savedID,settings == other.settings else {
            throw Failure("Open the original connection and folder. Its identity or settings changed.")
        }
    }
}

struct TransferTicket:Codable,Identifiable {
    let version:Int
    let id:UUID
    let project:UUID?
    let from:TransferEndpoint
    let to:TransferEndpoint
    let items:[CopyItem]
    let rightward:Bool
    let lanes:Int
    let total:Int64?
    init(_ plan:TransferPlan,_ jobs:[CopyItem]) throws {
        version = 1
        id = plan.id
        project = plan.project
        from = try TransferEndpoint(plan.from,link:plan.sourceLink)
        to = try TransferEndpoint(plan.to,link:plan.destinationLink)
        items = jobs
        rightward = plan.rightward
        lanes = plan.parallelism
        var bytes:Int64 = 0,unknown = false
        for job in jobs where !job.entry.folder {
            if let count = job.entry.size {
                guard count >= 0,count <= Int64.max-bytes else { throw Failure("Invalid transfer size.") }
                bytes += count
            } else { unknown = true }
        }
        total = unknown ? nil : bytes
        try validate()
    }
    func validate() throws {
        guard version == 1, !items.isEmpty, (1...12).contains(lanes),
              Set(items.map(\.token)).count == items.count else { throw Failure("Unknown or damaged transfer format.") }
        var sum:Int64 = 0
        for item in items {
            for part in item.sourceParents + item.path + [item.entry.name] { try validateName(part) }
            let size = item.entry.size ?? 0
            guard size >= 0,size <= Int64.max-sum else { throw Failure("Invalid size in transfer review.") }
            sum += size
        }
    }
    func require(_ plan:TransferPlan) throws {
        guard id == plan.id, project == plan.project else { throw Failure("Open the original project.") }
        try from.require(plan.from,link:plan.sourceLink)
        try to.require(plan.to,link:plan.destinationLink)
    }
}

struct TransferPoint:Codable {
    enum Phase:String,Codable { case pending, partial, placing, done }
    struct Part:Codable,Equatable {
        let etag:String
        let checksum:String
        let length:Int
    }
    var phase = Phase.pending
    var confirmed:Int64 = 0
    var payload:Int64 = 0
    var validation:Int64 = 0
    var digest:Data?
    var sourceDigest:Data?
    var uploadID:String?
    var parts:[Part] = []
    var localParent:DirectoryIdentity?
    var createdDirectory:DirectoryIdentity?
    var localStage:LocalVersion?
    var stageID = UUID()
    var stageName:String { ".shurongo-" + stageID.uuidString + ".partial" }
}

struct TransferJournalError:LocalizedError {
    var errorDescription:String? { "Couldn’t save transfer progress. Check disk space and permissions, then review Transfers." }
}

// One exclusive lease per batch, including across separate app processes.
// Immutable manifest, small independent receipts. A checkpoint never rewrites
// the entire folder. Sync file data before renaming each record into place.
final class TransferJournal {
    static let root:URL = {
        #if TESTING || OLONGHON_WORKSPACE
        return fm.temporaryDirectory.appendingPathComponent("transfer-tests-"+UUID().uuidString)
        #else
        return fm.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Shurongo/Transfers")
        #endif
    }()
    let folder:URL
    private var lease:Int32 = -1
    let id:UUID
    static func prepare(_ root:URL) throws {
        try fm.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        _ = try DirectoryIdentity(root.path)
        guard chmod(root.path,0o700) == 0 else { throw TransferJournalError() }
        var url = root, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
    }
    init(_ id:UUID,root:URL = TransferJournal.root,create:Bool = false) throws {
        self.id = id
        folder = root.appendingPathComponent(id.uuidString)
        if create {
            try Self.prepare(root)
            guard mkdir(folder.path,0o700) == 0 else { throw TransferJournalError() }
        }
        let fd = open(folder.path,O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw Failure("Transfer storage is unavailable.") }
        guard flock(fd,LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw Failure("This transfer is already open in another window or process.")
        }
        lease = fd
    }
    deinit { if lease >= 0 { close(lease) } }
    private func put<T:Encodable>(_ value:T,_ name:String) throws {
        let temp = ".writing"
        unlinkat(lease,temp,0)
        let fd = openat(lease,temp,O_CREAT | O_EXCL | O_NOFOLLOW | O_WRONLY | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw TransferJournalError() }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { unlinkat(lease,temp,0) }
        do {
            let data = try PropertyListEncoder().encode(value)
            try handle.write(contentsOf:Data(SHA256.hash(data:data)))
            try handle.write(contentsOf:data)
            try handle.synchronize()
            try handle.close()
            guard renameat(lease,temp,lease,name) == 0, fsync(lease) == 0 else { throw TransferJournalError() }
        } catch { throw TransferJournalError() }
    }
    private func read<T:Decodable>(_ type:T.Type,_ name:String) throws -> T {
        let bytes = try Data(contentsOf:folder.appendingPathComponent(name))
        let data = bytes.dropFirst(32)
        guard bytes.count > 32,bytes.prefix(32).elementsEqual(SHA256.hash(data:data)) else {
            throw Failure("A transfer record is damaged.")
        }
        return try PropertyListDecoder().decode(type,from:Data(data))
    }
    func save(_ ticket:TransferTicket) throws { try put(ticket,"manifest") }
    func load() throws -> TransferTicket {
        let ticket = try read(TransferTicket.self,"manifest")
        guard ticket.id == id else { throw Failure("Unexpected batch ID.") }
        try ticket.validate()
        return ticket
    }
    func save(_ point:TransferPoint,for item:CopyItem) throws { try put(point,item.token.uuidString) }
    func point(_ item:CopyItem) throws -> TransferPoint {
        var info = stat()
        if fstatat(lease,item.token.uuidString,&info,AT_SYMLINK_NOFOLLOW) != 0 {
            guard errno == ENOENT else { throw Failure("Cannot inspect a transfer checkpoint.") }
            return TransferPoint()
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw Failure("Unexpected transfer checkpoint.") }
        let point = try read(TransferPoint.self,item.token.uuidString)
        guard point.confirmed >= 0,point.confirmed <= (item.entry.size ?? Int64.max),
              point.validation >= 0,point.payload >= 0,point.parts.count <= 10000 else {
            throw Failure("Invalid transfer checkpoint.")
        }
        return point
    }
    func markCleanup() throws {
        if !needsCleanup { try put(["pending":true],"cleanup") }
    }
    var needsCleanup:Bool { fm.fileExists(atPath:folder.appendingPathComponent("cleanup").path) }
    // The original cleanup marker only contained "pending". Missing or
    // unreadable consent must never release a source.
    var sourceUnlocked:Bool {
        guard needsCleanup,let flags = try? read([String:Bool].self,"cleanup") else { return false }
        return flags["pending"] == true && flags["sourceUnlocked"] == true
    }
    func unlockUploadSource() throws {
        let ticket = try load()
        guard needsCleanup,ticket.from.provider == .local,ticket.to.provider == .sftp else {
            throw Failure("Only discarded SFTP uploads can release their local files.")
        }
        try put(["pending":true,"sourceUnlocked":true],"cleanup")
    }
    // An unavailable SFTP server may never accept a cleanup request. Keep
    // the receipts for manual recovery, outside the list of resumable jobs.
    func archiveUploadCleanup() throws {
        let ticket = try load()
        guard needsCleanup,ticket.from.provider == .local,ticket.to.provider == .sftp else {
            throw Failure("Only discarded SFTP uploads can be removed this way.")
        }
        try fm.moveItem(at:folder,to:folder.appendingPathExtension("archived"))
    }

    // Download partials are local. Do not resolve the original cloud account
    // or start an SSH session just to remove this job's staging files.
    func discardDownload() throws {
        let ticket = try load()
        guard ticket.to.provider == .local,[Provider.sftp,.s3].contains(ticket.from.provider),
              let root = ticket.to.directory else { throw Failure("This is not a local download.") }
        try markCleanup()
        for item in ticket.items where !item.entry.folder {
            let saved = try point(item)
            guard saved.phase == .partial || saved.phase == .placing else { continue }
            try removePartial(saved,under:ticket.to.path,root:root,parents:item.targetParents)
        }
        try retire()
    }

    private func removePartial(_ saved:TransferPoint,under path:String,root:DirectoryIdentity,parents:[String]) throws {
        let changed = Failure("The download folder or partial file changed. Restore the original folder and try again.")
        let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
        var dir = open(path,flags)
        guard dir >= 0 else { throw changed }
        defer { close(dir) }
        var info = stat()
        func matches(_ expected:DirectoryIdentity) -> Bool {
            fstat(dir,&info) == 0 && info.st_dev == expected.device && info.st_ino == expected.inode
        }
        guard matches(root) else { throw changed }
        for component in parents {
            let child = openat(dir,component,flags)
            guard child >= 0 else { throw changed }
            close(dir)
            dir = child
        }
        guard let parent = saved.localParent,matches(parent) else { throw changed }
        // A previous cleanup may have stopped between unlink and retirement.
        if fstatat(dir,saved.stageName,&info,AT_SYMLINK_NOFOLLOW) != 0 {
            if errno == ENOENT { return }
            throw changed
        }
        guard let original = saved.localStage,info.st_mode & S_IFMT == S_IFREG,info.st_nlink == 1,
              info.st_dev == original.device,info.st_ino == original.inode,info.st_size >= saved.confirmed else { throw changed }
        guard unlinkat(dir,saved.stageName,0) == 0 else { throw Failure("Couldn’t remove the partial download. Check folder permissions.") }
    }
    func retire() throws {
        // Detach atomically before removing metadata, so a crash during cleanup
        // cannot turn an already completed batch into an interrupted one.
        let retired = folder.appendingPathExtension("finished")
        try fm.moveItem(at:folder,to:retired)
        try fm.removeItem(at:retired)
    }
    struct Snapshot {
        let ticket:TransferTicket
        let cleanup:Bool
        let sourceUnlocked:Bool
        let completed:Int
        let verified:Int64
        let payload:Int64
        let validation:Int64
    }
    static func discover(_ root:URL = TransferJournal.root) throws -> ([Snapshot],Int) {
        try prepare(root)
        var results:[Snapshot] = [], damaged = 0
        for folder in try fm.contentsOfDirectory(at:root,includingPropertiesForKeys:nil) {
            if folder.pathExtension == "unreadable" { damaged += 1; continue }
            guard let id = UUID(uuidString:folder.lastPathComponent) else { continue }
            do {
                let journal = try TransferJournal(id,root:root)
                do {
                    let ticket = try journal.load()
                    var done = 0, bytes:Int64 = 0, payload:Int64 = 0, validation:Int64 = 0
                    for job in ticket.items {
                        let point = try journal.point(job)
                        if point.phase == .done { done += 1 }
                        bytes += point.confirmed
                        payload += point.payload
                        validation += point.validation
                    }
                    results.append(Snapshot(ticket:ticket,cleanup:journal.needsCleanup,sourceUnlocked:journal.sourceUnlocked,
                                            completed:done,verified:bytes,payload:payload,validation:validation))
                } catch {
                    try fm.moveItem(at:folder,to:folder.appendingPathExtension("unreadable"))
                    damaged += 1
                }
            } catch { if !fm.fileExists(atPath:folder.path) { continue }; throw error }
        }
        return (results,damaged)
    }
}
