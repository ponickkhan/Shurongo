import Foundation

// Offline benchmark. Simulate request latency and exercise real signing, range
// scheduling and file writes without accessing any AWS account.
final class BenchmarkProtocol:URLProtocol {
    static let lock = NSLock()
    static var requests = 0
    static let body = Data(repeating:0x5a,count:256*1024)
    override class func canInit(with request:URLRequest) -> Bool { true }
    override class func canonicalRequest(for request:URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.lock.lock(); Self.requests += 1; Self.lock.unlock()
        let range = request.value(forHTTPHeaderField:"Range")!.dropFirst(6)
        let bounds = range.split(separator:"-").map { Int($0)! }
        let count = bounds[1]-bounds[0]+1
        let response = HTTPURLResponse(url:request.url!,statusCode:206,httpVersion:nil,headerFields:[
            "Content-Range":"bytes \(range)/\(900*1024*1024)","ETag":"\"sample\"","Content-Length":String(count)])!
        DispatchQueue.global().asyncAfter(deadline:.now()+0.08) {
            self.client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            for start in stride(from:0,to:count,by:Self.body.count) {
                self.client?.urlProtocol(self,didLoad:Self.body.prefix(count-start))
            }
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
}
@main struct DownloadBenchmark {
    static func main() throws {
        let mib = 1024 * 1024, size = 900 * mib, lanes = 8
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:scratch) }
        let file = scratch.appendingPathComponent("result")
        let entry = Entry("sample.bin",false,Int64(size),tag:"\"sample\"")
        let location = try Location.s3("s3://sample-bucket/",credentials:SessionKeys(access:"fixture-id",secret:"fixture-only"))
        let transport = AWSTransport(protocolClass:BenchmarkProtocol.self)
        let client = try S3Client(location,rangeTransport:transport)
        for _ in 1...3 {
            BenchmarkProtocol.requests = 0
            let start = ProcessInfo.processInfo.systemUptime
            try client.download(entry.name,entry:entry,to:file,lanes:lanes) { _ in }
            let elapsed = ProcessInfo.processInfo.systemUptime - start
            precondition(LocalVersion(file.path)?.size == Int64(size))
            print(String(format:"900 MiB, 8 lanes, simulated 80 ms/request: %d requests, %.3f s",BenchmarkProtocol.requests,elapsed))
            try fm.removeItem(at:file)
        }
    }
}
