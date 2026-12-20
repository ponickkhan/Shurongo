import Foundation

enum SessionEnvironment:String,Codable,CaseIterable {
    case production = "Production", staging = "Staging", development = "Development", local = "Local"
    static let pasteKey = "terminal.confirmProductionPaste"
}

struct Host: Identifiable, Codable, Equatable {
    var id = UUID()
    var name = ""
    var address = ""
    var port = ""
    var group = ""
    var favorite = false
    var keyPath: String?
    var identityID:UUID?
    var keychain: Bool?
    var forwarding: Forward?
    var system:HostOS?
    var detectOS:Bool?
    var filesFolder:String?
    var terminalFolder:String?
    var environment:SessionEnvironment?
    var title: String { name.isEmpty ? address : name }
    func arguments() throws -> [String] {
        try checkHost(address)
        var args = ["/usr/bin/ssh","-oStrictHostKeyChecking=ask"]
        if !port.isEmpty {
            guard let p = UInt16(port), p > 0 else { throw Failure("Port must be between 1 and 65535.") }
            args += ["-p",String(p)]
        }
        if let identityID {
            args += try SSHIdentity.resolve(identityID).options()
        } else {
            if let path = keyPath { args += try SSHIdentity.fileOptions(path) }
            if keychain == true { args.append("-oUseKeychain=yes") }
        }
        if let forwarding { args += try forwarding.arguments() }
        return args + [address]
    }
}

struct Forward: Codable, Equatable {
    enum Kind: String,Codable,CaseIterable { case local = "Local", remote = "Remote", dynamic = "SOCKS" }
    var kind = Kind.local
    var listen = ""
    var destination = "localhost"
    var port = ""
    func arguments() throws -> [String] {
        guard let n = UInt16(listen), n > 0 else { throw Failure("Choose a listening port from 1 to 65535.") }
        var spec = "127.0.0.1:\(n)"
        if kind != .dynamic {
            guard let p = UInt16(port), p > 0, !destination.contains("@") else {
                throw Failure("Check the destination hostname and port.")
            }
            try checkHost(destination)
            spec += ":\(destination):\(p)"
        }
        return ["-oExitOnForwardFailure=yes",kind == .local ? "-L" : kind == .remote ? "-R" : "-D", spec]
    }
}

struct Recent: Identifiable {
    let id = UUID()
    let date = Date()
    let host: Host?
    let path: String
}

struct Snippet: Codable,Identifiable {
    var id = UUID()
    var name: String
    var command: String
    // Older snippets may contain literal double braces (e.g. Docker templates).
    var usesVariables: Bool? = nil
    static func allowed(_ text:String) -> Bool {
        !text.trimmingCharacters(in:.whitespaces).isEmpty &&
        text.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil
    }
}

extension Host {
    var hostname:String { String(address.split(separator:"@",omittingEmptySubsequences:false).last ?? "") }
    var username:String { address.contains("@") ? String(address.prefix { $0 != "@" }) : "" }

    // Keep the saved user@host representation compatible with older versions.
    mutating func setEndpoint(_ text:String,username:String,port:String) throws {
        func trim(_ value:String) -> String { value.trimmingCharacters(in:.whitespacesAndNewlines) }
        var server = trim(text), user = trim(username), service = trim(port)
        if server.hasPrefix("ssh://") { server = String(server.dropFirst(6)) }
        if let at = server.firstIndex(of:"@") {
            let pasted = String(server[..<at])
            guard !pasted.isEmpty, user.isEmpty || user == pasted else { throw Failure("Check the username. The pasted address has a different login.") }
            user = pasted
            server = String(server[server.index(after:at)...])
        }
        if let colon = server.firstIndex(of:":") {
            let pasted = String(server[server.index(after:colon)...])
            guard !pasted.isEmpty, service.isEmpty || service == pasted else { throw Failure("Check the port in the address and the Port field.") }
            service = pasted
            server = String(server[..<colon])
        }
        guard !server.isEmpty,!server.contains("@"),!user.contains("@") else { throw Failure("Enter a hostname, IP address or SSH alias.") }
        let destination = user.isEmpty ? server : user+"@"+server
        try checkHost(destination)
        guard service.isEmpty || (service.allSatisfy(\.isNumber) && (UInt16(service) ?? 0) > 0) else { throw Failure("Port must be between 1 and 65535.") }
        address = destination
        self.port = service
    }
}

// OpenSSH runs this fixed local notification after authentication. No host text enters the command.
struct LoginSignal {
    let token = "SHURONGO_READY_" + UUID().uuidString
    private var pending = Data()
    private(set) var connected = false
    var options:[String] {
        ["-oConnectTimeout=15","-oServerAliveInterval=30","-oServerAliveCountMax=3",
         "-oPermitLocalCommand=yes","-oLocalCommand=/bin/echo -n "+token]
    }
    mutating func consume(_ bytes:Data) -> Data {
        guard !connected else { return bytes }
        pending.append(bytes)
        let needle = Data(token.utf8)
        if let range = pending.range(of:needle) {
            pending.removeSubrange(range)
            connected = true
            return flush()
        }
        var retain = min(needle.count-1,pending.count)
        while retain > 0 && !pending.suffix(retain).elementsEqual(needle.prefix(retain)) { retain -= 1 }
        let ready = Data(pending.dropLast(retain))
        pending = Data(pending.suffix(retain))
        return ready
    }
    mutating func flush() -> Data {
        defer { pending.removeAll() }
        return pending
    }
}

enum HostOS:String,Codable {
    case ubuntu = "Ubuntu", debian = "Debian", fedora = "Fedora", alpine = "Alpine", arch = "Arch Linux"
    case rhel = "Red Hat", rocky = "Rocky Linux", centos = "CentOS", amazon = "Amazon Linux"
    case linux = "Linux", mac = "macOS", windows = "Windows", freebsd = "FreeBSD", openbsd = "OpenBSD"

    static func parse(_ response:String) -> HostOS? {
        let lines = response.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }
        if lines.contains("Darwin") { return .mac }
        if lines.contains("FreeBSD") { return .freebsd }
        if lines.contains("OpenBSD") { return .openbsd }
        if lines.contains(where: { $0.hasPrefix("Microsoft Windows [") }) { return .windows }
        guard lines.contains("Linux") else { return nil }
        let id = lines.first { $0.hasPrefix("ID=") }?.dropFirst(3).trimmingCharacters(in:CharacterSet(charactersIn:"\"'")) ?? ""
        let systems:[String:HostOS] = ["ubuntu":.ubuntu,"debian":.debian,"fedora":.fedora,"alpine":.alpine,"arch":.arch,"rhel":.rhel,"rocky":.rocky,"centos":.centos,"amzn":.amazon]
        return systems[id] ?? .linux
    }
}

extension Host {
    var endpointID:String { address + ":" + port }
    var projectAddress:String { port.isEmpty ? address : endpointID }
    static func saved() -> [Host] {
        (try? JSONDecoder().decode([Host].self,from:UserDefaults.standard.data(forKey:"savedHosts.v1") ?? Data())) ?? []
    }
    func remember(_ system:HostOS) {
        var hosts = Host.saved()
        guard let i = hosts.firstIndex(where:{ $0.id == id && $0.endpointID == endpointID && $0.detectOS != false }) else { return }
        hosts[i].system = system
        if let encoded = try? JSONEncoder().encode(hosts) { UserDefaults.standard.set(encoded,forKey:"savedHosts.v1") }
    }
}

struct Tunnel:Identifiable,Codable,Equatable {
    enum Check:String,Codable { case mysql }
    static let storage = "savedTunnels.v1"
    var id = UUID()
    var hostID:UUID
    var name = ""
    var rule = Forward(listen:"15432",port:"5432")
    var database:Bool = true
    var server:Host?
    var keepRunning:Bool?
    var reconnect:Bool?
    var pinned:Bool?
    var check:Check?
    var checksMySQL:Bool { rule.kind == .local && check == .mysql }
    static func saved() -> [Tunnel] { decode(UserDefaults.standard.data(forKey:storage) ?? Data()) }
    var endpoint:String { "127.0.0.1:"+rule.listen }
    var target:String { rule.kind == .dynamic ? "SOCKS" : rule.destination+":"+rule.port }
    var title:String { name.isEmpty ? target : name }
    static func decode(_ data:Data) -> [Tunnel] {
        (try? JSONDecoder().decode([Tunnel].self,from:data)) ?? []
    }
    static func suggestedPort(for port:String,excluding used:Set<UInt16>) -> String {
        guard var candidate = UInt16("1"+port) else { return "" }
        while used.contains(candidate) {
            guard candidate < UInt16.max else { return "" }
            candidate += 1
        }
        return String(candidate)
    }
    func launch(using hosts:[Host]) throws -> Host {
        guard var host = server ?? hosts.first(where:{ $0.id == hostID }) else { throw Failure("Choose a saved SSH host for this tunnel.") }
        _ = try rule.arguments()
        host.id = id
        host.name = title
        host.forwarding = rule
        return host
    }
}
extension Host {
    func tunnelArguments(_ signal:LoginSignal,background:Bool = false) throws -> [String] {
        guard forwarding != nil else { throw Failure("Add a forwarding rule.") }
        var args = try arguments()
        // The tunnel must own its connection so stopping it also releases its listeners.
        let options = ["-N","-T","-oControlMaster=no","-oControlPath=none","-oControlPersist=no",
                       "-oForkAfterAuthentication=no","-oRemoteCommand=none","-oClearAllForwardings=no"]
        args.insert(contentsOf:options + signal.options,at:1)
        if background {
            args.removeAll { $0 == "-oStrictHostKeyChecking=ask" }
            args.insert(contentsOf:["-oBatchMode=yes","-oStrictHostKeyChecking=yes","-oNumberOfPasswordPrompts=0",
                                    "-oPasswordAuthentication=no","-oKbdInteractiveAuthentication=no"],at:1)
        }
        return args
    }
}

extension Host {
    static func startingFolder(_ value:String?) throws -> String? {
        guard let value,!value.isEmpty,value != ".",value != "~" else { return nil }
        guard value.hasPrefix("/"), value.rangeOfCharacter(from:.controlCharacters) == nil else {
            throw Failure("Use an absolute starting folder such as /srv/app, or leave it blank for home.")
        }
        return value
    }
    // SFTP may report a path relative to the login directory. Keep the
    // leading ./ so cd cannot parse a filename as an option.
    static func fileFolder(_ value:String) throws -> String? {
        if value.hasPrefix("./"),value.rangeOfCharacter(from:.controlCharacters) == nil { return value }
        return try startingFolder(value)
    }
    func reportedDirectory(_ value:String) -> String? {
        guard value.utf8.count <= 4096,let url = URLComponents(string:value),
              url.scheme == "file",url.host?.lowercased() == hostname.lowercased(),
              url.port == nil,url.user == nil,url.password == nil,url.query == nil,url.fragment == nil,
              !url.path.hasPrefix("//"),url.path.hasPrefix("/"),
              url.path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        return url.path
    }
    func terminalArguments(fromFile folderOverride:String? = nil) throws -> [String] {
        var server = self
        if folderOverride != nil { server.forwarding = nil }
        var args = try server.arguments()
        if folderOverride != nil { args.insert("-oClearAllForwardings=yes",at:1) }
        let path = try folderOverride.map { try Self.fileFolder($0) } ?? Self.startingFolder(terminalFolder)
        guard let folder = path else { return args }
        // Quote the path as one literal. No commands are typed into the interactive prompt.
        let literal = "'" + folder.replacingOccurrences(of:"'",with:"'\\''") + "'"
        args.insert("-tt",at:1)
        args.append("cd " + literal + " || printf '%s\\n' 'Shurongo could not open the starting folder. Using the login directory.' >&2; exec \"$SHELL\" -l")
        return args
    }
    func fileLoginArguments(socket:String,signal:LoginSignal,passwordLogin:Bool = false) throws -> [String] {
        var login = self
        login.forwarding = nil
        if passwordLogin {
            guard !username.isEmpty else { throw Failure("Enter the SFTP username.") }
            login.identityID = nil
            login.keyPath = nil
            login.keychain = nil
        }
        var args = try login.arguments()
        if passwordLogin {
            // A saved password belongs to this exact server, never an SSH config alias or proxy.
            args.insert(contentsOf:["-F","/dev/null","-oPubkeyAuthentication=no",
                "-oPreferredAuthentications=password,keyboard-interactive","-oPasswordAuthentication=yes",
                "-oKbdInteractiveAuthentication=yes"],at:1)
        }
        args.insert("-oBatchMode=no",at:1)
        let options = ["-N","-T","-S",socket,"-oControlMaster=yes","-oControlPersist=no",
                       "-oClearAllForwardings=yes","-oForwardAgent=no","-oForwardX11=no",
                       "-oForkAfterAuthentication=no","-oRemoteCommand=none"]
        args.insert(contentsOf:options + signal.options,at:1)
        return args
    }
}

// Transient form input only. Passwords must never become part of Host or Location.
struct FileLogin {
    var server = "" { didSet { checkEdit(boundServer,server) } }
    var username = "" { didSet { checkEdit(boundUser,username) } }
    var port = "" { didSet { checkEdit(boundPort,port) } }
    var usePassword = true {
        didSet { if usePassword != oldValue { password = ""; remember = false } }
    }
    var password = "" {
        didSet {
            passwordCleared = false
            if oldValue.isEmpty && !password.isEmpty { bindPassword() }
        }
    }
    var remember = false
    var localFolder = ""
    private(set) var passwordCleared = false
    private var boundServer:String?
    private var boundUser:String?
    private var boundPort:String?

    init(server:String = "",username:String = "",port:String = "",password:String = "") {
        self.server = server
        self.username = username
        self.port = port
        self.password = password
        if !password.isEmpty { bindPassword() }
    }
    // A field that was blank when the password was typed can still be filled
    // one character at a time. Once submitted, protect the entire destination,
    // including a blank port (the default), even after a connection test.
    private mutating func bindPassword(submitted:Bool = false) {
        boundServer = submitted || !server.isEmpty ? server : nil
        boundUser = submitted || !username.isEmpty ? username : nil
        boundPort = submitted || !port.isEmpty ? port : nil
    }
    private mutating func checkEdit(_ bound:String?,_ value:String) {
        if !password.isEmpty,let bound,bound != value {
            password = ""
            passwordCleared = true
        }
    }
    mutating func load(_ location:Location) {
        password = ""
        let host = Host(address:location.account)
        server = host.hostname
        username = host.username
        port = location.sftpPort.map(String.init) ?? ""
        usePassword = location.account.isEmpty || location.passwordLogin == true
    }
    static func validatePassword(_ value:String) throws {
        guard !value.isEmpty,value.rangeOfCharacter(from:.controlCharacters.union(.newlines)) == nil else {
            throw Failure("Enter a password without line breaks or control characters.")
        }
    }
    mutating func resolve(_ location:Location) throws -> Location {
        var host = Host()
        var address = server.trimmingCharacters(in:.whitespacesAndNewlines)
        if address.lowercased().hasPrefix("sftp://") { address = String(address.dropFirst(7)) }
        if address.lowercased().hasPrefix("ftp://") { throw Failure("This connection requires SFTP. Ask your provider for the SFTP address and port.") }
        try host.setEndpoint(address,username:username,port:port)
        if usePassword {
            guard !host.username.isEmpty else { throw Failure("Enter the SFTP username.") }
            if !password.isEmpty {
                try Self.validatePassword(password)
                bindPassword(submitted:true)
            }
        }
        var result = location
        result.fileLink = nil
        result.account = host.address
        result.sftpPort = UInt16(host.port)
        result.passwordLogin = usePassword ? true : nil
        if usePassword { result.identityID = nil }
        let path = location.path.trimmingCharacters(in:.whitespacesAndNewlines)
        guard path.rangeOfCharacter(from:.controlCharacters) == nil else { throw Failure("Check the remote folder path.") }
        result.path = path.isEmpty || path == "~" ? "." : path
        return result
    }
    func localPath() throws -> String? {
        let text = localFolder.trimmingCharacters(in:.whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let path = (text as NSString).expandingTildeInPath
        var directory:ObjCBool = false
        guard path.hasPrefix("/"),fm.fileExists(atPath:path,isDirectory:&directory),directory.boolValue else {
            throw Failure("Choose an existing folder on this Mac or leave Local folder blank.")
        }
        return path
    }
}

extension Tunnel {
    var listenerLabel:String {
        guard !rule.listen.isEmpty else { return "Choose port" }
        return rule.kind == .remote ? "Port "+rule.listen : endpoint
    }
    var destinationLabel:String {
        if rule.kind == .dynamic { return "SOCKS via SSH" }
        guard !rule.destination.isEmpty,!rule.port.isEmpty else { return "Set destination" }
        return target
    }
    func matches(_ term:String,host:Host?) -> Bool {
        term.isEmpty || [title,listenerLabel,destinationLabel,rule.kind.rawValue,
                         database ? "Database" : "Custom",host?.title ?? "",host?.address ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(term) }
    }
}
