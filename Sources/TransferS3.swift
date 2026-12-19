import Foundation
import CryptoKit

// Probe with useful ranges from this object. Keep extra connections only
// when aggregate throughput improves. Never cancel good work to scale down.
struct S3RangeTuner {
    let ceiling:Int
    private(set) var target:Int
    private var since:TimeInterval
    private var baseline:Int64
    private var trial:(limit:Int,rate:Double)?
    private var tryFewer = false
    private var nextProbe:TimeInterval = 0

    init(limit:Int,bytes:Int64,now:TimeInterval) {
        ceiling = min(12,max(1,limit))
        target = min(4,ceiling)
        baseline = bytes
        since = now
    }

    mutating func backOff(bytes:Int64,now:TimeInterval) {
        target = max(1,target/2)
        tryFewer = false
        trial = nil
        nextProbe = now+30
        since = now
        baseline = bytes
    }

    mutating func observe(bytes:Int64,now:TimeInterval,running:Int) {
        // A smaller target takes effect as requests finish. Don't credit
        // the new limit for traffic carried by the previous connections.
        if running > target {
            baseline = bytes
            since = now
            return
        }
        let elapsed = now-since
        let delta = bytes-baseline
        // Give slower links time to settle. A fast link can finish a
        // meaningful sample sooner without extra network requests.
        guard elapsed >= 4 || (elapsed >= 1 && delta >= 16*1024*1024) else { return }
        since = now
        baseline = bytes
        guard delta > 0 else {
            if let trial { target = trial.limit }
            trial = nil
            return
        }
        let rate = Double(delta)/elapsed
        if let previous = trial {
            trial = nil
            if target < previous.limit {
                // Prefer fewer requests if throughput is essentially unchanged.
                if rate < previous.rate*0.95 { target = previous.limit }
                nextProbe = now+30
                return
            }
            if rate < previous.rate*1.12 {
                target = previous.limit
                tryFewer = true
                nextProbe = now+30
                return
            }
            if target == ceiling { nextProbe = now+30 }
        }
        guard now >= nextProbe else { return }
        let decrease = (tryFewer || target == ceiling) && target > 2
        let proposed = decrease ? max(2,target-2) : min(ceiling,target+2)
        guard proposed != target else { return }
        tryFewer = false
        trial = (target,rate)
        target = proposed
    }
}

// Only the consumer writes, hashes and journals. Limit both running requests
// and completed out-of-order blocks, even when the first range stalls.
private final class S3ReadAhead {
    private let ready = NSCondition()
    private let group = DispatchGroup()
    private var blocks = [Int64:Result<Data,Error>]()
    private var buffered:Int64 = 0
    private var running = 0
    private var failures = 0

    func hasRoom(_ tuner:S3RangeTuner) -> Bool {
        ready.lock(); defer { ready.unlock() }
        return failures == 0 && running < tuner.target &&
               running + blocks.count < min(tuner.ceiling,tuner.target+2)
    }

    var snapshot:(bytes:Int64,running:Int) {
        ready.lock(); defer { ready.unlock() }
        return (buffered,running)
    }

    func submit(_ offset:Int64,fetch:@escaping () throws -> Data) {
        ready.lock(); running += 1; ready.unlock()
        DispatchQueue.global(qos:.userInitiated).async(group:group) { [self] in
            let result = Result { try autoreleasepool(invoking:fetch) }
            ready.lock()
            running -= 1
            blocks[offset] = result
            switch result {
            case .success(let block): buffered += Int64(block.count)
            case .failure: failures += 1
            }
            ready.signal()
            ready.unlock()
        }
    }

    func next(_ offset:Int64) throws -> Data? {
        ready.lock(); defer { ready.unlock() }
        if blocks[offset] == nil {
            _ = ready.wait(until:Date().addingTimeInterval(0.25))
        }
        guard let result = blocks.removeValue(forKey:offset) else { return nil }
        if case .failure = result { failures -= 1 }
        let data = try result.get()
        buffered -= Int64(data.count)
        return data
    }

    func drain() { group.wait() }
}

extension TransferWorker {
    private static func range(_ location:Location,_ key:String,tag:String,size:Int64,offset:Int64,gate:DownloadControl) throws -> Data {
        try gate.checkpoint()
        let length = min(Int64(block),size-offset)
        let bounds = "\(offset)-\(offset+length-1)"
        let reply = try S3Client(location,control:gate).request(key:key,headers:["if-match":tag,"range":"bytes="+bounds])
        guard reply.status == 206,reply.tag == tag,reply.contentRange == "bytes \(bounds)/\(size)",
              reply.data.count == length else {
            throw Failure("A download part changed or was incomplete. Refresh and retry.")
        }
        return reply.data
    }

    func downloadRanges(_ location:Location,_ key:String,tag:String,size:Int64,attempt:inout Int,write:(Data)throws -> Void) throws {
        let buffer = S3ReadAhead(), gate = self.gate
        var tuner = S3RangeTuner(limit:plan.parallelism,bytes:point.confirmed,now:ProcessInfo.processInfo.systemUptime)
        var next = point.confirmed
        func request(_ offset:Int64) {
            buffer.submit(offset) {
                try TransferWorker.range(location,key,tag:tag,size:size,offset:offset,gate:gate)
            }
        }
        // Join outstanding callbacks before another item reuses the gate.
        defer { buffer.drain() }
        while point.confirmed < size {
            try gate.checkpoint()
            while next < size && buffer.hasRoom(tuner) {
                request(next)
                next += min(Int64(Self.block),size-next)
            }
            try autoreleasepool {
                let block:Data?
                do {
                    block = try buffer.next(point.confirmed)
                } catch {
                    // Retain successful neighbours and share the item's retry
                    // budget. Never retry a bad version or a malformed range.
                    guard try retry(error,attempt:&attempt) else { throw error }
                    tuner.backOff(bytes:point.confirmed + buffer.snapshot.bytes,now:ProcessInfo.processInfo.systemUptime)
                    request(point.confirmed)
                    return
                }
                if let block {
                    try gate.checkpoint()
                    try write(block)
                }
                // Take the completed snapshot first so a task finishing
                // between samples cannot be counted twice.
                let sample = buffer.snapshot
                let received = sample.bytes + gate.receivingBytes
                tuner.observe(bytes:point.confirmed + received,now:ProcessInfo.processInfo.systemUptime,running:sample.running)
                emitDownloadProgress(size,received:received)
            }
        }
    }

    private func reconcileParts(_ client:S3Client,_ id:String) throws {
        var marker = "", seen = Set<String>(), listed = [Int:TransferPoint.Part]()
        repeat {
            var query = ["uploadId":id]
            if !marker.isEmpty { query["part-number-marker"] = marker }
            let reply = try client.request(key:target,query:query)
            guard let root = try reply.xml().rootElement(),root.localName == "ListPartsResult" else { throw mismatch }
            func field(_ node:XMLElement,_ name:String) -> String? { node.elements(forName:name).first?.stringValue }
            for part in root.elements(forName:"Part") {
                guard let index = field(part,"PartNumber").flatMap(Int.init),index > 0,index <= 10000,
                      listed[index] == nil,let tag = field(part,"ETag"),let checksum = field(part,"ChecksumSHA256"),
                      let length = field(part,"Size").flatMap(Int.init) else { throw mismatch }
                listed[index] = .init(etag:tag,checksum:checksum,length:length)
            }
            if field(root,"IsTruncated") != "true" { break }
            guard let next = field(root,"NextPartNumberMarker"),!next.isEmpty,seen.insert(next).inserted else { throw mismatch }
            marker = next
        } while true
        for (index,expected) in point.parts.enumerated() {
            guard listed[index+1] == expected else { throw mismatch }
        }
        // One PUT can have reached the server before its local receipt. Verify
        // the exact source block before accepting that extra part.
        if listed.count > point.parts.count {
            guard listed.count == point.parts.count+1,let next = listed[listed.count] else { throw mismatch }
            let file = try FileHandle(forReadingFrom:URL(fileURLWithPath:source))
            defer { try? file.close() }
            try file.seek(toOffset:UInt64(point.confirmed))
            guard let data = try file.read(upToCount:Self.block),data.count == next.length,
                  Self.checksum(data) == next.checksum else { throw mismatch }
            point.parts.append(next)
            point.confirmed += Int64(next.length)
            try checkpoint()
        }
    }
    static func checksum(_ data:Data) -> String { Data(SHA256.hash(data:data)).base64EncodedString() }

    func uploadS3(_ size:Int64) throws {
        let client = try S3Client(to,control:gate)
        if point.phase == .placing {
            // Never repeat a possibly successful PUT or CompleteMultipartUpload.
            let head = try client.request("HEAD",key:target)
            guard head.length == size,let tag = head.tag else { throw mismatch }
            var hash = SHA256(),offset:Int64 = 0
            while offset < size {
                try autoreleasepool {
                    let block = try Self.range(to,target,tag:tag,size:size,offset:offset,gate:gate)
                    hash.update(data:block)
                    offset += Int64(block.count)
                    point.validation += gate.takePayload()
                }
            }
            guard Data(hash.finalize()) == point.sourceDigest else { throw mismatch }
            point.confirmed = size
            point.digest = point.sourceDigest
            return
        }
        let input = try FileHandle(forReadingFrom:URL(fileURLWithPath:source))
        defer { try? input.close() }
        if size <= Self.block {
            let data = try input.read(upToCount:Self.block+1) ?? Data()
            let checksum = Self.checksum(data)
            guard data.count == size,checksum == point.sourceDigest?.base64EncodedString() else { throw mismatch }
            try placing()
            let response = try client.request("PUT",key:target,body:data,headers:["if-none-match":"*","x-amz-checksum-sha256":checksum])
            guard response.checksum == checksum else { throw mismatch }
        } else {
            guard size <= Int64(Self.block)*10000 else { throw Failure("This file exceeds the resumable multipart limit.") }
            if let id = point.uploadID { try reconcileParts(client,id) }
            else {
                // A lost create response cannot safely be retried with a new ID.
                if point.phase == .partial { throw Failure("Multipart initiation is uncertain. Check the bucket before restarting.") }
                point.phase = .partial
                try checkpoint()
                let reply = try client.request("POST",key:target,query:["uploads":""],headers:["x-amz-checksum-algorithm":"SHA256"])
                guard let id = reply.value("UploadId"),!id.isEmpty else { throw mismatch }
                point.uploadID = id
                try checkpoint()
            }
            guard let id = point.uploadID else { throw mismatch }
            try input.seek(toOffset:UInt64(point.confirmed))
            while point.confirmed < size {
                try autoreleasepool {
                    try gate.checkpoint()
                    guard let data = try input.read(upToCount:Self.block),
                          data.count == min(Int64(Self.block),size-point.confirmed) else { throw mismatch }
                    let checksum = Self.checksum(data)
                    let reply = try client.request("PUT",key:target,query:["uploadId":id,"partNumber":String(point.parts.count+1)],
                                                   body:data,headers:["x-amz-checksum-sha256":checksum])
                    guard let tag = reply.tag,reply.checksum == checksum else { throw mismatch }
                    point.parts.append(.init(etag:tag,checksum:checksum,length:data.count))
                    point.confirmed += Int64(data.count)
                    try checkpoint()
                }
            }
            guard LocalVersion(source) == item.entry.version,
                  try Data(localHash(source,count:size).finalize()) == point.sourceDigest else { throw mismatch }
            let root = XMLElement(name:"CompleteMultipartUpload")
            for (index,record) in point.parts.enumerated() {
                let part = XMLElement(name:"Part")
                part.addChild(XMLElement(name:"PartNumber",stringValue:String(index+1)))
                part.addChild(XMLElement(name:"ETag",stringValue:record.etag))
                part.addChild(XMLElement(name:"ChecksumSHA256",stringValue:record.checksum))
                root.addChild(part)
            }
            try placing()
            let result = try client.request("POST",key:target,query:["uploadId":id],body:Data(root.xmlString.utf8),
                                            headers:["if-none-match":"*","content-type":"application/xml"])
            guard try result.xml().rootElement()?.localName == "CompleteMultipartUploadResult" else { throw mismatch }
        }
        point.confirmed = size
        point.digest = point.sourceDigest
    }
}
