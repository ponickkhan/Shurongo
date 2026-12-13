import Foundation
import Observation

// Owned by the workspace independently of terminal tabs. All updates arrive on the main queue.
@Observable final class SSHRun {
    enum Phase:String {
        case starting = "Starting", running = "Running", stopping = "Stopping", stopped = "Stopped", failed = "Failed"
        var active:Bool { self != .stopped && self != .failed }
    }
    let id = UUID()
    var changed:((Phase)->Void)?
    private(set) var phase = Phase.starting {
        didSet { changed?(phase) }
    }
    private(set) var message = ""
    private(set) var secretPrompt = false
    private(set) var confirmHost = false
    private let shell = Shell()
    private var signal = LoginSignal()
    var needsReply:Bool { secretPrompt || confirmHost }

    init(host:Host) throws {
        let args = try host.tunnelArguments(signal)
        try start(args)
    }
    init(files host:Host,socket:String) throws {
        let args = try host.fileLoginArguments(socket:socket,signal:signal)
        #if TESTING
        if host.address == "fixture.invalid" {
            try start(["/bin/sh","-c","printf %s "+signal.token+"; exec /bin/sleep 30"])
            return
        }
        #endif
        try start(args)
    }
    #if TESTING
    init(fixture:(String)->[String]) throws {
        try start(fixture(signal.token))
    }
    #endif

    private func start(_ args:[String]) throws {
        try shell.start(args:args,directory:fm.homeDirectoryForCurrentUser.path,cols:112,rows:24,
                        output:{ [weak self] in self?.receive($0) },
                        ended:{ [weak self] _ in self?.finish() })
    }
    private func receive(_ data:Data) {
        guard phase == .starting || phase == .running else { return }
        let visible = signal.consume(data)
        if signal.connected && phase == .starting {
            phase = .running
            message = ""
            secretPrompt = false
            confirmHost = false
        }
        guard !visible.isEmpty else { return }
        message = String((message + String(decoding:visible,as:UTF8.self)).suffix(4096))
        if phase == .starting {
            confirmHost = message.contains("Are you sure you want to continue connecting") && message.trimmingCharacters(in:.whitespacesAndNewlines).hasSuffix("?")
            secretPrompt = !confirmHost && shell.echoDisabled
        }
    }
    func reply(_ value:String) {
        guard phase == .starting,needsReply,!value.contains(where:{ $0.isNewline }),
              value.rangeOfCharacter(from:.controlCharacters) == nil else { return }
        if confirmHost {
            guard value == "yes" || value == "no" else { return }
        } else if !shell.echoDisabled { return }
        confirmHost = false
        secretPrompt = false
        message = ""
        shell.send(value+"\r")
    }
    private func finish() {
        secretPrompt = false
        confirmHost = false
        if phase == .stopping { phase = .stopped; message = "" }
        else {
            if message.isEmpty { message = "The SSH connection closed unexpectedly." }
            phase = .failed
        }
    }
    func stop() {
        guard phase == .running || phase == .starting else { return }
        phase = .stopping
        secretPrompt = false
        confirmHost = false
        shell.stop()
    }
}


// Keep one authenticated control connection alive while a pane or a transfer uses it.
// This reference and the socket never enter saved location data.
final class FileLink:Equatable {
    static func ==(lhs:FileLink,rhs:FileLink) -> Bool { lhs === rhs }
    let host:Host
    let run:SSHRun
    private let directory:URL
    var socket:String { directory.appendingPathComponent("s").path }
    init(_ host:Host) throws {
        self.host = host
        let folder = URL(fileURLWithPath:"/tmp").appendingPathComponent("shurongo-"+UUID().uuidString)
        directory = folder
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do { run = try SSHRun(files:host,socket:folder.appendingPathComponent("s").path) }
        catch { try? fm.removeItem(at:folder); throw error }
    }
    deinit {
        let session = run, folder = directory
        DispatchQueue.main.async {
            session.changed = nil
            session.stop()
            try? fm.removeItem(at:folder)
        }
    }
}
