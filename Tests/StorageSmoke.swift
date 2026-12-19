import Foundation

// No response and no network connection. Only explicit cancellation can finish this request.
final class StalledRequest:URLProtocol {
    static let started = DispatchSemaphore(value:0), stopped = DispatchSemaphore(value:0)
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func startLoading() { Self.started.signal() }
    override func stopLoading() { Self.stopped.signal() }
}

final class RangeFixture:URLProtocol {
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!, mode = url.lastPathComponent
        if mode == "denied" {
            let response = HTTPURLResponse(url:url,statusCode:403,httpVersion:nil,
                headerFields:["x-amz-request-id":"0123456789ABCDEF"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data("<Error><Code>AccessDenied</Code><Message>private-output</Message></Error>".utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url:url,statusCode:mode == "ignored" ? 200 : mode == "busy" ? 503 : 206,
            httpVersion:nil,headerFields:["ETag":mode == "stale" ? "old" : "fresh",
                "Content-Range":mode == "wrong" ? "bytes 0-3/8" : "bytes 2-5/8"])!
        client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:Data([1,2]))
        if mode != "short" { client?.urlProtocol(self,didLoad:Data(mode == "long" ? [3,4,5] : [3,4])) }
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main struct StorageSmoke {
    static func checkDiagnostics(_ location:Location) throws {
        let transport = AWSTransport(protocolClass:RangeFixture.self)
        let service = try S3Client(location,rangeTransport:transport)
        do {
            try service.request("DELETE",key:"denied",headers:["if-match":"\"original\""])
            fatalError("Accepted rejected delete")
        } catch let issue as S3RequestFailure {
            precondition(issue.diagnostic == "DeleteObject · HTTP 403 · AccessDenied\nRequest ID 0123456789ABCDEF")
            precondition(issue.guidance.contains("s3:DeleteObject") && issue.guidance.contains("s3:GetObject"))
            precondition(!issue.localizedDescription.contains("private-output"))
        }
        let path = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:path) }
        let request = URLRequest(url:URL(string:"https://example.invalid/denied")!)
        let disk = try transport.send(request,path)
        let range = try transport.sendRange(request,to:path,range:0..<1,size:1,tag:"v1",progress:{_ in},control:nil)
        for response in [disk,range] {
            let issue = S3RequestFailure(response,method:"GET",query:[:],headers:[:])
            precondition(issue.diagnostic == "GetObject · HTTP 403 · AccessDenied\nRequest ID 0123456789ABCDEF")
            precondition(!fm.fileExists(atPath:path.path))
        }
        for (status,code,hint) in [(403,"SignatureDoesNotMatch","signature"),(403,"InvalidAccessKeyId","access key ID"),
                                  (400,"ExpiredToken","expired"),(403,"RequestTimeTooSkewed","date and time"),
                                  (412,"PreconditionFailed","changed")] {
            let xml = "<Error><Code>\(code)</Code><RequestId>ABCDEF0123456789</RequestId><Message>private-output</Message></Error>"
            let response = AWSReply(status:status,data:Data(xml.utf8),region:nil,tag:nil)
            let issue = S3RequestFailure(response,method:"DELETE",query:[:],headers:[:])
            precondition(issue.guidance.contains(hint) && !issue.guidance.contains("s3:DeleteObject"))
            precondition(issue.diagnostic == "DeleteObject · HTTP \(status) · \(code)\nRequest ID ABCDEF0123456789")
        }
        for body in ["","<Error><Code>private-output</Code></Error>",
                     "<Error><Message><Code>AccessDenied</Code></Message></Error>",
                     "<Error><Code>AccessDenied</Code><Code>other</Code></Error>",
                     "<!DOCTYPE Error><Error><Code>AccessDenied</Code></Error>",
                     "<Error><Code>AccessDenied</Code></Error>"+String(repeating:" ",count:65536)] {
            let response = AWSReply(status:403,data:Data(body.utf8),region:nil,tag:nil,requestID:"private-output\n")
            let issue = S3RequestFailure(response,method:"DELETE",query:[:],headers:[:])
            precondition(issue.diagnostic == "DeleteObject · HTTP 403" && issue.guidance.contains("unknown"))
        }
        print("PASS S3 error codes, request IDs, redaction, unknown denial and streamed error bodies")
    }
    static func main() throws {
        let keys = SessionKeys(access:"fixture-id",secret:"fixture-only")
        let signed = try Signing.sign("GET",base:URL(string:"https://examplebucket.s3.amazonaws.com")!,path:"/test.txt",query:[:],service:"s3",region:"us-east-1",keys:keys,body:Data(),headers:["range":"bytes=0-9"],timestamp:"20130524T000000Z")
        let auth = signed.value(forHTTPHeaderField:"Authorization")!
        precondition(auth.contains("Signature=750a74b7f5289b7c752fb59932a34e479dd2600349bebfe2c8c74e8387147357"),auth)
        let p = AWSProfiles(config:"[profile demo]\nregion = us-west-2",credentials:"[demo]\naws_access_key_id = test\naws_secret_access_key = demo")
        let result = try p.resolve("demo",env:[:])
        precondition(result.0.access == "test" && result.1 == "us-west-2")
        let location = try Location.s3("s3://example-bucket/Team/",credentials:keys)
        try checkDiagnostics(location)
        let probe = try S3Client(location) { req,out in
            precondition(out == nil && req.httpMethod == "GET")
            let query = URLComponents(url:req.url!,resolvingAgainstBaseURL:false)!.queryItems!
            precondition(query.contains(URLQueryItem(name:"max-keys",value:"1")))
            precondition(query.contains(URLQueryItem(name:"prefix",value:"Team/")))
            return AWSReply(status:200,data:Data("<ListBucketResult/>".utf8),region:nil,tag:nil)
        }
        try probe.checkFolder(location.path)
        let denied = try S3Client(location) { _,_ in AWSReply(status:403,data:Data(),region:nil,tag:nil) }
        do { try denied.checkFolder(location.path); fatalError("Access denial accepted") } catch {}
        print("PASS scoped S3 listing check with one result and access denial")
        var custom = location
        custom.endpoint = "https://storage.example.com:9443"
        let compatible = try S3Client(custom) { request,_ in
            precondition(request.url?.host == "storage.example.com")
            precondition(request.url?.path == "/example-bucket/object")
            precondition(request.value(forHTTPHeaderField:"host") == "storage.example.com:9443")
            return AWSReply(status:200,data:Data(),region:nil,tag:nil)
        }
        try compatible.request(key:"object")
        do { try S3Client.validateEndpoint("http://example.com"); fatalError() } catch {}
        let root = try Location.s3("",credentials:keys)
        let catalog = try S3Client(root) { request,_ in
            precondition(request.url?.query == "max-buckets=1000")
            let xml = "<ListAllMyBucketsResult><Buckets><Bucket><Name>demo</Name></Bucket></Buckets></ListAllMyBucketsResult>"
            return AWSReply(status:200,data:Data(xml.utf8),region:nil,tag:nil)
        }
        let buckets = try catalog.list("")
        precondition(buckets.count == 1 && buckets.first?.name == "demo")
        print("PASS bucket list and custom HTTPS server routing")
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:scratch) }
        do {
            let a = scratch.appendingPathComponent("one file.txt")
            let b = scratch.appendingPathComponent("two.txt")
            let link = scratch.appendingPathComponent("shortcut")
            let folder = scratch.appendingPathComponent("target")
            let other = folder.appendingPathComponent("other")
            try fm.createDirectory(at:folder,withIntermediateDirectories:false)
            try Data("abc".utf8).write(to:a)
            try Data("1234".utf8).write(to:b)
            try Data().write(to:other)
            try fm.createSymbolicLink(at:link,withDestinationURL:a)
            let batch = try FinderBatch([a,b,a])
            precondition(batch.files.map(\.name) == ["one file.txt","two.txt"])
            precondition(batch.files.map(\.size) == [3,4])
            for invalid in [[],[a,folder],[a,link],[other,b],[URL(string:"https://example.org/file")!]] {
                do { _ = try FinderBatch(invalid); fatalError("Unexpected Finder drop") } catch is Failure {}
            }
            let target = Location(path:folder.path)
            try batch.source.copy(batch.files[0],to:target)
            let bytes = try Data(contentsOf:folder.appendingPathComponent(a.lastPathComponent))
            precondition(bytes == Data("abc".utf8) && fm.fileExists(atPath:a.path))
            try Data("abcd".utf8).write(to:b,options:.atomic)
            do { try batch.source.copy(batch.files[1],to:target); fatalError("Source replaced") } catch is Failure {}
            precondition(!fm.fileExists(atPath:target.child(b.lastPathComponent)))
            print("PASS Finder batch, invalid drops, copy and changed source")
        }
        for lanes in [4,8,12] {
            for mib:Int64 in [32,64,192,384,385,900,1536,4096,40960] {
                let size = mib * 1024 * 1024 + 17
                let bytes = S3Client.rangeBytes(size:size,lanes:lanes)
                precondition((8*1024*1024...32*1024*1024).contains(Int(bytes)))
                let count = (size-1)/bytes+1
                precondition(count >= min(Int64(lanes), (size-1)/(8*1024*1024)+1))
                precondition(count <= (size-1)/(8*1024*1024)+1)
            }
        }
        let sampleSize:Int64 = 900 * 1024 * 1024
        precondition(S3Client.rangeBytes(size:sampleSize,lanes:8) * 48 == sampleSize)
        print("PASS S3 range sizing, bounded retries and lane coverage")
        let chunk = 8*1024*1024, length = chunk*4+27
        let large = Entry("large.bin",false,Int64(length),tag:"\"v1\"")
        let lock = NSLock()
        var starts = Set<Int>(), peak = 0, running = 0, attempts = 0
        let ranged = try S3Client(location) { req,out in
            precondition(req.value(forHTTPHeaderField:"If-Match") == "\"v1\"")
            let bounds = req.value(forHTTPHeaderField:"Range")!.dropFirst(6).split(separator:"-").map { Int($0)! }
            let lo = bounds[0],hi = bounds[1]
            lock.lock()
            attempts += 1
            if attempts == 1 { lock.unlock(); return reply("",503) }
            precondition(starts.insert(lo).inserted)
            running += 1; peak = max(running,peak)
            lock.unlock()
            defer { lock.lock(); running -= 1; lock.unlock() }
            Thread.sleep(forTimeInterval:0.04)
            try Data(repeating:UInt8(lo/chunk+1),count:hi-lo+1).write(to:out!)
            return AWSReply(status:206,data:Data(),region:nil,tag:large.tag,contentRange:"bytes \(lo)-\(hi)/\(length)")
        }
        let output = scratch.appendingPathComponent("complete")
        var received:Int64 = 0
        try ranged.download(large.name,entry:large,to:output,lanes:4) { received = $0 }
        let joined = try Data(contentsOf:output)
        precondition(received == length && joined.count == length && attempts == 6 && peak <= 4)
        for i in 0...4 {
            precondition(joined[i*chunk..<min((i+1)*chunk,length)] == Data(repeating:UInt8(i+1),count:min(chunk,length-i*chunk)))
        }
        print("PASS segmented S3 assembly, short tail, 503 retry, peak concurrent requests \(peak)")
        for mode in 0...4 {
            let broken = try S3Client(location) { req,out in
                let value = req.value(forHTTPHeaderField:"Range")!.dropFirst(6)
                try Data([0]).write(to:out!)
                return AWSReply(status:[200,206,206,206,412][mode],data:Data(),region:nil,tag:mode == 1 ? "\"v2\"" : large.tag,contentRange:mode == 2 ? "bytes 1-2/3" : "bytes \(value)/\(length)")
            }
            do {
                try broken.download(large.name,entry:large,to:scratch.appendingPathComponent("reject-\(mode)"),lanes:4) { _ in }
                fatalError("Invalid response accepted")
            } catch {}
        }
        // Four differently sized simulated downloads compete for a shared pool.
        for limit in [1,4,8,12] {
            let pool = DownloadControl(limit:limit)
            var busy = Set<Int>(),maximum = 0,completed = 0
            DispatchQueue.concurrentPerform(iterations:4) { file in
                DownloadControl.runWorkers([15,6,2,1][file]) { _ in
                    try! pool.withSlot { slot in
                        lock.lock()
                        precondition(slot < limit && busy.insert(slot).inserted)
                        maximum = max(maximum,busy.count)
                        lock.unlock()
                        Thread.sleep(forTimeInterval:0.01)
                        lock.lock()
                        busy.remove(slot)
                        completed += 1
                        lock.unlock()
                    }
                }
            }
            precondition(maximum <= limit && completed == 24)
            print("PASS mixed batch, \(completed) parts, peak \(maximum) of \(limit) slots")
        }
        let gate = DownloadControl(), resumed = DispatchSemaphore(value:0)
        gate.set(paused:true)
        DispatchQueue.global().async { try! gate.checkpoint(); resumed.signal() }
        precondition(resumed.wait(timeout:.now()+0.1) == .timedOut)
        gate.set(paused:false)
        precondition(resumed.wait(timeout:.now()+2) == .success)
        gate.set(paused:false,cancel:true)
        do { try gate.checkpoint(); fatalError() } catch is CancellationError {}
        print("PASS ignored range, stale tag, wrong range, truncated response, precondition failure, pause/resume and cancellation")
        let stream = AWSTransport(protocolClass:RangeFixture.self)
        let segment = scratch.appendingPathComponent("segment")
        for mode in ["good","ignored","stale","wrong","short","long","busy"] {
            try Data(repeating:0,count:8).write(to:segment)
            let req = URLRequest(url:URL(string:"https://fixture.invalid/"+mode)!)
            do {
                let response = try stream.sendRange(req,to:segment,range:2..<6,size:8,tag:"fresh",progress:{ _ in },control:DownloadControl())
                precondition((mode == "good" && response.status == 206) || (mode == "busy" && response.status == 503))
            } catch { precondition(mode != "good" && mode != "busy") }
            let bytes = try Data(contentsOf:segment)
            precondition(bytes.count == 8 && bytes.prefix(2) == Data([0,0]) && bytes.suffix(2) == Data([0,0]))
            if mode == "good" { precondition(bytes == Data([0,0,1,2,3,4,0,0])) }
            if ["ignored","stale","wrong","busy"].contains(mode) { precondition(bytes == Data(repeating:0,count:8)) }
        }
        print("PASS streaming offsets, header checks, failed status, short and oversized bodies")
        let single = AWSTransport(protocolClass:RangeFixture.self)
        let fetch = URLRequest(url:URL(string:"https://fixture.invalid/ignored")!)
        let whole = segment.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:whole) }
        do { _ = try single.send(fetch,whole,limit:3); fatalError("oversized stream accepted") } catch {}
        let partialSize = (try fm.attributesOfItem(atPath:whole.path)[.size] as! NSNumber).intValue
        precondition(partialSize <= 3)
        _ = try single.send(fetch,whole,limit:4)
        let storedBytes = try Data(contentsOf:whole)
        precondition(storedBytes == Data([1,2,3,4]))
        try RemoteFile.quarantine(whole)
        precondition(getxattr(whole.path,"com.apple.quarantine",nil,0,0,XATTR_NOFOLLOW) > 0)
        print("PASS bounded single S3 download and macOS quarantine")
        let transport = AWSTransport(protocolClass:StalledRequest.self)
        for pauseFirst in [false,true] {
            let stop = DownloadControl(), finished = DispatchSemaphore(value:0)
            for index in 0..<4 {
                DispatchQueue.global().async {
                    do {
                        let req = URLRequest(url:URL(string:"https://fixture.invalid/stalled")!)
                        if index < 2 {
                            _ = try transport.sendRange(req,to:segment,range:2..<6,size:8,tag:"fresh",progress:{ _ in },control:stop)
                        } else {
                            _ = try transport.send(req,nil,control:stop)
                        }
                        fatalError()
                    } catch is CancellationError { finished.signal() }
                    catch { fatalError("Unexpected stop result: \(error)") }
                }
            }
            for _ in 0..<4 { precondition(StalledRequest.started.wait(timeout:.now()+3) == .success) }
            if pauseFirst { stop.set(paused:true); Thread.sleep(forTimeInterval:0.25) }
            let deadline = DispatchTime.now()+1
            stop.set(paused:false,cancel:true)
            for _ in 0..<4 {
                precondition(finished.wait(timeout:deadline) == .success)
                precondition(StalledRequest.stopped.wait(timeout:deadline) == .success)
            }
        }
        print("PASS Stop cancels all four stalled URLSession requests within one second, running and paused")
        let sample = Data("example".utf8)
        var created = false
        let textClient = try S3Client(location) { req,_ in
            precondition(req.httpMethod == "PUT" && req.url!.absoluteString.hasSuffix("/Team/script.sh"))
            precondition(req.value(forHTTPHeaderField:"If-None-Match") == "*" && req.httpBody == sample)
            defer { created = true }
            return AWSReply(status:created ? 412 : 200,data:Data(),region:nil,tag:nil)
        }
        try textClient.createText("Team/script.sh",bytes:sample)
        do { try textClient.createText("Team/script.sh",bytes:sample); fatalError() } catch {}
        print("PASS S3 new text file body and overwrite protection")
        var made = false
        let folderClient = try S3Client(location) { req,_ in
            precondition(req.httpMethod == "PUT" && req.url!.absoluteString.hasSuffix("/Team/Year%20%231/"))
            precondition(req.value(forHTTPHeaderField:"If-None-Match") == "*" && (req.httpBody ?? Data()).isEmpty)
            defer { made = true }
            return AWSReply(status:made ? 412 : 200,data:Data(),region:nil,tag:nil)
        }
        try folderClient.createFolder("Team/Year #1")
        do { try folderClient.createFolder("Team/Year #1"); fatalError() } catch {}
        do { try root.makeFolder("invalid"); fatalError() } catch {}
        print("PASS S3 folder marker, encoded name, conflict and bucket root guard")
        var calls = 0, abort = false, fail = false
        func reply(_ xml:String = "",_ status:Int = 200,region:String? = nil) -> AWSReply {
            AWSReply(status:status,data:Data(xml.utf8),region:region,tag:"\"etag\"")
        }
        let namesClient = try S3Client(location) { req,_ in
            if req.url!.query?.contains("list-type") == true {
                if req.url!.query?.contains("prefix=raw") == true {
                    return reply("<ListBucketResult><Contents><Key>raw/a+b%20</Key></Contents></ListBucketResult>")
                }
                return reply("""
                    <ListBucketResult><EncodingType>url</EncodingType>
                    <CommonPrefixes><Prefix>Team%2Fmy+files%2F</Prefix></CommonPrefixes>
                    <Contents><Key>Team%2F%E0%A6%AC%E0%A6%BE%E0%A6%82%E0%A6%B2%E0%A6%BE+test.txt</Key></Contents>
                    <Contents><Key>Team%2Fa%2Bb%2520</Key></Contents></ListBucketResult>
                    """)
            }
            precondition(req.url!.absoluteString.hasSuffix("/Team/%E0%A6%AC%E0%A6%BE%E0%A6%82%E0%A6%B2%E0%A6%BE%20test.txt"))
            return reply()
        }
        let decoded = try namesClient.list("Team/")
        let raw = try namesClient.list("raw/")
        precondition(decoded.map(\.name) == ["my files","বাংলা test.txt","a+b%20"])
        precondition(raw.map(\.name) == ["a+b%20"])
        _ = try namesClient.request(key:"Team/" + decoded[1].name)
        print("PASS S3 listing to GET with Bengali filename, spaces, literal plus and unencoded keys")
        let s3 = try S3Client(location) { req,output in
            let query = req.url!.query ?? ""
            if query.contains("GetCallerIdentity") { return reply("<Response><Account>123</Account></Response>") }
            if query.contains("list-type") {
                calls += 1
                if calls == 1 { return reply("",301,region:"us-west-2") }
                precondition(req.url!.host == "example-bucket.s3.us-west-2.amazonaws.com")
                if calls == 2 { return reply("<ListBucketResult xmlns='http://s3.amazonaws.com/doc/2006-03-01/'><EncodingType>url</EncodingType><CommonPrefixes><Prefix>Team%2FDocs%2F</Prefix></CommonPrefixes><NextContinuationToken>a+b=</NextContinuationToken></ListBucketResult>") }
                precondition(query.contains("continuation-token=a%2Bb%3D"))
                return reply("<ListBucketResult><EncodingType>url</EncodingType><Contents><Key>Team%2Fa%20b%23%2B</Key><Size>6</Size><LastModified>2024-01-01T00:00:00.123Z</LastModified><StorageClass>STANDARD</StorageClass><ETag>&quot;etag&quot;</ETag></Contents></ListBucketResult>")
            }
            if let output {
                precondition(req.url!.absoluteString.hasSuffix("Team/a%20b%23%2B"))
                try Data("abcdef".utf8).write(to:output)
                return reply()
            }
            switch req.httpMethod {
            case "DELETE": abort = true; return reply("",204)
            case "PUT":
                if query.isEmpty { precondition(req.value(forHTTPHeaderField:"If-None-Match") == "*") }
                return reply()
            case "POST":
                if query.contains("uploads=") { return reply("<InitiateMultipartUploadResult><UploadId>xyz</UploadId></InitiateMultipartUploadResult>") }
                precondition(req.value(forHTTPHeaderField:"If-None-Match") == "*")
                precondition(String(decoding:req.httpBody!,as:UTF8.self).contains("<PartNumber>3</PartNumber>"))
                return reply(fail ? "<Error/>" : "<CompleteMultipartUploadResult/>")
            default: fatalError()
            }
        }
        let rows = try s3.list("Team/")
        precondition(rows.map(\.name) == ["Docs","a b#+"] && rows.last?.size == 6)
        precondition(rows[0].metadata.modified == nil && rows[1].metadata.storageClass == "STANDARD")
        precondition(abs((rows[1].metadata.modified?.timeIntervalSince1970 ?? 0) - 1704067200.123) < 0.001)
        print("PASS S3 modification time, storage class and undated folder prefixes")
        let account = try s3.accountID()
        precondition(account == "123")
        let file = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at:file) }
        precondition(rows.last?.tag == "\"etag\"")
        try s3.download("Team/a b#+",entry:rows.last!,to:file,lanes:4) { _ in }
        try s3.upload(file,key:"test",size:6)
        try s3.upload(file,key:"test",size:6,partSize:2)
        fail = true
        do { try s3.upload(file,key:"test",size:6,partSize:2); fatalError() } catch { precondition(abort) }
        print("PASS SigV4 fixture, profiles, region retry, XML paging, identity, download, guarded upload, multipart completion and abort")
    }
}
