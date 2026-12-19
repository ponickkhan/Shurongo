import Foundation
import CoreServices

// Preserve real paths for I/O. Never interpret control characters in UI labels.
extension String {
    var safeDisplay:String {
        var result = ""
        for scalar in unicodeScalars {
            switch scalar.value {
            case 0...31,127...159,0x061c,0x200e,0x200f,0x2028...0x202e,0x2066...0x2069:
                result += String(format:"\\u{%04X}",scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

enum RemoteFile {
    // A listed size is an upper bound, even when the peer ignores it.
    static let unknownLimit:Int64 = 256 * 1024 * 1024
    static func quarantine(_ path:URL) throws {
        var info = stat()
        guard lstat(path.path,&info) == 0,
              info.st_mode & S_IFMT == S_IFDIR || (info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1)
        else { throw Failure("Only regular files and folders can be received.") }
        var file = path
        var attributes = URLResourceValues()
        attributes.quarantineProperties = [kLSQuarantineTypeKey as String:kLSQuarantineTypeOtherDownload as String,
                                            kLSQuarantineAgentNameKey as String:"Shurongo"]
        try file.setResourceValues(attributes)
        guard getxattr(path.path,"com.apple.quarantine",nil,0,0,XATTR_NOFOLLOW) > 0 else {
            throw Failure("This destination can’t store macOS quarantine information. Choose another folder.")
        }
    }
    static func quarantineTree(_ root:URL) throws {
        var pending = [root]
        while let path = pending.popLast() {
            try quarantine(path)
            let values = try path.resourceValues(forKeys:[.isDirectoryKey])
            if values.isDirectory == true {
                pending += try fm.contentsOfDirectory(at:path,includingPropertiesForKeys:nil)
            }
        }
    }
}

enum Provider: String, CaseIterable, Codable { case local = "Local", sftp = "SFTP", s3 = "S3" }

struct Entry: Identifiable, Equatable, Codable {
    static func ==(lhs:Entry,rhs:Entry) -> Bool {
        lhs.id == rhs.id && lhs.size == rhs.size && lhs.tag == rhs.tag && lhs.metadata == rhs.metadata
    }
    struct Metadata:Equatable,Codable {
        var modified:Date?
        var created:Date?
        var permissions:UInt32?
        var userID:UInt32?
        var groupID:UInt32?
        var storageClass:String?
    }
    var metadata = Metadata()
    let name: String, folder: Bool, size: Int64?
    var id: Data { Data([folder ? 1 : 0]) + Data(name.utf8) }
    let tag:String?
    var version:LocalVersion?
    init(_ name: String, _ folder: Bool, _ size: Int64? = nil, tag:String? = nil) {
        self.name = name
        self.tag = tag
        self.folder = folder
        self.size = folder ? nil : size
    }
}
// Keep the properties sheet independent of live sessions and credentials.
struct FileDetails:Identifiable {
    let id = UUID()
    let entry:Entry
    let origin:String
    let path:String
    let kind:String
    init(_ entry:Entry,in location:Location) {
        self.entry = entry
        let child = location.child(entry.name)
        switch location.provider {
        case .local:
            origin = "This Mac"
            path = child
            kind = entry.folder ? "Folder" : "File"
        case .sftp:
            origin = "SFTP · " + location.account + ":" + String(location.sftpPort ?? 22)
            path = child
            kind = entry.folder ? "Folder" : "File"
        case .s3:
            origin = location.endpoint.flatMap { $0.isEmpty ? nil : $0 } ?? "Amazon S3"
            path = entry.folder ? location.entering(entry.name).label : "s3://"+location.bucket+"/"+child
            kind = location.bucket.isEmpty ? "Bucket" : entry.folder ? "Folder prefix" : "Object"
        }
    }
}

func validateName(_ name: String) throws {
    guard !["",".",".."].contains(name), !name.utf8.contains(47), !name.utf8.contains(0) else {
        throw Failure("Cannot map this name to a file.")
    }
}
let fm = FileManager.default

// A pane listing has its own cancellation scope, separate from queued transfers.
final class ListingControl {
    let network = DownloadControl(limit:1)
    // Only the listing worker records excluded entries.
    var excluded = 0
    var reviewingTree = false
    private let lock = NSLock()
    private weak var process:Process?
    private var cancelled = false
    func attach(_ child:Process) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled {
            if child.isRunning { child.terminate() }
            throw CancellationError()
        }
        process = child
    }
    func detach(_ child:Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if process === child { process = nil }
        return !cancelled
    }
    func cancel() {
        network.set(paused:false,cancel:true)
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let process,process.isRunning { process.terminate() }
    }
}

struct Location: Codable, Equatable {
    var provider = Provider.local
    var account = ""
    var path = fm.homeDirectoryForCurrentUser.path
    var bucket = ""
    var region = ""
    var sftpPort:UInt16? = nil
    var identityID:UUID? = nil
    var endpoint:String? = nil
    var credentials: SessionKeys? = nil
    var passwordLogin:Bool? = nil
    var fileLink:FileLink? = nil
    enum CodingKeys:String,CodingKey { case provider,account,path,bucket,region,endpoint,identityID,sftpPort,passwordLogin }
    var authLabel:String { credentials != nil ? "Session keys" : account.isEmpty ? "AWS default" : account }
    var label: String {
        switch provider {
        case .local: return path
        case .sftp: return account + (sftpPort.map { ":"+String($0) } ?? "") + " • " + path
        case .s3: return bucket.isEmpty ? "s3://" : "s3://" + bucket + "/" + path
        }
    }
    func child(_ name: String) -> String {
        path + (path.isEmpty || path.hasSuffix("/") ? "" : "/") + name
    }
    func entering(_ name: String) -> Location {
        var next = self
        if provider == .s3 && bucket.isEmpty { next.bucket = name }
        else { next.path = child(name) + (provider == .s3 ? "/" : "") }
        return next
    }
    func parent() -> Location {
        var next = self
        if provider == .s3 {
            if path.isEmpty { next.bucket = "" }
            else { let prefix = path.dropLast(); next.path = prefix.lastIndex(of: "/").map { String(prefix[...$0]) } ?? "" }
        } else if provider == .sftp && (path == "." || path.hasSuffix("/..")) {
            next.path = child("..")
        } else if path != "/" {
            next.path = (path as NSString).deletingLastPathComponent
            if next.path.isEmpty { next.path = "." }
        }
        return next
    }

    func list(control:ListingControl? = nil,hidden:Bool = false,session:SFTP? = nil) throws -> [Entry] {
        try control?.network.checkpoint()
        var items = [Entry]()
        switch provider {
        case .local:
            guard path.hasPrefix("/") else { throw Failure("Use an absolute folder path.") }
            let urls = try fm.contentsOfDirectory(at:URL(fileURLWithPath:path),includingPropertiesForKeys:[],options:hidden || control?.reviewingTree == true ? [] : .skipsHiddenFiles)
            for url in urls {
                // Use one no-follow snapshot for both presentation and conflict checks.
                var info = stat()
                try control?.network.checkpoint()
                guard lstat(url.path,&info) == 0 else {
                    if control?.reviewingTree == true { throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno)) }
                    continue
                }
                if control?.reviewingTree == true && !hidden && info.st_flags & UInt32(UF_HIDDEN) != 0 {
                    control?.excluded += 1
                    continue
                }
                let kind = info.st_mode & S_IFMT
                guard kind == S_IFDIR || kind == S_IFREG else { control?.excluded += 1; continue }
                var entry = Entry(url.lastPathComponent,kind == S_IFDIR,info.st_size)
                func date(_ ts:timespec) -> Date {
                    Date(timeIntervalSince1970:Double(ts.tv_sec) + Double(ts.tv_nsec) / 1_000_000_000)
                }
                entry.metadata = .init(modified:date(info.st_mtimespec),
                    created:info.st_birthtimespec.tv_sec > 0 ? date(info.st_birthtimespec) : nil,
                    permissions:UInt32(info.st_mode & 0o7777),userID:info.st_uid,groupID:info.st_gid)
                entry.version = LocalVersion(info)
                items.append(entry)
            }
        case .sftp: items = try (session ?? SFTP(self,listing:control)).list(path,listing:control)
        case .s3: items = try S3Client(self,control:control?.network).list(path)
        }
        return items.sorted { $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder }
    }
    func copy(_ entry: Entry, to dest: Location, as name:String? = nil, lanes:Int = 4, replacing:LocalVersion? = nil, control:DownloadControl? = nil, session:SFTP? = nil, progress:@escaping (Int64)->Void = { _ in }) throws {
        try validateName(name ?? entry.name)
        try validateName(entry.name)
        guard !entry.folder else { throw Failure("Choose one regular file.") }
        guard dest.provider != .s3 || !dest.bucket.isEmpty else { throw Failure("Choose a destination bucket.") }
        let source = child(entry.name), target = dest.child(name ?? entry.name)
        let relay = provider != .local && dest.provider != .local
        let receive:(Int64)->Void = { progress(relay ? $0 / 2 : $0) }
        let downloading = provider != .local && dest.provider == .local
        let base = downloading ? URL(fileURLWithPath:dest.path,isDirectory:true) : fm.temporaryDirectory
        if provider != .local, let size = entry.size {
            guard size >= 0 else { throw Failure("The remote file has an invalid size.") }
            if let free = try? base.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,
               size > Int64(free) { throw Failure("Not enough space to download this file.") }
        }
        let temp = base.appendingPathComponent(".shurongo-"+UUID().uuidString)
        try fm.createDirectory(at: temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:temp) }
        var file = temp.appendingPathComponent("payload")
        switch provider {
        case .local:
            if let expected = entry.version, LocalVersion(source) != expected {
                throw Failure("The source file changed since review. Select it again.")
            }
            file = URL(fileURLWithPath:source)
        case .sftp:
            guard fm.createFile(atPath:file.path,contents:nil) else { throw Failure("Cannot stage file.") }
            try (session ?? SFTP(self)).transfer(source,file,upload:false,limit:entry.size ?? RemoteFile.unknownLimit,progress:receive)
        case .s3:
            try S3Client(self,progress:receive,control:control,downloadLimit:entry.size ?? RemoteFile.unknownLimit).download(source,entry:entry,to:file,lanes:downloading ? lanes : 1,progress:receive)
        }
        let attributes = try fm.attributesOfItem(atPath:file.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular,
              let bytes = attributes[.size] as? Int64, entry.size == nil || entry.size == bytes else {
            throw Failure("Source changed or download incomplete. Refresh and retry.")
        }
        let transmit:(Int64)->Void = { progress(relay ? bytes/2 + $0/2 : $0) }
        switch dest.provider {
        case .local:
            if downloading {
                try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
                try RemoteFile.quarantine(file)
                try control?.checkpoint()
                if let replacing {
                    guard LocalVersion(target) == replacing else {
                        throw Failure("The destination changed since review. Review the file again.")
                    }
                }
                guard renamex_np(file.path,target,replacing == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
                    throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))
                }
            } else { try fm.copyItem(atPath:file.path,toPath:target) }
        case .sftp: try (session ?? SFTP(dest)).transfer(target,file,upload:true,progress:transmit)
        case .s3:
            try S3Client(dest).upload(file,key:target,size:bytes,progress:transmit)
        }
    }
}

extension Location {
    var acceptsFiles:Bool { provider != .s3 || !bucket.isEmpty }

    func validateFolder(_ name:String,allowHidden:Bool = false) throws {
        guard acceptsFiles else { throw Failure("Open a bucket before creating a folder.") }
        guard !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty, name != ".", name != "..",
              !name.contains("/"), name.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw Failure("Choose a folder name without slashes or control characters.")
        }
        if provider == .local && !allowHidden && name.hasPrefix(".") { throw Failure("Choose a visible name without a leading dot.") }
        if provider == .s3 && (child(name)+"/").utf8.count > 1024 { throw Failure("The full folder path exceeds 1,024 bytes.") }
    }

    func makeFolder(_ name:String,allowHidden:Bool = false,session:SFTP? = nil) throws {
        try validateFolder(name,allowHidden:allowHidden)
        let target = child(name)
        switch provider {
        case .local: try fm.createDirectory(atPath:target,withIntermediateDirectories:false)
        case .sftp: try (session ?? SFTP(self)).mkdir(target)
        case .s3: try S3Client(self).createFolder(target)
        }
    }
}

// A transfer batch has a single source folder. Validate the entire drop before review.
struct FinderBatch {
    let source:Location
    let files:[Entry]

    init(_ urls:[URL],allowFolders:Bool = false) throws {
        guard let first = urls.first, first.isFileURL else { throw Failure("Drop files from Finder.") }
        let parent = first.deletingLastPathComponent().path
        var names = Set<Data>()
        var entries = [Entry]()
        for url in urls {
            guard url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost",
                  url.path.hasPrefix("/"), url.deletingLastPathComponent().path.utf8.elementsEqual(parent.utf8)
            else { throw Failure("Drag files from one Finder folder at a time.") }
            let name = url.lastPathComponent
            try validateName(name)
            var info = stat()
            guard lstat(url.path,&info) == 0, fm.isReadableFile(atPath:url.path),
                  info.st_mode & S_IFMT == S_IFREG || (allowFolders && info.st_mode & S_IFMT == S_IFDIR)
            else { throw Failure(allowFolders ? "Choose readable files or folders without symbolic links." : "Choose readable regular files only.") }
            guard names.insert(Data(name.utf8)).inserted else { continue }
            var entry = Entry(name,info.st_mode & S_IFMT == S_IFDIR,info.st_size)
            if !entry.folder { entry.version = LocalVersion(info) }
            entries.append(entry)
        }
        source = Location(path:parent)
        files = entries
    }
}

struct LocalVersion:Equatable,Codable {
    let device:dev_t, inode:ino_t, seconds:time_t, nanos:Int, size:off_t
    init?(_ path:String) {
        var info = stat()
        guard lstat(path,&info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        self.init(info)
    }
    init(_ info:stat) {
        device = info.st_dev
        inode = info.st_ino
        seconds = info.st_ctimespec.tv_sec
        nanos = info.st_ctimespec.tv_nsec
        size = info.st_size
    }
}

struct CopyItem: Identifiable, Codable {
    var token = UUID()
    var replacing:LocalVersion? = nil
    let entry:Entry
    let target:String
    var sourceParents:[String] = []
    var targetParents:[String] = []
    var path:[String] { targetParents + [target] }
    var displayPath:String { path.joined(separator:"/").safeDisplay }
    var root:Entry { Entry(targetParents.first ?? target,!targetParents.isEmpty || entry.folder) }
    var id:Data { Data(sourceParents.joined(separator:"/").utf8) + Data([0]) + entry.id }
    static func plan(_ files:[Entry], existing:[Entry], keepBoth:Bool) -> [CopyItem] {
        var taken = Set(existing.map(\.name))
        var reserved = taken.union(files.map(\.name))
        var result = [CopyItem]()
        for file in files where !file.folder {
            var name = file.name
            if taken.contains(name) {
                if !keepBoth { continue }
                let ext = (file.name as NSString).pathExtension
                let base = (file.name as NSString).deletingPathExtension
                var index = 1
                repeat {
                    name = base + (index == 1 ? " copy" : " copy \(index)") + (ext.isEmpty ? "" : "."+ext)
                    index += 1
                } while reserved.contains(name)
            }
            taken.insert(name)
            reserved.insert(name)
            result.append(CopyItem(entry:file,target:name))
        }
        return result
    }
}
