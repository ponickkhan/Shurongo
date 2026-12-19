import Foundation
import CryptoKit

struct AWSProfiles {
    var values = [String:[String:String]]()
    init(config:String,credentials:String) {
        for (text,configFile) in [(config,true),(credentials,false)] {
            var section = ""
            for line in text.split(whereSeparator: { $0.isNewline }) {
                let row = line.trimmingCharacters(in:.whitespaces)
                if row.hasPrefix("[") && row.hasSuffix("]") {
                    section = String(row.dropFirst().dropLast())
                    if configFile && section != "default" {
                        section = section.hasPrefix("profile ") ? String(section.dropFirst(8)) : ""
                    }
                } else if !section.isEmpty, let i = row.firstIndex(of:"=") {
                    let name = row[..<i].trimmingCharacters(in:.whitespaces).lowercased()
                    if ["aws_access_key_id","aws_secret_access_key","aws_session_token","region","role_arn","credential_process","sso_session","sso_start_url"].contains(name) {
                        values[section,default:[:]][name] = row[row.index(after:i)...].trimmingCharacters(in:.whitespaces)
                    }
                }
            }
        }
    }
    static func local(_ env:[String:String]) -> AWSProfiles {
        func read(_ variable:String,_ file:String) -> String {
            let path = env[variable] ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".aws/"+file).path
            return (try? String(contentsOfFile:path,encoding:.utf8)) ?? ""
        }
        return AWSProfiles(config:read("AWS_CONFIG_FILE","config"),credentials:read("AWS_SHARED_CREDENTIALS_FILE","credentials"))
    }
    func resolve(_ account:String,env:[String:String]) throws -> (SessionKeys,String) {
        let profile = values[account.isEmpty ? env["AWS_PROFILE"] ?? "default" : account] ?? [:]
        let region = env["AWS_REGION"] ?? env["AWS_DEFAULT_REGION"] ?? profile["region"] ?? "us-east-1"
        if account.isEmpty, let access = env["AWS_ACCESS_KEY_ID"] {
            return (SessionKeys(access:access,secret:env["AWS_SECRET_ACCESS_KEY"] ?? "",token:env["AWS_SESSION_TOKEN"] ?? ""),region)
        }
        guard profile["role_arn"] == nil, profile["credential_process"] == nil, profile["sso_session"] == nil, profile["sso_start_url"] == nil else {
            throw Failure("This profile requires a separate sign-in. Choose Access keys and include the temporary session token.")
        }
        guard let access = profile["aws_access_key_id"], let secret = profile["aws_secret_access_key"] else {
            throw Failure("No access keys found for this account. Choose Access keys or another profile.")
        }
        return (SessionKeys(access:access,secret:secret,token:profile["aws_session_token"] ?? ""),region)
    }
}

struct Signing {
    static func escape(_ text:String, path:Bool = false) -> String {
        let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~" + (path ? "/" : ""))
        return text.addingPercentEncoding(withAllowedCharacters:allowed)!
    }
    static func hex(_ bytes:some Sequence<UInt8>) -> String {
        bytes.map { String(format:"%02x",$0) }.joined()
    }
    static func sign(_ method:String, base:URL, path:String, query:[String:String], service:String,
                     region:String, keys:SessionKeys, body:Data, headers:[String:String], timestamp:String) throws -> URLRequest {
        let canonicalPath = escape(path,path:true)
        let params = query.map { escape($0.key)+"="+escape($0.value) }.sorted().joined(separator:"&")
        guard var parts = URLComponents(url:base,resolvingAgainstBaseURL:false), let host = parts.host else { throw Failure("Invalid server address.") }
        parts.percentEncodedPath = canonicalPath
        parts.percentEncodedQuery = params.isEmpty ? nil : params
        guard let url = parts.url else { throw Failure("Invalid object address.") }
        var fields = headers
        let digest = hex(SHA256.hash(data:body))
        fields["host"] = host + (parts.port.map { ":\($0)" } ?? "")
        fields["x-amz-date"] = timestamp
        fields["x-amz-content-sha256"] = digest
        if !keys.token.isEmpty { fields["x-amz-security-token"] = keys.token }
        let names = fields.keys.sorted()
        let signed = names.joined(separator:";")
        let lines = names.map { $0 + ":" + fields[$0]! + "\n" }.joined()
        let request = [method,canonicalPath,params,lines,signed,digest].joined(separator:"\n")
        let day = String(timestamp.prefix(8))
        let scope = [day,region,service,"aws4_request"].joined(separator:"/")
        let message = ["AWS4-HMAC-SHA256",timestamp,scope,hex(SHA256.hash(data:Data(request.utf8)))].joined(separator:"\n")
        func mac(_ key:Data,_ value:String) -> Data {
            Data(HMAC<SHA256>.authenticationCode(for:Data(value.utf8),using:SymmetricKey(data:key)))
        }
        let key = [day,region,service,"aws4_request"].reduce(Data(("AWS4"+keys.secret).utf8),mac)
        fields["Authorization"] = "AWS4-HMAC-SHA256 Credential=\(keys.access)/\(scope),SignedHeaders=\(signed),Signature=\(hex(mac(key,message)))"
        var result = URLRequest(url:url)
        result.httpMethod = method
        result.allHTTPHeaderFields = fields
        result.setValue("identity",forHTTPHeaderField:"Accept-Encoding")
        if !body.isEmpty || method == "PUT" { result.httpBody = body }
        return result
    }
}

struct AWSReply {
    let status:Int
    var data:Data
    let region:String?
    let tag:String?
    var contentRange:String? = nil
    var checksum:String?
    var retryAfter:Double?
    var length:Int64?
    var requestID:String?
    static let errorBodyLimit = 64 * 1024
    static func retryDelay(_ value:String?,now:Date = Date()) -> Double? {
        guard let value else { return nil }
        if let seconds = Int(value),seconds >= 0 { return Double(seconds) }
        let date = DateFormatter()
        date.locale = Locale(identifier:"en_US_POSIX")
        date.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return date.date(from:value).map { max(0,$0.timeIntervalSince(now)) }
    }
    func xml() throws -> XMLDocument {
        guard !data.isEmpty, !data.contains(Data("<!DOCTYPE".utf8)) else { throw Failure("Invalid storage response.") }
        return try XMLDocument(data:data,options:[.nodeLoadExternalEntitiesNever,.nodePreserveWhitespace])
    }
    func value(_ name:String) -> String? {
        try? xml().nodes(forXPath:"//*[local-name()='\(name)']").first?.stringValue
    }
}

// S3 error bodies can echo credentials, paths and signed request details.
// Keep only recognized codes and a short request ID. Never retain the XML
// or put the server's Message, resource or extended ID on the clipboard.
struct S3RequestFailure:LocalizedError {
    enum Operation:String {
        case delete = "DeleteObject", abort = "AbortMultipartUpload", list = "ListObjectsV2"
        case read = "GetObject", head = "HeadObject", copy = "CopyObject", other = "S3"
    }
    private enum Code:String {
        case AccessDenied, AllAccessDisabled, InvalidAccessKeyId, InvalidToken, ExpiredToken, TokenRefreshRequired
        case SignatureDoesNotMatch, InvalidSignatureException, RequestTimeTooSkewed, RequestExpired
        case AuthorizationHeaderMalformed, PermanentRedirect, PreconditionFailed, ConditionalRequestConflict
        case NoSuchKey, NoSuchBucket, NoSuchUpload, InvalidRequest, InvalidArgument, MethodNotAllowed
    }
    let operation:Operation
    let status:Int
    private let code:Code?
    let requestID:String?
    var context:String?

    init(_ reply:AWSReply,method:String,query:[String:String],headers:[String:String]) {
        switch method {
        case "DELETE": operation = query["uploadId"] == nil ? .delete : .abort
        case "GET" where query["list-type"] != nil: operation = .list
        case "GET" where query.isEmpty: operation = .read
        case "HEAD": operation = .head
        case "PUT" where headers["x-amz-copy-source"] != nil: operation = .copy
        default: operation = .other
        }
        status = reply.status
        var root:XMLElement?
        if reply.data.count <= AWSReply.errorBodyLimit,!reply.data.contains(0),
           let node = try? reply.xml().rootElement(),node.localName == "Error" { root = node }
        func field(_ name:String) -> String? {
            guard let fields = root?.elements(forName:name),fields.count == 1,
                  let element = fields.first,element.childCount == 1,element.children?.first?.kind == .text else { return nil }
            return element.stringValue
        }
        code = field("Code").flatMap(Code.init(rawValue:))
        requestID = [reply.requestID,field("RequestId")].compactMap { $0 }.first {
            $0.utf8.count == 16 && $0.utf8.allSatisfy { (48...57).contains($0) || (65...90).contains($0) }
        }
    }

    var summary:String {
        [operation.rawValue,"HTTP \(status)",code?.rawValue].compactMap { $0 }.joined(separator:" · ")
    }
    var diagnostic:String {
        summary + (requestID.map { "\nRequest ID \($0)" } ?? "")
    }
    var guidance:String {
        switch code {
        case .AccessDenied:
            switch operation {
            case .delete: return "S3 denied deletion. Check s3:DeleteObject and s3:GetObject for this object, including any bucket policy restrictions."
            case .list: return "S3 denied listing. Check s3:ListBucket for this folder."
            case .read,.head: return "S3 denied access to the file. Check s3:GetObject and the bucket policy."
            case .abort: return "S3 denied upload cleanup. Check s3:AbortMultipartUpload for this object."
            default: return "S3 denied this operation. Check the connection and the bucket policy."
            }
        case .AllAccessDisabled: return "S3 reports that access to this resource is disabled. Contact the bucket administrator."
        case .InvalidAccessKeyId: return "S3 didn’t recognize the access key ID. Check the saved connection."
        case .ExpiredToken,.TokenRefreshRequired: return "The temporary session expired. Refresh the credentials and reconnect."
        case .InvalidToken: return "The session token is invalid. Check that the token and keys belong to the same session."
        case .SignatureDoesNotMatch,.InvalidSignatureException:
            return "S3 couldn’t verify the request signature. Check the region and key pair. If they match, report the signing error."
        case .RequestTimeTooSkewed,.RequestExpired: return "The request time was rejected. Check your Mac’s date and time, then reconnect."
        case .AuthorizationHeaderMalformed,.PermanentRedirect: return "Check the bucket region and connection settings."
        case .NoSuchKey,.NoSuchBucket,.NoSuchUpload: return "The requested item wasn’t found. Refresh the folder."
        default: break
        }
        switch status {
        case 401,403: return "The service refused this request. Check the connection and access policies. The exact cause is unknown."
        case 404: return "Folder or file not found. Check its address."
        case 409,412:
            switch operation {
            case .delete: return "The object changed or another operation conflicted with deletion. Refresh and review it again."
            case .read,.head: return "The source changed. Refresh the folder and try again."
            default: return "The destination exists or changed. Refresh before retrying."
            }
        default: return "The storage request failed. Check the region and connection settings."
        }
    }
    var explanation:String { (context.map { $0 + "\n" } ?? "") + guidance }
    var errorDescription:String? { explanation + "\n" + diagnostic }
}

final class DownloadControl {
    private let lock = NSCondition()
    private var paused = false, cancelled = false
    private var available:[Int]
    private var tickets:UInt64 = 0, serving:UInt64 = 0
    init(limit:Int = 4) { available = Array(0..<max(1,min(12,limit))) }

    // These workers block on network I/O. CPU-bound concurrentPerform can cap them at the core count.
    static func runWorkers(_ count:Int,body:@escaping (Int)->Void) {
        let group = DispatchGroup()
        for index in 0..<count {
            DispatchQueue.global(qos:.userInitiated).async(group:group) { body(index) }
        }
        group.wait()
    }

    // Slots belong to the whole batch. A long file can reuse slots as shorter files finish.
    func withSlot<T>(_ body:(Int)throws -> T) throws -> T {
        lock.lock()
        let ticket = tickets
        tickets += 1
        while !cancelled && (paused || available.isEmpty || ticket != serving) { lock.wait() }
        guard !cancelled else { lock.unlock(); throw CancellationError() }
        let slot = available.removeLast()
        serving += 1
        lock.broadcast()
        lock.unlock()
        defer {
            lock.lock()
            available.append(slot)
            lock.broadcast()
            lock.unlock()
        }
        return try body(slot)
    }
    private var tasks:[ObjectIdentifier:URLSessionTask] = [:]
    // Count body bytes, including failed range attempts, separately from
    // the committed file offset. Retry and control XML is not file payload.
    private var bodyBytes:Int64 = 0
    func recordPayload(_ count:Int64) {
        lock.lock(); defer { lock.unlock() }
        bodyBytes += max(0,count)
    }
    func takePayload(upTo limit:Int64 = .max) -> Int64 {
        lock.lock(); defer { lock.unlock() }
        let bytes = min(bodyBytes,limit)
        bodyBytes -= bytes
        return bytes
    }
    // Completed bodies are tracked by the ordered range buffer. Exclude
    // discarded attempts from the displayed progress of the current file.
    var receivingBytes:Int64 {
        lock.lock(); defer { lock.unlock() }
        return tasks.values.reduce(0) { $0 + max(0,$1.countOfBytesReceived) }
    }
    private weak var subsystem:Process?
    func detachSubsystem(_ child:Process) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if subsystem === child { subsystem = nil }
        return !cancelled
    }
    func attachSubsystem(_ child:Process) throws {
        lock.lock(); defer { lock.unlock() }
        if cancelled {
            if child.isRunning { child.terminate() }
            throw CancellationError()
        }
        subsystem = child
    }
    var activeCount:Int {
        lock.lock(); defer { lock.unlock() }
        return tasks.count
    }
    func start(_ task:URLSessionTask) throws {
        lock.lock(); defer { lock.unlock() }
        while paused && !cancelled { lock.wait() }
        if cancelled { task.cancel(); throw CancellationError() }
        tasks[ObjectIdentifier(task)] = task
        task.resume()
    }
    func remove(_ task:URLSessionTask,payload:Int64 = 0) {
        lock.lock(); defer { lock.unlock() }
        bodyBytes += max(0,payload)
        tasks[ObjectIdentifier(task)] = nil
    }
    func backoff(_ delay:TimeInterval) throws {
        lock.lock(); defer { lock.unlock() }
        let until = Date().addingTimeInterval(delay)
        while !cancelled && Date() < until { _ = lock.wait(until:until) }
        if cancelled { throw CancellationError() }
    }
    func set(paused:Bool,cancel:Bool = false) {
        lock.lock()
        self.paused = paused
        cancelled = cancelled || cancel
        if cancel,let subsystem,subsystem.isRunning { subsystem.terminate() }
        let pending = cancel ? Array(tasks.values) : []
        lock.broadcast()
        lock.unlock()
        for task in pending { task.cancel() }
    }
    func checkpoint(_ task:URLSessionTask? = nil) throws {
        lock.lock(); defer { lock.unlock() }
        let suspended = paused
        if suspended { task?.suspend() }
        while paused && !cancelled { lock.wait() }
        if cancelled { task?.cancel(); throw CancellationError() }
        if suspended { task?.resume() }
    }
}

// URLSession delivers one task's callbacks serially. Each range owns an
// independent descriptor into the private, unpublished destination file.
private final class RangeWriter:NSObject,URLSessionDataDelegate,@unchecked Sendable {
    let done = DispatchSemaphore(value:0)
    private let output:URL
    private let offset:UInt64
    private let count:Int
    private let expectedRange:String
    private let tag:String
    private var handle:FileHandle?
    private var received = 0
    private var failure:Error?
    private var reply:AWSReply?
    private(set) var result:Result<AWSReply,Error> = .failure(Failure("No response from storage."))

    init(output:URL,range:Range<Int64>,size:Int64,tag:String) {
        self.output = output
        offset = UInt64(range.lowerBound)
        count = range.count
        expectedRange = "bytes \(range.lowerBound)-\(range.upperBound-1)/\(size)"
        self.tag = tag
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }

    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                    completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
        guard let http = response as? HTTPURLResponse else {
            failure = Failure("Storage did not respond.")
            completionHandler(.cancel)
            return
        }
        let headers = AWSReply(status:http.statusCode,data:Data(),region:http.value(forHTTPHeaderField:"x-amz-bucket-region"),
            tag:http.value(forHTTPHeaderField:"ETag"),contentRange:http.value(forHTTPHeaderField:"Content-Range"),
                    checksum:http.value(forHTTPHeaderField:"x-amz-checksum-sha256"),
                    retryAfter:AWSReply.retryDelay(http.value(forHTTPHeaderField:"Retry-After")),
                    length:http.value(forHTTPHeaderField:"Content-Length").flatMap(Int64.init),
                    requestID:http.value(forHTTPHeaderField:"x-amz-request-id"))
        reply = headers
        // Let the request layer handle region hints, throttling and retryable errors.
        guard (200...299).contains(headers.status) else { completionHandler(.allow); return }
        do {
            guard headers.status == 206,headers.tag == tag,headers.contentRange == expectedRange,
                  http.expectedContentLength < 0 || http.expectedContentLength == Int64(count) else {
                throw Failure("A download part changed or was incomplete. Refresh and retry.")
            }
            let file = try FileHandle(forWritingTo:output)
            handle = file
            try file.seek(toOffset:offset)
            completionHandler(.allow)
        } catch { failure = error; completionHandler(.cancel) }
    }
    func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive data:Data) {
        if let status = reply?.status,!(200...299).contains(status) {
            if let size = reply?.data.count,size <= AWSReply.errorBodyLimit {
                reply?.data.append(data.prefix(AWSReply.errorBodyLimit+1-size))
            }
            return
        }
        guard let handle,failure == nil else { return }
        do {
            guard data.count <= count - received else { throw Failure("Oversized download part.") }
            try handle.write(contentsOf:data)
            received += data.count
        } catch { failure = error; dataTask.cancel() }
    }
    func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
        result = Result {
            try handle?.close()
            if let failure { throw failure }
            if let error { throw error }
            guard let reply,reply.status != 206 || received == count else { throw Failure("Incomplete download part.") }
            return reply
        }
        done.signal()
    }
}

final class AWSTransport:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    static let shared = AWSTransport()
    // Reuse a separate ephemeral session per slot to avoid a single multiplexed connection.
    private static let sessions = (0..<12).map { _ in AWSTransport() }
    static func download(_ request:URLRequest,_ output:URL?,limit:Int64,progress:((Int64)->Void)?,control:DownloadControl?) throws -> AWSReply {
        // Journaled S3 downloads validate in-memory ranges before writing.
        let range = request.value(forHTTPHeaderField:"Range") != nil
        guard let control,output != nil || range else { return try shared.send(request,output,limit:limit,progress:progress,control:control) }
        return try control.withSlot { index in
            try sessions[index].send(request,output,limit:limit,progress:progress,control:control)
        }
    }
    static func stream(_ request:URLRequest,to output:URL,range:Range<Int64>,size:Int64,tag:String,
                       progress:@escaping (Int64)->Void,control:DownloadControl?) throws -> AWSReply {
        if let control {
            return try control.withSlot { index in
                try sessions[index].sendRange(request,to:output,range:range,size:size,tag:tag,progress:progress,control:control)
            }
        }
        return try shared.sendRange(request,to:output,range:range,size:size,tag:tag,progress:progress,control:nil)
    }
    func sendRange(_ request:URLRequest,to output:URL,range:Range<Int64>,size:Int64,tag:String,
                   progress:@escaping (Int64)->Void,control:DownloadControl?) throws -> AWSReply {
        let writer = RangeWriter(output:output,range:range,size:size,tag:tag)
        lock.lock()
        let task = session.dataTask(with:request)
        lock.unlock()
        task.delegate = writer
        if let control { try control.start(task) } else { task.resume() }
        defer { control?.remove(task) }
        while writer.done.wait(timeout:.now()+0.16) == .timedOut {
            try control?.checkpoint(task)
            progress(task.countOfBytesReceived)
        }
        try control?.checkpoint()
        return try writer.result.get()
    }
    private let protocolClass:URLProtocol.Type?
    init(protocolClass:URLProtocol.Type? = nil) { self.protocolClass = protocolClass; super.init() }
    private lazy var session:URLSession = {
        let config = URLSessionConfiguration.ephemeral
        if let protocolClass { config.protocolClasses = [protocolClass] }
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration:config,delegate:self,delegateQueue:nil)
    }()
    private let lock = NSLock()
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }

    // Bound each response before writing it. A missing or inaccurate Content-Length
    // must never give a peer an unbounded temporary download.
    private final class ResponseWriter:NSObject,URLSessionDataDelegate,@unchecked Sendable {
        let done = DispatchSemaphore(value:0)
        let output:URL?
        private var remaining:Int64
        private var data = Data()
        private var handle:FileHandle?
        private var failure:Error?
        var result:Result<AWSReply,Error> = .failure(Failure("No response from storage."))
        init(_ output:URL?,limit:Int64) {
            self.output = output
            remaining = output == nil ? 16 * 1024 * 1024 : limit
        }
        func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                        newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }
        func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive response:URLResponse,
                        completionHandler:@escaping (URLSession.ResponseDisposition)->Void) {
            do {
                guard let http = response as? HTTPURLResponse else { throw Failure("Invalid storage response.") }
                let saving = output != nil && [200,206].contains(http.statusCode)
                if !saving { remaining = 16 * 1024 * 1024 }
                guard remaining >= 0,dataTask.originalRequest?.httpMethod == "HEAD" || response.expectedContentLength <= remaining else { throw Failure("Storage response exceeds the download limit.") }
                if saving,let output {
                    guard fm.createFile(atPath:output.path,contents:nil,attributes:[.posixPermissions:0o600]) else {
                        throw Failure("Cannot stage the download.")
                    }
                    handle = try FileHandle(forWritingTo:output)
                }
                completionHandler(.allow)
            } catch { failure = error; completionHandler(.cancel) }
        }
        func urlSession(_ session:URLSession,dataTask:URLSessionDataTask,didReceive chunk:Data) {
            guard failure == nil else { return }
            do {
                guard chunk.count <= remaining else { throw Failure("Storage response exceeds the download limit.") }
                remaining -= Int64(chunk.count)
                if let handle { try handle.write(contentsOf:chunk) }
                else if output == nil { data.append(chunk) }
                else if data.count <= AWSReply.errorBodyLimit {
                    data.append(chunk.prefix(AWSReply.errorBodyLimit+1-data.count))
                }
            } catch { failure = error; dataTask.cancel() }
        }
        func urlSession(_ session:URLSession,task:URLSessionTask,didCompleteWithError error:Error?) {
            result = Result {
                try handle?.close()
                if let failure { throw failure }
                if let error { throw error }
                guard let http = task.response as? HTTPURLResponse else { throw Failure("Storage did not respond.") }
                return AWSReply(status:http.statusCode,data:data,region:http.value(forHTTPHeaderField:"x-amz-bucket-region"),tag:http.value(forHTTPHeaderField:"ETag"),contentRange:http.value(forHTTPHeaderField:"Content-Range"),
                    checksum:http.value(forHTTPHeaderField:"x-amz-checksum-sha256"),
                    retryAfter:AWSReply.retryDelay(http.value(forHTTPHeaderField:"Retry-After")),
                    length:http.value(forHTTPHeaderField:"Content-Length").flatMap(Int64.init),
                    requestID:http.value(forHTTPHeaderField:"x-amz-request-id"))
            }
            done.signal()
        }
    }
    func send(_ request:URLRequest,_ output:URL?,limit:Int64 = RemoteFile.unknownLimit,progress:((Int64)->Void)? = nil,control:DownloadControl? = nil) throws -> AWSReply {
        try control?.checkpoint()
        let box = ResponseWriter(output,limit:limit)
        lock.lock()
        let task = session.dataTask(with:request)
        lock.unlock()
        task.delegate = box
        if let control { try control.start(task) } else { task.resume() }
        defer {
            let received = request.value(forHTTPHeaderField:"Range") != nil ? task.countOfBytesReceived : 0
            control?.remove(task,payload:request.httpMethod == "PUT" ? task.countOfBytesSent : received)
        }
        while box.done.wait(timeout:.now()+0.16) == .timedOut {
            try control?.checkpoint(task)
            if output != nil { progress?(task.countOfBytesReceived) }
        }
        try control?.checkpoint()
        return try box.result.get()
    }
}

final class S3Client {
    private let keys:SessionKeys
    private var region:String
    private let bucket:String
    private let endpoint:String
    typealias Transport = (URLRequest,URL?) throws -> AWSReply
    private let send:Transport
    #if TESTING
    static var fixtureTransport:Transport?
    #endif
    convenience init(_ location:Location,progress:((Int64)->Void)? = nil,control:DownloadControl? = nil,downloadLimit:Int64 = RemoteFile.unknownLimit) throws {
        #if TESTING
        if location.endpoint == "https://folders.invalid", let fixture = Self.fixtureTransport {
            try self.init(location,transport:{ request,output in
                if request.httpMethod == "PUT" { control?.recordPayload(Int64(request.httpBody?.count ?? 0)) }
                let reply = try fixture(request,output)
                if request.value(forHTTPHeaderField:"Range") != nil { control?.recordPayload(Int64(reply.data.count)) }
                return reply
            })
            self.control = control
            return
        }
        #endif
        try self.init(location,transport:{ try AWSTransport.download($0,$1,limit:downloadLimit,progress:progress,control:control) })
        self.control = control
        useSession = true
    }
    init(_ location:Location,transport:@escaping Transport) throws {
        bucket = location.bucket
        endpoint = location.endpoint ?? ""
        self.send = transport
        if let explicit = location.credentials {
            keys = explicit
            region = location.region.isEmpty ? "us-east-1" : location.region
        } else {
            guard endpoint.isEmpty else { throw Failure("Use dedicated access keys for a custom server.") }
            let env = ProcessInfo.processInfo.environment
            let resolved = try AWSProfiles.local(env).resolve(location.account,env:env)
            keys = resolved.0
            region = location.region.isEmpty ? resolved.1 : location.region
        }
        try keys.validate()
        guard [keys.access,keys.secret,keys.token].allSatisfy({ $0.rangeOfCharacter(from:.whitespacesAndNewlines.union(.controlCharacters)) == nil }) else { throw Failure("Check for spaces or line breaks in your keys.") }
    }
    // Each worker owns its region hint. Only the transport is shared.
    private var control:DownloadControl?
    private var useSession = false
    private var rangeTransport:AWSTransport?
    convenience init(_ location:Location,rangeTransport:AWSTransport) throws {
        try self.init(location,transport:{ try rangeTransport.send($0,$1) })
        self.rangeTransport = rangeTransport
        useSession = true
    }
    private init(worker:S3Client,output:URL,range:Range<Int64>,size:Int64,tag:String,progress:@escaping (Int64)->Void) {
        keys = worker.keys
        region = worker.region
        bucket = worker.bucket
        endpoint = worker.endpoint
        control = worker.control
        if let transport = worker.rangeTransport {
            send = { request,_ in
                try transport.sendRange(request,to:output,range:range,size:size,tag:tag,progress:progress,control:worker.control)
            }
        } else if worker.useSession {
            send = { request,_ in
                try AWSTransport.stream(request,to:output,range:range,size:size,tag:tag,progress:progress,control:worker.control)
            }
        }
        else { send = worker.send }
    }
    static func validateEndpoint(_ value:String) throws {
        guard value.isEmpty || (URL(string:value).map { url in
            url.scheme == "https" && url.host != nil && url.user == nil && url.password == nil && url.path.isEmpty && url.query == nil && url.fragment == nil
        } ?? false) else { throw Failure("Enter an HTTPS server address without a path, such as https://storage.example.com") }
    }
    @discardableResult
    func request(_ method:String = "GET",key:String = "",query:[String:String] = [:],body:Data = Data(),
                 headers:[String:String] = [:],output:URL? = nil,identity:Bool = false,retry:Bool = true) throws -> AWSReply {
        try Self.validateEndpoint(endpoint)
        guard region.range(of:#"^[a-z0-9-]{1,64}\z"#,options:.regularExpression) != nil,
              bucket.isEmpty || bucket.range(of:#"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z"#,options:.regularExpression) != nil else { throw Failure("Check the region and bucket name.") }
        guard !key.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." }) else { throw Failure("Object paths containing dot segments are unsupported.") }
        let service = identity ? "sts" : "s3"
        let pathStyle = !endpoint.isEmpty || bucket.contains(".")
        let prefix = !identity && !bucket.isEmpty && !pathStyle ? bucket + "." : ""
        let suffix = region.hasPrefix("cn-") ? "amazonaws.com.cn" : "amazonaws.com"
        let address = endpoint.isEmpty ? "https://\(prefix)\(service).\(region).\(suffix)" : endpoint
        guard let base = URL(string:address), !identity || endpoint.isEmpty else { throw Failure("Account checks are available for AWS only.") }
        let path = (pathStyle && !bucket.isEmpty ? "/"+bucket : "") + "/" + key
        let clock = DateFormatter()
        clock.locale = Locale(identifier:"en_US_POSIX")
        clock.timeZone = TimeZone(secondsFromGMT:0)
        clock.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        let req = try Signing.sign(method,base:base,path:path,query:query,service:service,region:region,keys:keys,body:body,headers:headers,timestamp:clock.string(from:Date()))
        let reply = try send(req,output)
        if retry, endpoint.isEmpty, !identity, [301,307,400,403].contains(reply.status), let hint = reply.region, hint != region {
            region = hint
            return try request(method,key:key,query:query,body:body,headers:headers,output:output,retry:false)
        }
        if [408,429,500,502,503,504].contains(reply.status) { throw TemporaryDownloadError(status:reply.status,retryAfter:reply.retryAfter) }
        guard (200...299).contains(reply.status) else {
            if identity { throw Failure("AWS couldn’t verify this connection (HTTP \(reply.status)). Check your region and credentials.") }
            throw S3RequestFailure(reply,method:method,query:query,headers:headers)
        }
        return reply
    }
    func accountID() throws -> String {
        let response = try request(query:["Action":"GetCallerIdentity","Version":"2011-06-15"],identity:true)
        guard let id = response.value("Account") else { throw Failure("AWS did not return an account number.") }
        return id
    }
    func checkFolder(_ prefix:String) throws {
        let query = bucket.isEmpty ? (endpoint.isEmpty ? ["max-buckets":"1"] : [:]) :
            ["list-type":"2","delimiter":"/","prefix":prefix,"max-keys":"1"]
        let root = try request(query:query).xml().rootElement()
        guard root?.localName == (bucket.isEmpty ? "ListAllMyBucketsResult" : "ListBucketResult") else {
            throw Failure("Unexpected listing response.")
        }
    }
    private func listingKey(_ raw:String) -> String? {
        // Translate + before percent decoding so %2B stays literal.
        raw.replacingOccurrences(of:"+",with:" ").removingPercentEncoding
    }

    // A destructive review needs the full set of keys. Omit the delimiter
    // to include nested objects and the folder's own optional "/" marker.
    func objectsForRemoval(under prefix:String,limit:Int) throws -> [Entry] {
        let incomplete = Failure("Couldn’t verify the full S3 folder. Refresh and try again.")
        guard !bucket.isEmpty,prefix.utf8.count > 1,prefix.hasSuffix("/") else { throw incomplete }
        var query = ["list-type":"2","prefix":prefix,"encoding-type":"url"]
        var objects = [Entry](),keys = Set<Data>(),tokens = Set<String>()
        func field(_ node:XMLElement,_ name:String) -> String? {
            let fields = node.elements(forName:name)
            return fields.count == 1 ? fields.first?.stringValue : nil
        }
        while true {
            try control?.checkpoint()
            guard let root = try request(query:query).xml().rootElement(),root.localName == "ListBucketResult",
                  field(root,"EncodingType") == "url",let rawPrefix = field(root,"Prefix"),
                  let returned = listingKey(rawPrefix),returned.utf8.elementsEqual(prefix.utf8),
                  root.elements(forName:"CommonPrefixes").isEmpty,
                  let truncated = field(root,"IsTruncated"),["true","false"].contains(truncated)
            else { throw incomplete }
            let page = root.elements(forName:"Contents")
            guard field(root,"KeyCount").flatMap(Int.init) == page.count else { throw incomplete }
            guard page.count <= limit - objects.count else { throw Failure("Choose a smaller folder tree.") }
            for node in page {
                guard let raw = field(node,"Key"),let key = listingKey(raw),
                      key.utf8.starts(with:prefix.utf8),key.utf8.count <= 1024,
                      !key.split(separator:"/").contains(where:{ $0 == "." || $0 == ".." }),
                      keys.insert(Data(key.utf8)).inserted,
                      let size = field(node,"Size").flatMap(Int64.init),size >= 0,size <= Int64.max/100_000,
                      let tag = field(node,"ETag") else { throw incomplete }
                objects.append(Entry(key,false,size,tag:tag))
            }
            if truncated == "false" { break }
            guard !page.isEmpty,let token = field(root,"NextContinuationToken"),!token.isEmpty,
                  tokens.insert(token).inserted else { throw incomplete }
            query["continuation-token"] = token
        }
        guard !objects.isEmpty else { throw Failure("The S3 folder is gone. Refresh before trying again.") }
        // Stable raw-byte order for the second review. Children precede markers.
        return objects.sorted { $1.name.utf8.lexicographicallyPrecedes($0.name.utf8) }
    }

    func list(_ prefix:String) throws -> [Entry] {
        let buckets = bucket.isEmpty
        let seconds = Date.ISO8601FormatStyle()
        let fractions = Date.ISO8601FormatStyle(includingFractionalSeconds:true)
        func timestamp(_ value:String?) -> Date? {
            guard let value else { return nil }
            return try? (value.contains(".") ? fractions : seconds).parse(value)
        }
        var query = buckets ? (endpoint.isEmpty ? ["max-buckets":"1000"] : [:]) :
            ["list-type":"2","delimiter":"/","prefix":prefix,"encoding-type":"url"]
        var entries:[Entry] = [], seen = Set<String>()
        while true {
            let doc = try request(query:query).xml()
            guard let root = doc.rootElement(),root.localName == (buckets ? "ListAllMyBucketsResult" : "ListBucketResult") else { throw Failure("Unexpected listing response.") }
            func field(_ node:XMLElement,_ name:String) -> String? { node.elements(forName:name).first?.stringValue }
            let encoded = field(root,"EncodingType") == "url"
            if buckets {
                for item in root.elements(forName:"Buckets").flatMap({ $0.elements(forName:"Bucket") }) {
                    if let name = field(item,"Name") {
                        var entry = Entry(name,true)
                        entry.metadata.created = timestamp(field(item,"CreationDate"))
                        entries.append(entry)
                    }
                }
            } else {
                for folder in [true,false] {
                    for node in root.elements(forName:folder ? "CommonPrefixes" : "Contents") {
                        guard let raw = field(node,folder ? "Prefix" : "Key"),
                              let full = encoded ? listingKey(raw) : raw,
                              full.utf8.starts(with:prefix.utf8), full.utf8.count > prefix.utf8.count else { continue }
                        var name = String(decoding:full.utf8.dropFirst(prefix.utf8.count),as:UTF8.self)
                        if folder && name.hasSuffix("/") { name.removeLast() }
                        var entry = Entry(name,folder,field(node,"Size").flatMap(Int64.init),tag:field(node,"ETag"))
                        entry.metadata.modified = timestamp(field(node,"LastModified"))
                        entry.metadata.storageClass = field(node,"StorageClass")
                        entries.append(entry)
                    }
                }
            }
            guard let token = field(root,buckets ? "ContinuationToken" : "NextContinuationToken"), !token.isEmpty else {
                if field(root,"IsTruncated") == "true" { throw Failure("The server returned an incomplete listing.") }
                break
            }
            guard seen.insert(token).inserted else { throw Failure("The server repeated a page of files.") }
            query["continuation-token"] = token
        }
        return entries
    }
    func createFolder(_ path:String) throws {
        guard !bucket.isEmpty, !path.isEmpty else { throw Failure("Open a bucket first.") }
        try request("PUT",key:path+"/",headers:["if-none-match":"*","content-type":"application/x-directory"])
    }
    func upload(_ file:URL,key:String,size:Int64,partSize:Int = 16*1024*1024,progress:(Int64)->Void = { _ in }) throws {
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        let guardWrite = ["if-none-match":"*"]
        if size <= partSize {
            let bytes = try input.read(upToCount:partSize+1) ?? Data()
            guard bytes.count == size else { throw Failure("File size changed.") }
            try request("PUT",key:key,body:bytes,headers:guardWrite)
            return
        }
        guard size <= Int64(partSize)*10000 else { throw Failure("This file exceeds the current multipart limit.") }
        let start = try request("POST",key:key,query:["uploads":""],headers:["content-type":"application/octet-stream"])
        guard let id = start.value("UploadId") else { throw Failure("Multipart upload could not start.") }
        do {
            var total:Int64 = 0, number = 1
            let root = XMLElement(name:"CompleteMultipartUpload")
            while let chunk = try input.read(upToCount:partSize), !chunk.isEmpty {
                total += Int64(chunk.count)
                guard total <= size else { throw Failure("File size changed.") }
                let reply = try request("PUT",key:key,query:["uploadId":id,"partNumber":String(number)],body:chunk)
                guard let tag = reply.tag else { throw Failure("Missing upload confirmation.") }
                let part = XMLElement(name:"Part")
                part.addChild(XMLElement(name:"PartNumber",stringValue:String(number)))
                part.addChild(XMLElement(name:"ETag",stringValue:tag))
                root.addChild(part)
                progress(total)
                number += 1
            }
            guard total == size else { throw Failure("File size changed.") }
            let result = try request("POST",key:key,query:["uploadId":id],body:Data(root.xmlString.utf8),headers:guardWrite.merging(["content-type":"application/xml"]){a,_ in a})
            guard try result.xml().rootElement()?.localName == "CompleteMultipartUploadResult" else { throw Failure("The server could not complete this upload.") }
        } catch {
            _ = try? request("DELETE",key:key,query:["uploadId":id])
            throw error
        }
    }
}

struct TemporaryDownloadError:LocalizedError {
    let status:Int
    var retryAfter:Double? = nil
    var errorDescription:String? { "Storage is temporarily unavailable (HTTP \(status))." }
}

private final class DownloadParts {
    private let lock = NSLock()
    private var next:Int64 = 0
    private var completed:Int64 = 0
    private var running:[Int:Int64] = [:]
    private(set) var failure:Error?
    func reserve(size:Int64,chunk:Int64) -> Range<Int64>? {
        lock.lock(); defer { lock.unlock() }
        guard failure == nil,next < size else { return nil }
        let start = next
        next += min(size-next,chunk)
        return start..<next
    }
    func update(_ index:Int,_ bytes:Int64,finished:Bool = false,progress:(Int64)->Void) {
        lock.lock(); defer { lock.unlock() }
        if finished { running[index] = nil; completed += bytes }
        else { running[index] = max(running[index] ?? 0,bytes) }
        progress(completed + running.values.reduce(0,+))
    }
    func fail(_ error:Error) {
        lock.lock(); defer { lock.unlock() }
        if failure == nil { failure = error }
    }
}

extension S3Client {
    private func fetch(_ key:String,headers:[String:String],output:URL) throws -> AWSReply {
        for attempt in 0...2 {
            do { return try request(key:key,headers:headers,output:output) }
            catch {
                let transient = (error as? URLError).map {
                    [.timedOut,.networkConnectionLost,.cannotConnectToHost,.notConnectedToInternet,.dnsLookupFailed].contains($0.code)
                } ?? false
                guard attempt < 2, transient || error is TemporaryDownloadError else { throw error }
                let delay = Double(1 << attempt)*Double.random(in:0.4...0.8)
                if let control { try control.backoff(delay) }
                else { Thread.sleep(forTimeInterval:delay) }
            }
        }
        throw Failure("Download failed.")
    }

    // Aim for six rounds of work per lane. Keep retries bounded and round up
    // to 64 KiB so the final round does not consist of one tiny extra GET.
    static func rangeBytes(size:Int64,lanes:Int) -> Int64 {
        let unit:Int64 = 64 * 1024
        let unitsPerRound = Int64(min(12,max(1,lanes))) * 6 * unit
        let units = (max(1,size) - 1) / unitsPerRound + 1
        return min(512,max(128,units)) * unit
    }

    func download(_ key:String,entry:Entry,to file:URL,lanes:Int,progress:@escaping (Int64)->Void) throws {
        var headers = [String:String]()
        if let tag = entry.tag {
            guard tag.utf8.count <= 1024,tag.range(of:#"^"[^"\s\p{Cc}]+"\z"#,options:.regularExpression) != nil else {
                throw Failure("The server returned an invalid object identifier.")
            }
            headers["if-match"] = tag
        }
        guard lanes > 1, endpoint.isEmpty, let size = entry.size, size >= 32*1024*1024, let tag = entry.tag else {
            let reply = try fetch(key,headers:headers,output:file)
            guard reply.status == 200,entry.tag == nil || reply.tag == entry.tag else {
                throw Failure("Unexpected response or changed object. Refresh and retry.")
            }
            return
        }
        guard fm.createFile(atPath:file.path,contents:nil,attributes:[.posixPermissions:0o600]) else {
            throw Failure("Cannot prepare the download.")
        }
        let chunk = Self.rangeBytes(size:size,lanes:lanes)
        let parts = DownloadParts()
        let count = min(lanes,12,Int((size-1)/chunk+1))
        DownloadControl.runWorkers(count) { index in
            do {
                var resolvedRegion = self.region
                while let range = parts.reserve(size:size,chunk:chunk) {
                    let worker = S3Client(worker:self,output:file,range:range,size:size,tag:tag) {
                        parts.update(index,min(Int64(range.count),$0),progress:progress)
                    }
                    worker.region = resolvedRegion
                    let bounds = "\(range.lowerBound)-\(range.upperBound-1)"
                    let headers = ["if-match":tag,"range":"bytes="+bounds]
                    if self.useSession {
                        let reply = try worker.fetch(key,headers:headers,output:file)
                        guard reply.status == 206 else { throw Failure("Unexpected range response.") }
                    } else {
                        let part = file.deletingLastPathComponent().appendingPathComponent("part-\(index)")
                        defer { try? fm.removeItem(at:part) }
                        let reply = try worker.fetch(key,headers:headers,output:part)
                        guard reply.status == 206,reply.tag == tag,reply.contentRange == "bytes \(bounds)/\(size)" else {
                            throw Failure("A download part changed or was incomplete. Refresh and retry.")
                        }
                        let bytes = try Data(contentsOf:part,options:.mappedIfSafe)
                        guard bytes.count == range.count else { throw Failure("Incomplete download part.") }
                        let destination = try FileHandle(forWritingTo:file)
                        defer { try? destination.close() }
                        try destination.seek(toOffset:UInt64(range.lowerBound))
                        try destination.write(contentsOf:bytes)
                    }
                    resolvedRegion = worker.region
                    parts.update(index,Int64(range.count),finished:true,progress:progress)
                }
            } catch { parts.fail(error) }
        }
        if let error = parts.failure { throw error }
    }
}
