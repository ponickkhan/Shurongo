import Foundation
import Observation

// Only the authentication choice and a Keychain reference may survive a reconnect.
enum SFTPAuth {
    case ssh, password(UUID?)
    var usesPassword:Bool { if case .password = self { return true }; return false }
}

// A standalone tunnel or SFTP link owns the run. All updates arrive on the main queue.
@Observable final class SSHRun {
    enum Phase:String {
        case starting = "Starting", running = "Running", stopping = "Stopping", stopped = "Stopped", failed = "Failed"
        var active:Bool { self != .stopped && self != .failed }
    }
    let id = UUID()
    var changed:((Phase)->Void)?
    var challenge:(()->Void)?
    private(set) var phase = Phase.starting {
        didSet { changed?(phase) }
    }
    private(set) var message = ""
    private(set) var secretPrompt = false
    private(set) var confirmHost = false
    private let shell = Shell()
    @ObservationIgnored private var pendingPassword:(() throws -> String)?
    @ObservationIgnored private var replacePassword:((String) throws -> Void)?
    @ObservationIgnored private var replacement:String?
    var canReplacePassword:Bool { passwordPrompt && attemptedPassword && replacePassword != nil }
    func dismissPasswordIssue() { passwordIssue = "" }
    private var passwordAccount:String?
    private var attemptedPassword = false
    private(set) var passwordPrompt = false
    private(set) var passwordIssue = ""
    private var signal = LoginSignal()
    var needsReply:Bool { secretPrompt || confirmHost }
    var passwordPendingTrust:Bool { confirmHost && pendingPassword != nil }

    init(host:Host,background:Bool = false) throws {
        let args = try host.tunnelArguments(signal,background:background)
        try start(args,background:background)
    }
    init(files host:Host,socket:String,auth:SFTPAuth,password:String) throws {
        let args = try host.fileLoginArguments(socket:socket,signal:signal,passwordLogin:auth.usesPassword)
        if case .password(let id) = auth {
            passwordAccount = host.address
            if let id {
                replacePassword = { try SFTPKeychain.replace($0,id:id,host:host) }
            }
            if !password.isEmpty { pendingPassword = { password } }
            else if let id { pendingPassword = { try SFTPKeychain.read(id,host:host) } }
        }
        #if TESTING
        if host.address == "demo@fixture.invalid",auth.usesPassword {
            try start(["/bin/sh","-c","stty -echo; printf \"demo@fixture.invalid's password: \"; read value; stty echo; test \"$value\" = 'temporary value' || exit 1; printf %s "+signal.token+"; exec /bin/sleep 30"])
            return
        }
        if host.address == "fixture.invalid" {
            try start(["/bin/sh","-c","printf %s "+signal.token+"; exec /bin/sleep 30"])
            return
        }
        #endif
        try start(args)
    }
    #if TESTING
    init(password:(() throws -> String)? = nil,account:String? = nil,replace:((String) throws -> Void)? = nil,fixture:(String)->[String]) throws {
        pendingPassword = password
        passwordAccount = account
        replacePassword = replace
        try start(fixture(signal.token))
    }
    #endif

    private func start(_ args:[String],background:Bool = false) throws {
        try shell.start(args:args,directory:fm.homeDirectoryForCurrentUser.path,cols:112,rows:24,
                        environment:background ? ["SSH_ASKPASS_REQUIRE":"never"] : [:],
                        deliver:{ [weak self] bytes,done in self?.receive(bytes); done() },
                        ended:{ [weak self] _ in self?.finish() })
    }
    // OpenSSH may prefix a keyboard-interactive prompt with (user@host).
    // Match a complete challenge, never just a substring such as "password".
    static func asksForPassword(_ message:String,account:String?) -> Bool {
        let clean = message.replacingOccurrences(of:#"\x1B\[[0-9;]*m"#,with:"",options:.regularExpression)
        var line = String(clean.split(whereSeparator: \.isNewline).last ?? "")
            .trimmingCharacters(in:.whitespaces).lowercased()
        if let account = account?.lowercased() {
            let user = String(account.prefix { $0 != "@" })
            for prefix in ["("+account+")","["+account+"]",account+"'s ",account+"’s ",user+"'s "] where line.hasPrefix(prefix) {
                line = String(line.dropFirst(prefix.count)).trimmingCharacters(in:.whitespaces)
                break
            }
            if line == "password for "+account+":" || line == "password for "+user+":" { return true }
        }
        return line.range(of:#"^(?:please\s+)?(?:enter\s+(?:your\s+)?)?password\s*:\s*$"#,options:.regularExpression) != nil
    }

    private func receive(_ data:Data) {
        guard phase == .starting || phase == .running else { return }
        let visible = signal.consume(data)
        if signal.connected && phase == .starting {
            pendingPassword = nil
            passwordPrompt = false
            passwordIssue = ""
            // A retry can include another factor. Only commit the opted-in password
            // after OpenSSH has signalled a successful login.
            if let replacement,let replacePassword {
                do { try replacePassword(replacement) }
                catch { passwordIssue = "Connected, but the saved password wasn’t updated. Edit the host to replace it." }
            }
            replacement = nil
            replacePassword = nil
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
            if needsReply { challenge?() }
            passwordPrompt = secretPrompt && Self.asksForPassword(message,account:passwordAccount)
            guard passwordPrompt else { return }
            replacement = nil
            if let fetch = pendingPassword {
                pendingPassword = nil
                do {
                    let password = try fetch()
                    try FileLogin.validatePassword(password)
                    reply(password)
                } catch {
                    passwordIssue = "Couldn’t read the saved password. Enter it for this session or edit the host to replace it."
                }
            } else if attemptedPassword {
                passwordIssue = "The server asked for the password again. Check the username and try again."
            }
        }
    }
    func reply(_ value:String,updateSaved:Bool = false) {
        guard phase == .starting,needsReply,!value.contains(where:{ $0.isNewline }),
              value.rangeOfCharacter(from:.controlCharacters) == nil else { return }
        if confirmHost {
            guard value == "yes" || value == "no" else { return }
        } else {
            guard shell.echoDisabled else { return }
            if updateSaved && canReplacePassword && !value.isEmpty { replacement = value }
            if passwordPrompt { attemptedPassword = true }
            pendingPassword = nil
            passwordIssue = ""
        }
        confirmHost = false
        secretPrompt = false
        message = ""
        passwordPrompt = false
        shell.send(value+"\r")
    }
    private func finish() {
        pendingPassword = nil
        replacement = nil
        replacePassword = nil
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
        pendingPassword = nil
        replacement = nil
        replacePassword = nil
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
    let auth:SFTPAuth
    // Only an open file pane owns idle traffic. Editors and transfers can
    // retain this login after disconnect without keeping the timer alive.
    weak var idle:SFTPIdleChannel?
    private let directory:URL
    var socket:String { directory.appendingPathComponent("s").path }
    init(_ host:Host,auth:SFTPAuth = .ssh,password:String = "") throws {
        self.auth = auth
        self.host = host
        let folder = URL(fileURLWithPath:"/tmp").appendingPathComponent("shurongo-"+UUID().uuidString)
        directory = folder
        try fm.createDirectory(at:folder,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        do { run = try SSHRun(files:host,socket:folder.appendingPathComponent("s").path,auth:auth,password:password) }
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
