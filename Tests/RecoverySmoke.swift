import Foundation
import CryptoKit

// In-process S3 transport. Requests still go through Shurongo's signer and XML
// parser. The server generates block i as 8 MiB of byte i+1, with no AWS login.
private final class ObjectFixture {
    var parts = [Int:String]()
    var starts = [Int]()
    var calls = 0,aborts = 0,completions = 0
    var errorStatus:Int?
    var badPart = false
    var lostAcknowledgement = false
    let width = TransferWorker.block
    func send(_ request:URLRequest,_ output:URL?) throws -> AWSReply {
        calls += 1
        precondition(request.url?.host == "folders.invalid" && request.value(forHTTPHeaderField:"Authorization") != nil)
        var result = (status:200,data:Data(),tag:"version",length:Int64?.none,checksum:String?.none,contentRange:String?.none)
        if let status = errorStatus { return AWSReply(status:status,data:Data(),region:nil,tag:nil) }
        let query = URLComponents(url:request.url!,resolvingAgainstBaseURL:false)?.queryItems ?? []
        func value(_ name:String) -> String? { query.first { $0.name == name }?.value }
        switch request.httpMethod {
        case "HEAD": result.length = Int64(width*16)
        case "GET" where value("uploadId") != nil:
            let xml = parts.keys.sorted().map { i in
                "<Part><PartNumber>\(i)</PartNumber><Size>\(width)</Size><ETag>p\(i)</ETag><ChecksumSHA256>\(parts[i]!)</ChecksumSHA256></Part>"
            }.joined()
            result.data = Data("<ListPartsResult>\(xml)</ListPartsResult>".utf8)
        case "GET":
            precondition(request.value(forHTTPHeaderField:"If-Match") == "version")
            let bounds = String(request.value(forHTTPHeaderField:"Range")!.dropFirst(6))
            let offset = Int(bounds.split(separator:"-")[0])!
            starts.append(offset)
            result.status = 206
            result.contentRange = "bytes \(bounds)/\(width*16)"
            result.data = Data(repeating:UInt8(offset/width+1),count:width)
        case "POST" where value("uploads") != nil:
            result.data = Data("<InitiateMultipartUploadResult><UploadId>job-id</UploadId></InitiateMultipartUploadResult>".utf8)
        case "PUT":
            let n = Int(value("partNumber")!)!
            let data = request.httpBody!
            precondition(data == Data(repeating:UInt8(n),count:width))
            let sum = TransferWorker.checksum(data)
            precondition(request.value(forHTTPHeaderField:"x-amz-checksum-sha256") == sum)
            parts[n] = sum
            result.tag = "p\(n)"
            result.checksum = badPart ? "bad" : sum
        case "POST":
            precondition(parts.count == 16 && request.value(forHTTPHeaderField:"If-None-Match") == "*")
            completions += 1
            if lostAcknowledgement { throw URLError(.networkConnectionLost) }
            result.data = Data("<CompleteMultipartUploadResult/>".utf8)
        case "DELETE": aborts += 1
        default: fatalError("Unexpected request")
        }
        return AWSReply(status:result.status,data:result.data,region:nil,tag:result.tag,contentRange:result.contentRange,checksum:result.checksum,length:result.length)
    }
}

enum RecoverySmoke {
    static func throughputChecks() {
        // A shared bottleneck should settle at fewer requests. Don't attribute
        // the tail of a larger trial to a smaller request count.
        var shared = S3RangeTuner(limit:12,bytes:0,now:0)
        precondition(shared.target == 4)
        shared.observe(bytes:1_200_000,now:4,running:4)
        precondition(shared.target == 6)
        shared.observe(bytes:2_400_000,now:8,running:6)
        precondition(shared.target == 4)
        shared.observe(bytes:3_600_000,now:12,running:6)
        shared.observe(bytes:11_400_000,now:38,running:4)
        precondition(shared.target == 2)
        shared.observe(bytes:12_600_000,now:42,running:2)
        precondition(shared.target == 2)

        var scaling = S3RangeTuner(limit:12,bytes:0,now:0)
        var bytes:Int64 = 0
        for (index,target) in [6,8,10,12,12].enumerated() {
            bytes += Int64(scaling.target)*4_000_000
            scaling.observe(bytes:bytes,now:Double(index+1)*4,running:scaling.target)
            precondition(scaling.target == target)
        }
        scaling.backOff(bytes:bytes,now:21)
        scaling.observe(bytes:bytes+4_000_000,now:25,running:6)
        precondition(scaling.target == 6)
        var legacy = S3RangeTuner(limit:1,bytes:512,now:0)
        legacy.observe(bytes:40_000_000,now:1,running:1)
        precondition(legacy.target == 1)
        print("PASS adaptive S3 limits on shared and scaling links, cooldown after retry and saved cap")

        var meter = TransferRate()
        var speed:Double = 0
        for tick in 0...48 {
            // Four UI updates per second, one 300 KB burst per second.
            speed = meter.sample(Int64(tick/4)*300_000,now:Double(tick)/4)
            if tick >= 24 { precondition(speed == 300_000) }
        }
        precondition(meter.sample(3_600_000,now:18) == 0)
        precondition(meter.sample(0,now:19) == 0)
        precondition(meter.sample(200_000,now:20) == 200_000)
        print("PASS rolling transfer rate smooths bursts, expires on stalls and resets on restart")
    }

    static func windowChecks() throws {
        func packet(_ id:UInt32,_ body:[UInt8]) -> Packet {
            Packet(data:Data([103])+number(id)+field(Data(body)))
        }
        var window = SFTPWindow(pending:[7:0..<3,8:3..<6])
        var data = Data(count:6)
        var later = packet(8,[4,5,6])
        _ = try window.accept(&later,upload:false,into:&data)
        var repeated = packet(8,[4,5,6])
        rejects { _ = try window.accept(&repeated,upload:false,into:&data) }
        var first = packet(7,[1])
        let short = try window.accept(&first,upload:false,into:&data)
        precondition(short.gap == 1..<3 && short.count == 1)
        window.pending[9] = short.gap
        var remainder = packet(9,[2,3])
        _ = try window.accept(&remainder,upload:false,into:&data)
        precondition(window.pending.isEmpty && data == Data([1,2,3,4,5,6]))
        for bad in [packet(10,[]),packet(10,[1,2]),packet(11,[1])] {
            var reply = bad
            window.pending = [10:0..<1]
            rejects { _ = try window.accept(&reply,upload:false,into:&data) }
        }
        window.pending = [1:0..<1,2:1..<3]
        var ack = Packet(data:Data([101])+number(UInt32(2))+number(UInt32(0)))
        let second = try window.accept(&ack,upload:true,into:&data)
        precondition(second.count == 2 && window.pending.count == 1)
        var denied = Packet(data:Data([101])+number(UInt32(1))+number(UInt32(3)))
        rejects { _ = try window.accept(&denied,upload:true,into:&data) }
        print("PASS SFTP reordered replies, short read gaps, duplicate IDs, invalid lengths and rejected writes")
    }
    static func rejects(_ action:()throws->Void) {
        do { try action(); fatalError("Expected rejection") } catch {}
    }
    // The child is a separate copy of this test executable. It is killed
    // strictly at the requested boundary, without running Swift cleanup.
    static func placementChild() throws -> Bool {
        let args = CommandLine.arguments
        guard args.count == 5,args[1] == "--placement-test",let id = UUID(uuidString:args[2]),
              ["before","after"].contains(args[3]),let fixture = UUID(uuidString:args[4]) else { return false }
        let scratch = fm.temporaryDirectory.appendingPathComponent(fixture.uuidString)
        let journal = try TransferJournal(id,root:scratch.appendingPathComponent("journal"))
        let cloud = Location(provider:.s3,path:"isolated/",bucket:"demo-bucket",endpoint:"https://folders.invalid",
            credentials:SessionKeys(access:"example-access",secret:"example-private",token:"token-sentinel"))
        let server = ObjectFixture()
        S3Client.fixtureTransport = server.send
        let ticket = try journal.load()
        let plan = TransferPlan(id:id,items:ticket.items.map(\.entry),from:cloud,to:Location(path:scratch.path),existing:[],rightward:true,parallelism:1)
        let run = TransferWorker(plan,journal,DownloadControl())
        run.hook = { stage in if stage == args[3] { kill(getpid(),SIGKILL) } }
        try run.run()
        fatalError("Missed placement boundary")
    }
    static func run() throws {
        throughputChecks()
        try windowChecks()
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = scratch.appendingPathComponent("journal")
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        defer { try? fm.removeItem(at:scratch); S3Client.fixtureTransport = nil }
        let mac = Location(path:scratch.path)
        try mac.makeFolder("server")
        let sftp = Location(provider:.sftp,account:"fixture.invalid",path:mac.child("server"))
        let cloud = Location(provider:.s3,path:"isolated/",bucket:"demo-bucket",endpoint:"https://folders.invalid",
            credentials:SessionKeys(access:"example-access",secret:"example-private",token:"token-sentinel"))
        let fixture = ObjectFixture()
        S3Client.fixtureTransport = fixture.send
        let file = URL(fileURLWithPath:mac.child("payload"))
        precondition(fm.createFile(atPath:file.path,contents:nil))
        let input = try FileHandle(forWritingTo:file)
        var expected = SHA256()
        for n in 1...16 {
            let block = Data(repeating:UInt8(n),count:TransferWorker.block)
            try input.write(contentsOf:block)
            expected.update(data:block)
        }
        try input.close()
        let digest = Data(expected.finalize())
        // Cancel between windows, before a second batch can leave the client.
        // The subsystem is disposable, just as it is when a worker stops.
        for upload in [false,true] {
            let client = try SFTP(sftp)
            let control = DownloadControl()
            try client.bind(control)
            let limit = SFTPWindow.depth * SFTPWindow.packetSize
            var received = 0
            func check() throws {
                if received > 0 { control.set(paused:false,cancel:true) }
                try control.checkpoint()
            }
            do {
                if upload {
                    try client.writeBlock(sftp.child("partial"),at:0,bytes:Data(count:limit+1),
                                          create:true,sent:{ received += $0 },check:check)
                } else {
                    _ = try client.readBlock(file.path,at:0,count:limit+1,received:{ received += $0 },check:check)
                }
                fatalError("Ignored cancellation between SFTP windows")
            } catch is CancellationError {}
            precondition(received == limit)
            if upload {
                precondition(LocalVersion(sftp.child("partial"))?.size == Int64(limit))
                try fm.removeItem(atPath:sftp.child("partial"))
            }
        }
        print("PASS cancellation between SFTP read and write windows stops further requests")
        let size = Int64(16*TransferWorker.block),cut = Int64(10*TransferWorker.block)
        let entry = try mac.list().first { $0.name == "payload" }!
        let object = Entry("payload",false,size,tag:"version")
        func make(_ from:Location,_ to:Location,_ row:Entry,_ name:String,lanes:Int = 1) throws -> (TransferPlan,CopyItem) {
            let plan = TransferPlan(items:[row],from:from,to:to,existing:[],rightward:true,parallelism:lanes)
            let job = CopyItem(entry:row,target:name)
            let ticket = try TransferTicket(plan,[job])
            let journal = try TransferJournal(plan.id,root:root,create:true)
            try journal.save(ticket)
            rejects { _ = try TransferJournal(plan.id,root:root) }
            let bytes = try Data(contentsOf:journal.folder.appendingPathComponent("manifest"))
            for marker in ["example-access","example-private","token-sentinel","folders.invalid","Authorization","fixture.invalid"] {
                precondition(bytes.range(of:Data(marker.utf8)) == nil)
            }
            let perms = try fm.attributesOfItem(atPath:journal.folder.path)[.posixPermissions] as! NSNumber
            precondition(perms.intValue == 0o700)
            return (plan,job)
        }
        func worker(_ plan:TransferPlan,emit:@escaping(TransferProgress)->Void = { _ in }) throws -> TransferWorker {
            try TransferWorker(plan,TransferJournal(plan.id,root:root),DownloadControl(),emit:emit)
        }
        func interrupt(_ plan:TransferPlan,_ cutoff:Int64) throws {
            let run = try worker(plan)
            // A background transfer can run for hours without returning to the
            // run loop. Check the lifetime of one autoreleased object per block
            // instead of relying on a machine-specific resident memory limit.
            weak var previous:NSObject?
            run.hook = { [unowned run] stage in
                guard stage == "checkpoint",run.point.phase == .partial,run.point.confirmed > 0 else { return }
                precondition(previous == nil,"Temporary buffers survived the next checkpoint")
                let marker = NSObject()
                previous = marker
                _ = Unmanaged.passRetained(marker).autorelease()
                if run.point.confirmed == cutoff { throw CancellationError() }
            }
            do { try run.run(); fatalError("Interruption missing \(run.failures)") } catch is CancellationError {}
            precondition(previous == nil,"Cancellation retained block temporaries")
        }
        let policy = RetryPolicy(jitter:{1})
        precondition(policy.delay(TemporaryDownloadError(status:429,retryAfter:9),attempt:1) == 9)
        precondition(policy.delay(TemporaryDownloadError(status:503,retryAfter:60),attempt:0) == nil)
        precondition(AWSReply.retryDelay("Thu, 01 Jan 1970 00:00:15 GMT",now:Date(timeIntervalSince1970:0)) == 15)
        print("PASS service retry guidance and maximum automatic wait")
        print("SHA256 128 MiB",Signing.hex(digest))
        for (a,b,name) in [(mac,sftp,"sftp-up"),(sftp,mac,"sftp-down"),(cloud,mac,"s3-down"),(mac,cloud,"s3-up")] {
            let row = try a.provider == .sftp ? sftp.list().first { $0.name == "sftp-up" }! : a.provider == .s3 ? object : entry
            let (plan,_) = try make(a,b,row,name)
            try interrupt(plan,cut)
            let calls = fixture.calls
            let (recovered,damaged) = try TransferJournal.discover(root)
            precondition(recovered.count == 1 && damaged == 0 && recovered[0].verified == cut && calls == fixture.calls)
            var checks = [TransferProgress]()
            let run = try worker(plan) { update in
                if update.message.hasSuffix("%") { checks.append(update) }
            }
            fixture.starts = []
            try run.run()
            precondition(run.failed.isEmpty && run.progress.completed == 1,"\(run.failures)")
            precondition(run.point.digest == digest && run.point.payload-cut == size-cut)
            if a.provider == .sftp || b.provider == .sftp {
                precondition(run.point.validation == size+cut,"Redundant SFTP verification reads")
                let saved = checks.filter { $0.message.hasPrefix("Checking saved progress") }
                precondition(!saved.isEmpty && saved.allSatisfy { $0.committed == cut && $0.payload == cut })
                if b.provider == .sftp {
                    let final = checks.filter { $0.message.hasPrefix("Verifying upload") }
                    precondition(!final.isEmpty && final.allSatisfy { $0.committed == size && $0.payload == size })
                }
            }
            if a.provider == .s3 { precondition(fixture.starts == (10..<16).map { $0*TransferWorker.block }) }
            if b.provider != .s3 {
                let received = try Data(contentsOf:URL(fileURLWithPath:b.child(name)),options:.mappedIfSafe)
                precondition(Data(SHA256.hash(data:received)) == digest)
            } else { precondition(fixture.parts.count == 16 && fixture.completions == 1) }
            if b.provider == .local { try fm.removeItem(atPath:b.child(name)) }
            print("PASS",name,"checkpoint",cut,"resumed",run.point.payload-cut,"validation",run.point.validation)
        }
        print("PASS per-block autorelease pools drain before the next checkpoint and on cancellation")
        // A slow first range must not hide received bytes. A slow third
        // range must not prevent the next request after the first commit.
        do {
            defer { S3Client.fixtureTransport = fixture.send }
            let width = TransferWorker.block
            let length = 4*width+19
            let remote = Entry("pipeline",false,Int64(length),tag:"version")
            let (plan,job) = try make(cloud,mac,remote,"pipeline",lanes:3)
            let first = DispatchSemaphore(value:0), third = DispatchSemaphore(value:0)
            let lock = NSLock()
            var starts = [Int]()
            S3Client.fixtureTransport = { request,_ in
                let bounds = request.value(forHTTPHeaderField:"Range")!.dropFirst(6)
                let offset = Int(bounds.split(separator:"-")[0])!
                let n = min(width,length-offset)
                precondition(request.value(forHTTPHeaderField:"If-Match") == "version")
                precondition(bounds == "\(offset)-\(offset+n-1)")
                lock.lock(); starts.append(offset); lock.unlock()
                if offset == 0 { precondition(first.wait(timeout:.now()+5) == .success,"No live progress before first commit") }
                if offset == width*2 { precondition(third.wait(timeout:.now()+5) == .success,"Stopped at a batch boundary") }
                if offset == width*3 { third.signal() }
                return AWSReply(status:206,data:Data(repeating:UInt8(offset/width+1),count:n),
                                region:nil,tag:"version",contentRange:"bytes \(bounds)/\(length)")
            }
            var updates = [TransferProgress]()
            let run = try worker(plan) { p in
                if p.committed == 0 && p.receiving > 0 {
                    precondition(p.payload == 0 && p.displayed == width)
                    first.signal()
                }
                updates.append(p)
            }
            var offsets = [Int64]()
            run.hook = { [unowned run] event in
                if event=="checkpoint",run.point.phase == .partial {
                    let saved = try run.journal.point(job)
                    precondition(saved.payload == saved.confirmed)
                    offsets.append(saved.confirmed)
                }
            }
            try run.run()
            precondition(run.failed.isEmpty && starts.sorted() == (0..<5).map{$0*width})
            precondition(offsets == [0,width,2*width,3*width,4*width,length].map(Int64.init))
            precondition(updates.map(\.displayed) == updates.map(\.displayed).sorted())
            precondition(run.progress.receiving == 0 && run.point.payload == length)
            let url = URL(fileURLWithPath:mac.child("pipeline"))
            let data = try Data(contentsOf:url)
            precondition(data.count == length)
            for i in 0..<5 {
                let part = data[i*width..<min((i+1)*width,length)]
                precondition(part == Data(repeating:UInt8(i+1),count:part.count))
            }
            try fm.removeItem(at:url)
            print("PASS S3 live progress, rolling requests, ordered durable checkpoints, short tail and no duplicate traffic")
        }
        do {
            defer { S3Client.fixtureTransport = fixture.send }
            let width = TransferWorker.block
            let length = width*2+19
            let remote = Entry("retry-range",false,Int64(length),tag:"version")
            let (plan,_) = try make(cloud,mac,remote,"retry-range",lanes:3)
            let lock = NSLock()
            var starts = [Int]()
            S3Client.fixtureTransport = { request,_ in
                let bounds = request.value(forHTTPHeaderField:"Range")!.dropFirst(6)
                let offset = Int(bounds.split(separator:"-")[0])!
                lock.lock()
                let fail = offset == width && !starts.contains(offset)
                starts.append(offset)
                lock.unlock()
                if fail { throw URLError(.timedOut) }
                let data = Data(repeating:UInt8(offset/width+1),count:min(width,length-offset))
                return AWSReply(status:206,data:data,region:nil,tag:"version",contentRange:"bytes \(bounds)/\(length)")
            }
            let run = try worker(plan)
            var delays = [Double]()
            run.policy.jitter = { 1 }
            run.wait = { delays.append($0) }
            try run.run()
            precondition(run.failed.isEmpty && delays == [1])
            precondition(starts.sorted() == [0,width,width,2*width])
            precondition(run.point.payload == length && run.point.confirmed == length)
            try fm.removeItem(atPath:mac.child("retry-range"))
            print("PASS S3 timeout retries only the failed range and retains completed neighbours")
        }
        // Damage acknowledged bytes before the final readback. The worker
        // must refuse publication even for a same-length staging file.
        let tiny = Data(repeating:42,count:TransferWorker.block+19)
        let sample = "verification"
        let localURL = URL(fileURLWithPath:mac.child(sample))
        let remoteURL = URL(fileURLWithPath:sftp.child(sample))
        try tiny.write(to:localURL)
        let sampleRow = try mac.list().first { $0.name == sample }!
        let (corruptUpload,_) = try make(mac,sftp,sampleRow,"blocked")
        do {
            let run = try worker(corruptUpload)
            run.hook = { [unowned run] event in
                if event=="checkpoint",run.point.phase == .partial,run.point.confirmed == tiny.count {
                    let f = try FileHandle(forWritingTo:URL(fileURLWithPath:run.stage))
                    try f.write(contentsOf:Data([1]))
                    try f.close()
                }
            }
            try run.run()
            precondition(run.failed.count==1 && run.point.validation==tiny.count)
            precondition(!fm.fileExists(atPath:sftp.child("blocked")))
            try tiny.write(to:URL(fileURLWithPath:run.stage))
        }
        try worker(corruptUpload).run(cleanup:true)
        // A renamed upload directory must not cause cleanup to guess a path.
        // Restoring its exact name lets Discard verify the staged bytes again.
        do {
            let moved = "copy test", original = "copy 2"
            try sftp.makeFolder(moved)
            let job = CopyItem(entry:sampleRow,target:sample,targetParents:[original])
            let plan = TransferPlan(items:[sampleRow],from:mac,to:sftp,existing:[],rightward:true)
            var point = TransferPoint()
            point.phase = .partial
            point.confirmed = 1024
            try tiny.prefix(1024).write(to:URL(fileURLWithPath:sftp.entering(moved).child(point.stageName)))
            try Data().write(to:URL(fileURLWithPath:sftp.entering(moved).child("keep")))
            do {
                let journal = try TransferJournal(plan.id,root:root,create:true)
                try journal.save(TransferTicket(plan,[job]))
                try journal.save(point,for:job)
            }
            rejects { try worker(plan).run(cleanup:true) }
            let entries = try sftp.list().filter { $0.name == moved }
            let restore = FileAction(kind:.rename,location:sftp,items:entries)
            try restore.apply(restore.review(),name:original)
            try worker(plan).run(cleanup:true)
            let retained = try sftp.entering(original).list(hidden:true)
            precondition(retained.map(\.name) == ["keep"])
            try fm.removeItem(atPath:sftp.child(original))
            print("PASS renamed SFTP upload blocks cleanup until restored, then Discard removes only the verified partial")
        }
        try tiny.write(to:remoteURL)
        for offset in [0,TransferWorker.block+1] {
            let remoteRow = try sftp.list().first { $0.name == sample }!
            let (plan,_) = try make(sftp,mac,remoteRow,"blocked")
            try interrupt(plan,Int64(TransferWorker.block))
            let f = try FileHandle(forWritingTo:remoteURL)
            try f.seek(toOffset:UInt64(offset))
            try f.write(contentsOf:Data([0]))
            try f.close()
            try fm.setAttributes([.modificationDate:remoteRow.metadata.modified!],ofItemAtPath:remoteURL.path)
            do {
                let run = try worker(plan)
                try run.run()
                precondition(run.failed.count==1 && !fm.fileExists(atPath:mac.child("blocked")))
                precondition(run.point.payload == (offset==0 ? TransferWorker.block : tiny.count))
            }
            try worker(plan).run(cleanup:true)
            try tiny.write(to:remoteURL)
        }
        print("PASS SFTP final upload readback and same-mtime changes in downloaded prefix and remaining suffix")
        let sibling = Entry("sibling",false,0)
        try Data().write(to:URL(fileURLWithPath:sftp.child("sibling")))
        let row = try sftp.list().first { $0.name == "sftp-up" }!
        let mixed = TransferPlan(project:UUID(),items:[sibling,row],from:sftp,to:mac,existing:[],rightward:true)
        let first = CopyItem(entry:sibling,target:sibling.name),second = CopyItem(entry:row,target:"mixed")
        try TransferJournal(mixed.id,root:root,create:true).save(TransferTicket(mixed,[first,second]))
        try interrupt(mixed,cut)
        let originalSibling = LocalVersion(mac.child("sibling"))
        let mixedReview = try TransferJournal.discover(root)
        precondition(mixedReview.0.first?.completed == 1 && mixedReview.0.first?.verified == cut)
        try worker(mixed).run()
        precondition(originalSibling != nil && originalSibling == LocalVersion(mac.child("sibling")))
        let finished = try Data(contentsOf:URL(fileURLWithPath:mac.child("mixed")),options:.mappedIfSafe)
        precondition(Data(SHA256.hash(data:finished)) == digest)
        try fm.removeItem(atPath:mac.child("mixed"))
        print("PASS mixed SFTP batch keeps completed sibling identity, size and timestamps through offline recovery")
        for boundary in ["before","after"] {
            let (plan,_) = try make(cloud,mac,object,boundary)
            let child = Process()
            child.executableURL = URL(fileURLWithPath:CommandLine.arguments[0])
            child.arguments = ["--placement-test",plan.id.uuidString,boundary,scratch.lastPathComponent]
            try child.run()
            child.waitUntilExit()
            precondition(child.terminationReason == .uncaughtSignal && child.terminationStatus == SIGKILL)
            let before = LocalVersion(mac.child(boundary))
            let calls = fixture.calls
            let recovery = try worker(plan)
            try recovery.run()
            precondition(recovery.failed.isEmpty && calls + (boundary == "before" ? 1 : 0) == fixture.calls)
            if boundary == "after" { precondition(before == LocalVersion(mac.child(boundary))) }
            try fm.removeItem(atPath:mac.child(boundary))
            print("PASS placement",boundary,"no repeated GET or replacement")
        }
        let nested = TransferPlan(items:[object],from:cloud,to:mac,existing:[],rightward:true,parallelism:1)
        let child = CopyItem(entry:object,target:"nested",targetParents:["original"])
        try mac.makeFolder("original")
        try TransferJournal(nested.id,root:root,create:true).save(TransferTicket(nested,[child]))
        try interrupt(nested,Int64(TransferWorker.block))
        try fm.moveItem(atPath:mac.child("original"),toPath:mac.child("moved"))
        do {
            let run = try worker(nested)
            let calls = fixture.calls
            try run.run()
            let retained = try run.journal.point(child)
            precondition(run.failed.count == 1 && calls == fixture.calls && retained.confirmed == TransferWorker.block)
            precondition(!fm.fileExists(atPath:mac.child("original")))
        }
        try fm.moveItem(atPath:mac.child("moved"),toPath:mac.child("original"))
        try worker(nested).run(cleanup:true)
        let left = try fm.contentsOfDirectory(atPath:mac.child("original"))
        precondition(left.isEmpty)
        print("PASS missing partial destination stops before any request and preserves the checkpoint for cleanup")
        let (fault,_) = try make(cloud,mac,object,"fault")
        fixture.errorStatus = 503
        do {
            let run = try worker(fault)
            var delays = [Double]()
            run.policy.jitter = { 1 }
            run.wait = { delays.append($0) }
            try run.run()
            precondition(delays == [1,2,4] && run.failed.count == 1)
        }
        do {
            let run = try worker(fault)
            run.wait = { [unowned run] _ in run.gate.set(paused:false,cancel:true) }
            let calls = fixture.calls
            do { try run.run(); fatalError("Cancellation missing") } catch is CancellationError {}
            precondition(fixture.calls == calls+1)
        }
        fixture.errorStatus = 403
        do {
            let run = try worker(fault)
            run.wait = { _ in fatalError("Retried denied access") }
            try run.run()
            precondition(run.failed.count == 1)
        }
        fixture.errorStatus = nil
        try interrupt(fault,Int64(TransferWorker.block))
        do {
            let run = try worker(fault)
            let point = try run.journal.point(run.journal.load().items[0])
            let file = try FileHandle(forWritingTo:URL(fileURLWithPath:mac.child(point.stageName)))
            try file.write(contentsOf:Data([0]))
            try file.close()
            let calls = fixture.calls
            try run.run()
            precondition(run.failed.count == 1 && fixture.calls == calls)
        }
        var other = fault
        other.to.path = sftp.path
        rejects { try worker(other).run() }
        try TransferJournal(fault.id,root:root).markCleanup()
        let cleanup = try TransferJournal.discover(root)
        precondition(cleanup.0.first?.cleanup == true)
        rejects { try worker(fault).run() }
        try worker(fault).run(cleanup:true)
        precondition(fm.fileExists(atPath:file.path) && !fm.fileExists(atPath:mac.child("fault")))
        print("PASS bounded 1/2/4 retry, cancellation, denied access, damaged partial, changed destination and owned cleanup")
        let (bad,_) = try make(mac,cloud,entry,"mismatch")
        fixture.parts = [:]
        fixture.badPart = true
        do {
            let run = try worker(bad)
            try run.run()
            precondition(run.failed.count == 1 && fixture.completions == 1)
        }
        try worker(bad).run(cleanup:true)
        precondition(fixture.aborts == 1)
        fixture.badPart = false
        fixture.parts = [:]
        fixture.lostAcknowledgement = true
        let (lost,_) = try make(mac,cloud,entry,"lost")
        try interrupt(lost,Int64(TransferWorker.block))
        do {
            let run = try worker(lost)
            try run.run()
            precondition(run.failed.count == 1 && fixture.completions == 2)
        }
        do {
            let run = try worker(lost)
            try run.run()
            precondition(run.failed.isEmpty && fixture.completions == 2 && run.point.validation == size)
        }
        print("PASS lost multipart acknowledgement reconciled by independent conditional GET without another completion")
        let (disk,_) = try make(cloud,mac,object,"storage")
        do {
            let run = try worker(disk)
            run.hook = { step in if step == "checkpoint" { throw POSIXError(.ENOSPC) } }
            run.wait = { _ in fatalError("Retried disk failure") }
            try run.run()
            precondition(run.failed.count == 1 && !fm.fileExists(atPath:mac.child("storage")))
        }
        try worker(disk).run(cleanup:true)
        let (changed,_) = try make(mac,sftp,entry,"changed")
        let file2 = try FileHandle(forWritingTo:file)
        try file2.write(contentsOf:Data([2]))
        try file2.close()
        do {
            let run = try worker(changed)
            try run.run()
            precondition(run.failed.count == 1 && !fm.fileExists(atPath:sftp.child("changed")))
        }
        try worker(changed).run(cleanup:true)
        let original = Host(address:"lab.invalid")
        var replacement = original
        replacement.address = "other.invalid"
        rejects { _ = try original.reconnectHost(saved:[replacement],wasSaved:true) }
        rejects { _ = try original.reconnectHost(saved:[],wasSaved:true) }
        let valid = try original.reconnectHost(saved:[original],wasSaved:true)
        precondition(valid == original)
        let (connection,_) = try make(cloud,mac,object,"service")
        let binding = try TransferEndpoint(cloud,link:nil)
        var moved = cloud
        moved.endpoint = "https://different.invalid"
        rejects { try binding.require(moved,link:nil) }
        moved = cloud
        moved.credentials?.access = "rotated"
        rejects { try binding.require(moved,link:nil) }
        try worker(connection).run(cleanup:true)
        print("PASS bounded ENOSPC, same-size source change, removed host, changed endpoint and different login blocked")
        let (broken,_) = try make(cloud,mac,object,"broken")
        try Data([1]).write(to:root.appendingPathComponent(broken.id.uuidString).appendingPathComponent("manifest"))
        let isolated = try TransferJournal.discover(root)
        precondition(isolated.0.isEmpty && isolated.1 == 1)
        print("PASS multipart mismatch blocked, abort, private manifests, exclusive lease and unreadable isolation")
    }
}
