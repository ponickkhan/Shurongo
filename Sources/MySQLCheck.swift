import Foundation
import Darwin

// A read-only Classic Protocol check. No client greeting, login or SQL is sent.
enum MySQLCheck {
    enum Result:String {
        case greeting = "MySQL replied"
        case error = "MySQL returned an error"
        case timeout = "No response within 3 seconds"
        case unknown = "Response not recognized"
        case unreachable = "No reply from the destination"
        case cancelled = "Check cancelled"
    }
    struct Report {
        let result:Result
        let milliseconds:Int
        let date:Date
        var label:String {
            result == .greeting ? "MySQL replied · \(milliseconds) ms" : result.rawValue
        }
    }

    static func check(port:UInt16) async -> Report {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = await connect(port:port,deadline:start+3_000_000_000)
        let duration = DispatchTime.now().uptimeNanoseconds - start
        return Report(result:result,milliseconds:Int(duration/1_000_000),date:Date())
    }

    // Run the short, nonblocking socket loop on a generic executor. A single monotonic
    // deadline covers connect, header and body, including a trickle of partial bytes.
    private static func connect(port:UInt16,deadline:UInt64) async -> Result {
        guard !Task.isCancelled else { return .cancelled }
        let fd = socket(AF_INET,SOCK_STREAM,0)
        guard fd >= 0 else { return .unreachable }
        defer { close(fd) }
        guard fcntl(fd,F_SETFL,O_NONBLOCK) == 0 else { return .unreachable }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let connected = withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if connected != 0 {
            guard errno == EINPROGRESS else { return .unreachable }
            if let failure = wait(fd,Int16(POLLOUT),deadline) { return failure }
            var error:Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&size) == 0,error == 0 else { return .unreachable }
        }
        return receive(fd,deadline:deadline)
    }

    private static func wait(_ fd:Int32,_ events:Int16,_ deadline:UInt64) -> Result? {
        while !Task.isCancelled {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < deadline else { return .timeout }
            var item = pollfd(fd:fd,events:events,revents:0)
            let ready = poll(&item,1,Int32(min(50,(deadline-now+999_999)/1_000_000)))
            if ready > 0 { return DispatchTime.now().uptimeNanoseconds < deadline ? nil : .timeout }
            if ready < 0 && errno != EINTR { return .unreachable }
        }
        return .cancelled
    }

    static func receive(_ fd:Int32,deadline:UInt64) -> Result {
        var bytes = [UInt8](repeating:0,count:4100)
        var needed = 4, count = 0
        while count < needed {
            if let failure = wait(fd,Int16(POLLIN),deadline) { return failure }
            let length = bytes.withUnsafeMutableBytes {
                recv(fd,$0.baseAddress!.advanced(by:count),needed-count,MSG_DONTWAIT)
            }
            if length < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard length > 0 else { return count == 0 ? .unreachable : .unknown }
            count += length
            if count == 4 {
                let size = Int(bytes[0]) | Int(bytes[1]) << 8 | Int(bytes[2]) << 16
                guard bytes[3] == 0,(1...4096).contains(size) else { return .unknown }
                needed += size
            }
        }
        return classify(Array(bytes[4..<needed]))
    }

    static func classify(_ body:[UInt8]) -> Result {
        if body.first == 0xff {
            return body.count >= 4 && (body[1] != 0 || body[2] != 0) ? .error : .unknown
        }
        guard body.first == 10,let end = body.dropFirst().firstIndex(of:0),end > 1,
              body[1..<end].allSatisfy({ (32...126).contains($0) }) else { return .unknown }
        let base = end+1
        // Connection id, scramble, zero filler, capability words, charset, status,
        // authentication length and reserved bytes of a Protocol 10 greeting.
        guard body.count >= base+31,body[base+12] == 0,
              body[base+14] & 0x02 != 0,body[base+21..<base+27].allSatisfy({ $0 == 0 }) else { return .unknown }
        let plugin = body[base+18] & 8 != 0
        let scramble = body[base+14] & 0x80 != 0
        let tail = base+31+(scramble ? max(13,Int(body[base+20])-8) : 0)
        guard body.count >= tail else { return .unknown }
        if plugin {
            // CLIENT_PLUGIN_AUTH ends the greeting with a NUL-terminated name.
            // A complete packet can still contain an incomplete field.
            let name = body[tail...]
            guard name.count >= 2, name.last == 0,
                  name.dropLast().allSatisfy({ (33...126).contains($0) }) else { return .unknown }
        }
        return .greeting
    }
}
