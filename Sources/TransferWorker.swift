import Foundation
import CryptoKit

struct RetryPolicy {
    var jitter:()->Double = { .random(in:0.85...1.15) }
    func delay(_ error:Error,attempt:Int) -> Double? {
        guard (0..<3).contains(attempt) else { return nil }
        let transient = (error as? URLError).map {
            [.timedOut,.networkConnectionLost,.cannotConnectToHost,.notConnectedToInternet,.dnsLookupFailed].contains($0.code)
        } ?? false
        let service = error as? TemporaryDownloadError
        guard transient || service != nil else { return nil }
        let wait = max(service?.retryAfter ?? 0,Double(1 << attempt)*jitter())
        return wait <= 30 ? wait : nil
    }
}

struct TransferProgress {
    var completed = 0
    var committed:Int64 = 0
    var payload:Int64 = 0
    var validation:Int64 = 0
    // Transient S3 bytes for the UI only. Recovery uses committed exclusively.
    var receiving:Int64 = 0
    var displayed:Int64 { committed + receiving }
    var message = ""
    var active = ""
    var retryAt:Date?
}

// A single writer owns each journal. Remote reads can run in parallel but
// checkpoints only advance through contiguous, synchronized blocks.
final class TransferWorker {
    static let block = 8 * 1024 * 1024
    let plan:TransferPlan
    let journal:TransferJournal
    let gate:DownloadControl
    let emit:(TransferProgress)->Void
    var policy = RetryPolicy()
    var wait:(Double)throws -> Void
    var session:SFTP?
    var progress = TransferProgress()
    var point = TransferPoint()
    var base = TransferProgress()
    var failed:[CopyItem] = []
    var failures:[String] = []
    var item:CopyItem!
    var from:Location
    var to:Location
    var source:String { from.child(item.entry.name) }
    var target:String { to.child(item.target) }
    var stage:String { to.child(point.stageName) }
    var mismatch:Failure { Failure("Integrity check failed. The source or staged data changed. Review before restarting.") }
    #if TESTING
    var hook:((String)throws -> Void)?
    #endif
    init(_ plan:TransferPlan,_ journal:TransferJournal,_ gate:DownloadControl,emit:@escaping(TransferProgress)->Void = { _ in }) {
        self.plan = plan
        from = plan.from
        to = plan.to
        self.journal = journal
        self.gate = gate
        self.emit = emit
        wait = { try gate.backoff($0) }
    }
    func emitDownloadProgress(_ size:Int64,received:Int64) {
        var live = progress
        live.committed = base.committed + point.confirmed
        live.payload = base.payload + point.payload
        live.message = ""
        live.retryAt = nil
        // A full progress bar requires a durable final block.
        live.receiving = min(received,max(0,size-point.confirmed-1))
        emit(live)
    }
    func checkpoint(_ message:String = "",downloadBlock:Int64? = nil) throws {
        // Future ranges can finish first. Keep their bytes out of this receipt.
        point.payload += gate.takePayload(upTo:downloadBlock ?? .max)
        try journal.save(point,for:item)
        progress.committed = base.committed + point.confirmed
        progress.payload = base.payload + point.payload
        progress.validation = base.validation + point.validation
        progress.message = message
        progress.retryAt = nil
        if downloadBlock == nil { emit(progress) }
        #if TESTING
        try hook?("checkpoint")
        #endif
    }
    func placing() throws {
        try gate.checkpoint()
        point.phase = .placing
        try checkpoint("Checking final placement")
        #if TESTING
        try hook?("before")
        #endif
    }
    func retry(_ error:Error,attempt:inout Int) throws -> Bool {
        try gate.checkpoint()
        guard let delay = policy.delay(error,attempt:attempt) else { return false }
        attempt += 1
        progress.message = "Connection interrupted · retry \(attempt) of 3"
        progress.retryAt = Date().addingTimeInterval(delay)
        emit(progress)
        try wait(delay)
        try gate.checkpoint()
        progress.retryAt = nil
        progress.message = ""
        return true
    }
    func run(cleanup:Bool = false) throws {
        let ticket = try journal.load()
        try ticket.require(plan)
        if cleanup && ticket.to.provider == .local && ticket.from.provider != .local {
            try gate.checkpoint()
            return try journal.discardDownload()
        }
        guard cleanup || !journal.needsCleanup else { throw Failure("This transfer is awaiting cleanup.") }
        if cleanup && !journal.needsCleanup { try journal.markCleanup() }
        var blocked = Set<[String]>()
        var directories = [[String]:DirectoryIdentity]()
        defer { session = nil }
        for job in ticket.items {
            try gate.checkpoint()
            item = job
            point = try journal.point(job)
            if point.phase == .done {
                if let identity = point.createdDirectory { directories[job.path] = identity }
                progress.completed += 1
                progress.committed += point.confirmed
                progress.payload += point.payload
                progress.validation += point.validation
                continue
            }
            if cleanup && (job.entry.folder || point.phase == .pending) { continue }
            if blocked.contains(job.targetParents) {
                if job.entry.folder { blocked.insert(job.path) }
                failed.append(job)
                continue
            }
            base = progress
            progress.active = job.displayPath
            var attempt = 0
            while true {
                do {
                    try gate.checkpoint()
                    try ticket.require(plan)
                    let remote = plan.from.provider == .sftp ? plan.from : plan.to
                    if remote.provider == .sftp && session == nil && (plan.from.provider == .local || plan.to.provider == .local) {
                        guard remote.passwordLogin != true || remote.fileLink != nil else { throw Failure("Reconnect SFTP before resuming.") }
                        session = try SFTP(remote)
                        try session?.bind(gate)
                    }
                    from = try plan.from.checkedFolder(job.sourceParents,session:session)
                    to = try plan.to.checkedFolder(job.targetParents,session:session)
                    if to.provider == .local {
                        let parent = try DirectoryIdentity(to.path)
                        if let expected = directories[job.targetParents] ?? point.localParent,expected != parent { throw mismatch }
                        point.localParent = parent
                    }
                    if cleanup {
                        try discard()
                        break
                    }
                    if job.entry.folder {
                        if point.phase == .placing {
                            let existing = try to.list(hidden:true,session:session)
                            guard !existing.contains(where:{ $0.name == job.target }) else {
                                throw Failure("Folder creation was interrupted. Review its destination.")
                            }
                        }
                        try placing()
                        try job.execute(from:plan.from,to:plan.to,session:session,control:gate)
                        if to.provider == .local {
                            let identity = try DirectoryIdentity(target)
                            directories[job.path] = identity
                            point.createdDirectory = identity
                        }
                    } else if to.provider == .local && from.provider != .local {
                        try download(attempt:&attempt)
                    } else if from.provider == .local && to.provider != .local {
                        try upload()
                    } else {
                        guard point.phase != .placing else { throw Failure("Review the previous copy before restarting.") }
                        try placing()
                        try job.execute(from:plan.from,to:plan.to,control:gate)
                        point.confirmed = job.entry.size ?? 0
                    }
                    #if TESTING
                    try hook?("after")
                    #endif
                    point.phase = .done
                    progress.completed += 1
                    try checkpoint()
                    break
                } catch {
                    if error is TransferJournalError { throw error }
                    let traffic = gate.takePayload()
                    // Resolution may fail before either nested folder is available.
                    if point.phase == .placing && plan.to.provider == .s3 && point.uploadID != nil {
                        point.validation += traffic
                    } else { point.payload += traffic }
                    try journal.save(point,for:job)
                    progress.payload = base.payload + point.payload
                    progress.validation = base.validation + point.validation
                    progress.committed = base.committed + point.confirmed
                    emit(progress)
                    try gate.checkpoint()
                    if error is CancellationError { throw error }
                    if !cleanup,point.phase != .placing,!(point.phase == .partial && plan.to.provider == .s3 && point.uploadID == nil),
                       try retry(error,attempt:&attempt) {
                        session = nil
                        continue
                    }
                    session = nil // A failed window can leave outstanding replies.
                    if cleanup { throw error }
                    failed.append(job)
                    if job.entry.folder { blocked.insert(job.path) }
                    let reason = error is Failure || error is S3RequestFailure ? error.localizedDescription : "Check connectivity, permissions and available space."
                    failures.append(job.displayPath + " — " + reason.safeDisplay)
                    break
                }
            }
        }
        if failed.isEmpty { try journal.retire() }
    }

    // Verification can outlast the copy. Report it independently without
    // advancing the durable offset or mixing readback bytes into throughput.
    private var nextUpdate:TimeInterval = 0
    private func verifying(_ label:String,_ checked:Int64,_ length:Int64) {
        guard length > 0 else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard checked == 0 || now >= nextUpdate else { return }
        nextUpdate = now + 0.25
        var value = progress
        value.message = label + " · " + String(Int(100 * Double(checked)/Double(length))) + "%"
        value.committed = base.committed + point.confirmed
        value.payload = base.payload + point.payload
        value.validation = base.validation + point.validation
        value.retryAt = nil
        emit(value)
    }
    func localHash(_ path:String,count:Int64) throws -> SHA256 {
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:path))
        defer { try? file.close() }
        var left = count,hash = SHA256()
        while left > 0 {
            // FileHandle can retain bridged buffers until the enclosing task ends.
            try autoreleasepool {
                try gate.checkpoint()
                if count > Self.block { verifying("Checking local file",count-left,count) }
                guard let data = try file.read(upToCount:Int(min(Int64(Self.block),left))),!data.isEmpty else { throw mismatch }
                hash.update(data:data)
                left -= Int64(data.count)
            }
        }
        return hash
    }
    func remoteHash(_ path:String,length:Int64,label:String = "Verifying remote file") throws -> Data {
        var offset:Int64 = 0, hash = SHA256()
        while offset < length {
            try autoreleasepool {
                if length > Self.block { verifying(label,offset,length) }
                let n = Int(min(Int64(Self.block),length-offset))
                let data = try session!.readBlock(path,at:offset,count:n,received:{ point.validation += Int64($0) }) { try self.gate.checkpoint() }
                hash.update(data:data)
                offset += Int64(n)
            }
        }
        return Data(hash.finalize())
    }
    func checkStage() throws {
        guard let current = LocalVersion(stage),let saved = point.localStage,
              current.device == saved.device,current.inode == saved.inode,current.size >= point.confirmed else { throw mismatch }
    }
    func download(attempt:inout Int) throws {
        guard let size = item.entry.size, size >= point.confirmed else { throw Failure("Refresh the file to verify its size.") }
        let path = URL(fileURLWithPath:stage)
        if point.phase != .placing,let free = try URL(fileURLWithPath:to.path).resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           size-point.confirmed > Int64(free) { throw Failure("Not enough free space for this download.") }
        if point.phase == .placing,LocalVersion(stage) == nil {
            guard let final = LocalVersion(target), final.size == size,final.inode == point.localStage?.inode,
                  try Data(localHash(target,count:size).finalize()) == point.digest else { throw mismatch }
            return
        }
        let original = try session?.snapshot(source)
        if let attributes = original {
            guard attributes.0 == size,item.entry.metadata.modified == nil || item.entry.metadata.modified == attributes.1 else { throw mismatch }
            // Pin the entire source before the first write. On resume, the
            // already downloaded prefix is verified on both ends below. The
            // normal reads supply the suffix for the original SHA-256 check.
            if point.sourceDigest == nil {
                guard point.phase == .pending else { throw mismatch }
                point.sourceDigest = try remoteHash(source,length:size,label:"Checking SFTP source")
            }
        }
        if point.phase == .pending {
            let fd = open(stage,O_RDWR | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC,0o600)
            guard fd >= 0 else { throw Failure("Cannot create a private partial file.") }
            close(fd)
            point.localStage = LocalVersion(stage)
            point.phase = .partial
            try checkpoint()
        }
        try checkStage()
        var hash = try localHash(stage,count:point.confirmed)
        guard point.confirmed == 0 || Data(hash.finalize()) == point.digest else { throw mismatch }
        if session != nil && point.confirmed > 0 {
            guard try remoteHash(source,length:point.confirmed,label:"Checking saved progress") == point.digest else { throw mismatch }
        }
        let fd = open(stage,O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw mismatch }
        let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd,&info) == 0,info.st_ino == point.localStage?.inode,info.st_nlink == 1 else { throw mismatch }
        try file.truncate(atOffset:UInt64(point.confirmed))
        try file.seekToEnd()
        let s3 = from.provider == .s3 ? try S3Client(from,control:gate) : nil
        if s3 != nil && item.entry.tag == nil { throw Failure("Missing S3 object version. Refresh and review the file.") }
        if size > 0,point.confirmed == size,let s3 {
            let check = try s3.request("HEAD",key:source,headers:["if-match":item.entry.tag!])
            guard check.tag == item.entry.tag,check.length == size else { throw mismatch }
        }
        if size == 0,let s3 {
            let reply = try s3.request(key:source,headers:["if-match":item.entry.tag!])
            guard reply.data.isEmpty,reply.tag == item.entry.tag else { throw mismatch }
        }
        func write(_ data:Data) throws {
            try file.write(contentsOf:data)
            hash.update(data:data)
            try file.synchronize()
            point.confirmed += Int64(data.count)
            point.digest = Data(hash.finalize())
            point.localStage = LocalVersion(stage)
            try checkpoint(downloadBlock:s3 == nil ? nil : Int64(data.count))
        }
        if s3 != nil,let tag = item.entry.tag {
            try downloadRanges(from,source,tag:tag,size:size,attempt:&attempt,write:write)
        } else if let session {
            while point.confirmed < size {
                try autoreleasepool {
                    try gate.checkpoint()
                    let n = Int(min(Int64(Self.block),size-point.confirmed))
                    let data = try session.readBlock(source,at:point.confirmed,count:n,received:{ point.payload += Int64($0) }) {
                        try self.gate.checkpoint()
                    }
                    try write(data)
                }
            }
        } else { throw mismatch }
        point.digest = Data(hash.finalize())
        guard LocalVersion(stage)?.size == size,try Data(localHash(stage,count:size).finalize()) == point.digest,
              point.sourceDigest == nil || point.sourceDigest == point.digest else { throw mismatch }
        if let sftp = session,let original {
            guard try sftp.snapshot(source) == original else { throw mismatch }
        }
        try RemoteFile.quarantine(path)
        try placing()
        if let expected = item.replacing,LocalVersion(target) != expected { throw Failure("Destination changed since review.") }
        guard renamex_np(stage,target,item.replacing == nil ? UInt32(RENAME_EXCL) : 0) == 0 else {
            throw Failure("Destination already exists or cannot be written.")
        }
    }

    func upload() throws {
        guard let version = item.entry.version,LocalVersion(source) == version else { throw mismatch }
        let size = version.size
        let digest = try Data(localHash(source,count:size).finalize())
        if let expected = point.sourceDigest,expected != digest { throw mismatch }
        point.sourceDigest = digest
        if to.provider == .s3 { try uploadS3(size); return }
        let sftp = session!
        if point.phase == .placing {
            let list = try sftp.list(to.path)
            if list.contains(where:{ $0.name == item.target }) {
                guard !list.contains(where:{ $0.name == point.stageName }),
                      try sftp.snapshot(target).0 == size,try remoteHash(target,length:size) == digest else { throw mismatch }
                return
            }
        }
        if point.phase == .pending {
            try checkpoint()
            try sftp.writeBlock(stage,at:0,bytes:Data(),create:true) { }
            point.phase = .partial
            try checkpoint()
        }
        let staged = try sftp.snapshot(stage).0
        guard staged >= point.confirmed,staged <= size else { throw mismatch }
        if staged > 0 && staged < size {
            guard try remoteHash(stage,length:staged,label:"Checking saved progress") == Data(localHash(source,count:staged).finalize()) else { throw mismatch }
        }
        point.confirmed = staged
        let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:source))
        defer { try? file.close() }
        try file.seek(toOffset:UInt64(staged))
        while point.confirmed < size {
            try autoreleasepool {
                try gate.checkpoint()
                guard let bytes = try file.read(upToCount:Self.block),!bytes.isEmpty,
                      bytes.count <= size-point.confirmed else { throw mismatch }
                let offset = point.confirmed
                try sftp.writeBlock(stage,at:offset,bytes:bytes,create:false,sent:{ point.payload += Int64($0) }) { try self.gate.checkpoint() }
                // The server acknowledged every write and CLOSE. Verify the
                // entire staged file once before publication, or the prefix
                // before resuming if this run is interrupted.
                point.confirmed += Int64(bytes.count)
                try checkpoint()
            }
        }
        let stagedVersion = try sftp.snapshot(stage)
        guard stagedVersion.0 == size, LocalVersion(source) == version,
              try remoteHash(stage,length:size,label:"Verifying upload") == digest,
              try sftp.snapshot(stage) == stagedVersion, LocalVersion(source) == version else { throw mismatch }
        point.digest = digest
        try placing()
        try sftp.publishStage(stage,to:target)
    }

    func discard() throws {
        guard point.phase != .done,!item.entry.folder else { return }
        if to.provider == .s3 && point.phase == .partial && point.uploadID == nil {
            throw Failure("Multipart initiation was interrupted before the service returned an ID. Check bucket cleanup.")
        }
        if let id = point.uploadID {
            try S3Client(to,control:gate).request("DELETE",key:target,query:["uploadId":id])
        } else if point.phase != .pending,from.provider == .local,to.provider == .sftp {
            guard let version = item.entry.version,LocalVersion(source) == version,let session else { throw mismatch }
            let length = try session.snapshot(stage).0
            guard length <= version.size, try remoteHash(stage,length:length) == Data(localHash(source,count:length).finalize()) else { throw mismatch }
            try session.removeStage(stage)
        }
        point = TransferPoint()
        try checkpoint()
    }
}
