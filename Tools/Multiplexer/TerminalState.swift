import Foundation

extension UUID {
    static func terminalID() -> UUID {
        var bytes = UUID().uuid
        let ms = UInt64(Date().timeIntervalSince1970*1000)
        withUnsafeMutableBytes(of:&bytes) { buffer in
            for i in 0..<6 { buffer[i] = UInt8(truncatingIfNeeded:ms >> (40-i*8)) }
            buffer[6] = 0x70 | (buffer[6] & 0xf)
        }
        return UUID(uuid:bytes)
    }
}

// Parse across arbitrary PTY reads. OSC input is untrusted, even on localhost.
// Emit only a finite vocabulary. No free-form titles, commands or launch hooks.
struct ProgramStatus {
    private enum Mode { case text, escape, osc, terminator, discard, discardEscape, csi, string, stringEscape }
    private var mode = Mode.text
    private var payload:[UInt8] = []
    mutating func consume(_ chunk:Data,plain:Bool = false,
                          report:(String,String?)->Void) -> [UInt8] {
        var result:[UInt8] = []
        func finish() {
            guard let line = String(bytes:payload,encoding:.ascii),line.hasPrefix("7501;") else { return }
            let parts = line.split(separator:";",omittingEmptySubsequences:false)
            if parts.count == 2,["idle","working","done","errored"].contains(parts[1]) {
                report(String(parts[1]),nil)
            } else if parts.count == 3,parts[1] == "blocked",["login","permission","question"].contains(parts[2]) {
                report("blocked",String(parts[2]))
            }
        }
        for b in chunk {
            if b == 24 || b == 26 { mode = .text; continue }
            switch mode {
            case .text:
                if b == 27 { mode = .escape }
                else if plain && (b == 9 || b == 10 || (b >= 32 && b != 127)) { result.append(b) }
            case .escape:
                switch b {
                case 93: mode = .osc; payload.removeAll(keepingCapacity:true)
                case 91: mode = .csi
                case 80,88,94,95: mode = .string
                case 27: break
                default: mode = .text
                }
            case .csi:
                if b == 27 { mode = .escape }
                else if b >= 64 && b <= 126 { mode = .text }
            case .string: if b == 27 { mode = .stringEscape }
            case .stringEscape: mode = b == 92 ? .text : .string
            case .osc:
                if b == 7 { finish(); mode = .text }
                else if b == 27 { mode = .terminator }
                else if payload.count < 64 && b >= 32 && b < 127 { payload.append(b) }
                else { mode = .discard }
            case .terminator:
                if b == 92 { finish(); mode = .text }
                else { mode = .discard }
            case .discard:
                if b == 7 { mode = .text }
                else if b == 27 { mode = .discardEscape }
            case .discardEscape: mode = b == 92 ? .text : .discard
            }
        }
        return result
    }
}

struct TerminalHistory {
    // Coalesce short prompts. The daemon holds no on-disk transcript.
    private var pages:[Data] = []
    private(set) var truncated = false
    mutating func add(_ data:Data) {
        if let last=pages.last,last.count+data.count <= 65536 { pages[pages.count-1].append(data) }
        else { pages.append(data) }
        if pages.count > 16 { pages.removeFirst(); truncated = true }
    }
    var snapshot:Data {
        var data = Data()
        for page in pages { data.append(page) }
        if truncated {
            // Start at a line boundary rather than in the middle of an escape.
            if let newline=data.firstIndex(of:10) { data = Data(data.dropFirst(newline+1)) }
            else { data = Data() }
        }
        return data
    }
    func capture(html:Bool) -> String {
        var parser = ProgramStatus()
        let bytes = parser.consume(snapshot,plain:true) { _,_ in }
        let text = String(decoding:bytes.suffix(192*1024),as:UTF8.self)
        guard html else { return text }
        return "<pre>"+text.replacingOccurrences(of:"&",with:"&amp;")
            .replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;")+"</pre>"
    }
}
