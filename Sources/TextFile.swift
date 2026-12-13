import Foundation

struct TextFile:Equatable {
    static let limit = 1024 * 1024
    static let conflict = Failure("The original changed. Your draft is still here. Reopen the file to compare before saving.")
    static let unsupported = Failure("Choose a regular UTF-8 text file up to 1 MB.")
    let bytes:Data
    let mode:UInt32
    let owner:UInt64
    var version:LocalVersion?
    var text:String { String(decoding:bytes.dropFirst(bom ? 3 : 0),as:UTF8.self) }
    var bom:Bool { bytes.starts(with:[239,187,191]) }
    static func check(_ data:Data) throws {
        guard data.count <= limit, !data.contains(0), String(data:data,encoding:.utf8) != nil else { throw unsupported }
    }
    static func local(_ path:String) throws -> TextFile {
        let fd = open(path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw Failure("Can’t open this file. Check access and refresh the folder.") }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? handle.close() }
        var st = stat()
        guard fstat(fd,&st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_size <= limit,
              st.st_nlink == 1, st.st_mode & 0o7000 == 0,
              let version = LocalVersion(path),version.inode == st.st_ino,version.device == st.st_dev else { throw unsupported }
        let bytes = try handle.read(upToCount:limit+1) ?? Data()
        guard bytes.count == st.st_size, LocalVersion(path) == version else { throw conflict }
        try check(bytes)
        return TextFile(bytes:bytes,mode:UInt32(st.st_mode & 0o777),owner:UInt64(st.st_uid)<<32 | UInt64(st.st_gid),version:version)
    }
}

extension Location {
    func checkFileName(_ name:String) throws {
        try validateName(name)
        guard acceptsFiles,!name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              name.rangeOfCharacter(from:.controlCharacters) == nil,
              provider != .s3 || child(name).utf8.count <= 1024 else { throw Failure("Choose a valid file name in a writable folder.") }
    }
    func readText(_ name:String) throws -> TextFile {
        try checkFileName(name)
        switch provider {
        case .local: return try TextFile.local(child(name))
        case .sftp: return try SFTP(self).readText(child(name))
        case .s3: throw Failure("Download this object to edit a local copy.")
        }
    }
    func saveText(_ name:String,bytes:Data,original:TextFile?) throws -> TextFile {
        try checkFileName(name)
        try TextFile.check(bytes)
        let target = child(name)
        switch provider {
        case .sftp: return try SFTP(self).saveText(target,bytes:bytes,original:original)
        case .s3:
            guard original == nil else { throw Failure("Editing existing S3 objects is unavailable.") }
            try S3Client(self).createText(target,bytes:bytes)
            return TextFile(bytes:bytes,mode:0,owner:0)
        case .local:
            let temp = child(".shurongo-"+UUID().uuidString)
            let fd = open(temp,O_CREAT | O_EXCL | O_WRONLY,0o600)
            guard fd >= 0 else { throw Failure("Can’t create a private draft in this folder.") }
            let output = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
            defer { try? output.close(); unlink(temp) }
            try output.write(contentsOf:bytes)
            if let original {
                let source = open(target,O_RDWR | O_NOFOLLOW | O_NONBLOCK)
                guard source >= 0 else { throw Failure("Check write permissions on the original file.") }
                defer { close(source) }
                guard original.owner >> 32 == geteuid(),
                      fcopyfile(source,fd,nil,copyfile_flags_t(COPYFILE_ACL | COPYFILE_XATTR)) == 0,
                      fchown(fd,geteuid(),gid_t(truncatingIfNeeded:original.owner)) == 0,
                      fchmod(fd,mode_t(original.mode)) == 0 else {
                    throw Failure("Can’t preserve this file’s permissions or extended attributes. Use its original editor.")
                }
            }
            try output.synchronize()
            if let original, try TextFile.local(target) != original { throw TextFile.conflict }
            guard renamex_np(temp,target,original == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
                throw Failure("Couldn’t save. Check folder permissions or choose an unused file name.")
            }
            let saved = try TextFile.local(target)
            guard saved.bytes == bytes else { throw TextFile.conflict }
            return saved
        }
    }
}

extension S3Client {
    func createText(_ key:String,bytes:Data) throws {
        try request("PUT",key:key,body:bytes,headers:["if-none-match":"*","content-type":"text/plain; charset=utf-8"])
    }
}

// AppKit selections and glyph ranges use UTF-16. Cache offsets, never the draft text.
// Build only as far as the user has scrolled or moved the insertion point.
struct DraftLines {
    private var starts = [0]
    private var scanned = 0
    private func index(_ offset:Int) -> Int {
        var low = 0, high = starts.count
        while low+1 < high {
            let mid = (low+high)/2
            if starts[mid] <= offset { low = mid } else { high = mid }
        }
        return low
    }
    mutating func invalidate(from offset:Int) {
        // An edit can join or split a CRLF across the edit boundary.
        let keep = index(max(0,offset-1))
        starts.removeSubrange((keep+1)..<starts.count)
        scanned = starts[keep]
    }
    mutating func line(at offset:Int,in source:NSString) -> (number:Int,start:Int) {
        let target = min(max(0,offset),source.length)
        while scanned < target {
            var end = 0, content = 0
            source.getLineStart(nil,end:&end,contentsEnd:&content,for:NSRange(location:scanned,length:0))
            guard end > scanned else { break }
            scanned = end
            if content < end { starts.append(end) }
        }
        let i = index(target)
        return (i+1,starts[i])
    }
}
