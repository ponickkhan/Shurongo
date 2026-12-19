import Security
import Foundation
import CoreGraphics

func rejects(_ operation: () throws -> Void) {
    do { try operation(); fatalError("Expected rejection") } catch {}
}

@main struct Smoke {
    static func testVault() throws {
        // Never touch a real Keychain during smoke tests.
        let id = UUID()
        let aws = Location(provider:.s3,path:"")
        let custom = Location(provider:.s3,path:"",endpoint:"https://store.invalid")
        let keys = SessionKeys(access:"fixture-id",secret:"fixture-only",token:"temporary")
        let payload = try VaultKeychain.encode(keys,id:id,for:aws)
        func read(_ data:Data?,_ location:Location,connection:UUID = id,status:OSStatus = errSecSuccess) throws -> SessionKeys {
            try VaultKeychain.decode(status:status,data:data,id:connection,for:location)
        }
        let decoded = try read(payload,aws)
        let bound = try VaultKeychain.encode(keys,id:id,for:custom)
        let restored = try read(bound,custom)
        precondition(decoded == keys && restored == keys)
        rejects { _ = try read(payload,aws,connection:UUID()) }
        rejects { _ = try read(bound,aws) }
        rejects { _ = try read(payload,custom) }
        rejects { _ = try read(payload,Location(provider:.sftp)) }
        rejects { _ = try read(bound,Location(provider:.s3,endpoint:"https://store.invalid:9443")) }
        rejects { _ = try VaultKeychain.encode(keys,id:id,for:Location(provider:.s3,endpoint:"http://store.invalid")) }
        let legacy = try JSONEncoder().encode([keys.access,keys.secret,keys.token])
        for data in [legacy,payload] {
            do { _ = try read(data,custom); fatalError("Unbound credentials accepted") }
            catch let error as S3BindingError { precondition(!error.localizedDescription.contains("fixture")) }
        }
        for service in ["s3","sftp","firebase"] {
            let query = MacKeychain.query(service:service,account:id.uuidString)
            precondition(query[kSecAttrService as String] as? String == "local.shurongo.workspace."+service)
            precondition(query[kSecUseDataProtectionKeychain as String] as? Bool == false)
            precondition(query[kSecAttrAccessible as String] == nil)
        }
        print("PASS file-based Keychain policy and saved S3 identity, server, provider and legacy rejection")
        let statuses = [errSecUserCanceled,errSecItemNotFound,errSecAuthFailed,errSecInteractionNotAllowed,
                        errSecInteractionRequired,errSecDecode,errSecNotAvailable,errSecMissingEntitlement]
        for status in statuses {
            do { _ = try read(payload,aws,status:status); fatalError("Expected Keychain failure") }
            catch let error as VaultError {
                precondition(error.status == status && error.localizedDescription.contains(String(status)))
                precondition(!error.localizedDescription.contains("fixture"))
            }
        }
        for malformed:Data? in [nil,Data(),Data("[]".utf8),Data(#"["","",""]"#.utf8)] {
            do { _ = try read(malformed,aws); fatalError("Invalid item accepted") }
            catch let error as VaultError { precondition(error.status == errSecDecode) }
        }
        print("PASS saved S3 credential format, Keychain status handling and redacted errors")
    }
    static func testDirectory() throws {
        let server = Host(name:"Zulu",address:"test.example",group:"Studio",favorite:true)
        let old = SavedConnection(name:"Archive",location:Location(provider:.s3,path:"",bucket:"sample"),hasKeys:true)
        let previous = try JSONEncoder().encode(old)
        precondition(!String(decoding:previous,as:UTF8.self).contains("group"))
        var archive = try JSONDecoder().decode(SavedConnection.self,from:previous)
        precondition(archive.group == nil && archive.hasKeys && archive.id == old.id)
        let upload = SavedConnection(name:"Alpha",location:Location(provider:.sftp,path:"."),favorite:true,group:"Studio")
        func list(_ service:String = "All",group:String? = nil,favorites:Bool = false,query:String = "") -> HostDirectory {
            HostDirectory(hosts:[server],files:[archive,upload],query:query,service:service,group:group,favorites:favorites)
        }
        precondition(list().results.map(\.title) == ["Alpha","Zulu","Archive"])
        precondition(list(group:"").results.map(\.title) == ["Archive"])
        precondition(list(group:"studio",favorites:true).counts == ["All":2,"SSH":1,"SFTP":1])
        precondition(list("S3",favorites:true).results.isEmpty)
        archive.group = HostDirectory.groupName("  STUDIO ",among:list().groups)
        archive.favorite = true
        let saved = try JSONDecoder().decode(SavedConnection.self,from:JSONEncoder().encode(archive))
        precondition(saved.group == "Studio" && saved.id == old.id && saved.hasKeys && saved.favorite)
        let s3 = list("S3",group:"Studio",favorites:true,query:" sample ")
        precondition(s3.results.map(\.id) == [archive.id] && s3.favoriteCount == 1)
        precondition(list(query:"studio").results.count == 3 && list("SFTP",group:"Studio").results.count == 1)
        print("PASS unified favorites, group filters, counts, search and legacy file host round trip")

        var layout = ConnectionArrangement()
        layout.usage[server.id] = .init(count:3,date:Date(timeIntervalSince1970:1))
        layout.usage[archive.id] = .init(count:1,date:Date(timeIntervalSince1970:2))
        func ids(_ order:ConnectionOrder) -> [UUID] {
            HostDirectory(hosts:[server],files:[archive,upload],query:"",service:"All",group:nil,
                          favorites:false,order:order,arrangement:layout).results.map(\.id)
        }
        let byUsage = ids(.frequent)
        precondition(byUsage == [server.id,archive.id,upload.id])
        precondition(ids(.recent) == [archive.id,server.id,upload.id])
        precondition(layout.move(upload.id,to:server.id,visible:byUsage,all:byUsage))
        precondition(ids(.manual) == [upload.id,server.id,archive.id])
        let shown = [upload.id,archive.id], before = ids(.manual)
        precondition(layout.move(upload.id,to:archive.id,visible:shown,all:before))
        layout = .decode(try JSONEncoder().encode(layout))
        precondition(ids(.manual) == [archive.id,server.id,upload.id] && ids(.frequent) == byUsage)
        let after = ids(.manual)
        precondition(!layout.move(upload.id,to:archive.id,visible:shown,all:after))
        precondition(!layout.move(UUID(),to:archive.id,visible:after,all:after))
        precondition(!layout.move(server.id,to:server.id,visible:after,all:after))
        precondition(ids(.manual) == after)
        let frames = [server.id:CGRect(x:0,y:0,width:100,height:60),archive.id:CGRect(x:114,y:0,width:100,height:60)]
        precondition(ConnectionArrangement.dropTarget(at:CGPoint(x:107,y:22),frames:frames,excluding:server.id) == archive.id)
        precondition(ConnectionArrangement.dropTarget(at:CGPoint(x:95,y:22),frames:frames,excluding:server.id) == nil)
        precondition(ConnectionArrangement.dropTarget(at:CGPoint(x:162,y:99),frames:frames,excluding:server.id) == nil)
        let suite = "local.shurongo.directory."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = ConnectionArrangement.tunnelStorage
        for id in [server.id,server.id,upload.id,archive.id] {
            ConnectionArrangement.record(id,known:[server.id,archive.id],storage:store,defaults:prefs)
        }
        let recent = ConnectionArrangement.decode(prefs.data(forKey:store))
        precondition(recent.usage.count == 2 && recent.usage[server.id]?.count == 2 && recent.usage[archive.id]?.count == 1)
        precondition(prefs.data(forKey:ConnectionArrangement.storage) == nil)
        print("PASS drag gaps, cancelled drops and isolated usage history")
        print("PASS custom connection order, usage sort, filtered moves, persistence and stale drops")
    }
    static func testDuplicates() throws {
        let identity = UUID()
        let rule = Forward(listen:"15432",destination:"db.internal",port:"5432")
        let host = Host(name:"Studio",address:"sample@example.test",port:"2222",group:"Dev",favorite:true,
                        identityID:identity,forwarding:rule,filesFolder:"/srv",terminalFolder:"/opt")
        let sftp = SavedConnection(name:"Studio Copy",location:Location(provider:.sftp,account:host.address,
            path:"/files",sftpPort:2222,passwordLogin:true),group:"Dev",localFolder:"~/Files",hasPassword:true)
        let proxy = Tunnel(hostID:host.id,name:"Proxy",rule:Forward(kind:.dynamic,listen:"15433"),database:false)
        let reverse = Tunnel(hostID:host.id,rule:Forward(kind:.remote,listen:"15434",port:"80"),database:false)
        let copies = ConnectionCopies(hosts:[host],files:[sftp],tunnels:[proxy,reverse])
        var ssh = copies.host(host)
        precondition(ssh.id != host.id && ssh.name == "Studio copy 2" && ssh.forwarding?.listen == "15434")
        precondition(ssh.identityID == identity && ssh.favorite && ssh.group == "Dev" && ssh.port == host.port)
        precondition(ssh.filesFolder == "/srv" && ssh.terminalFolder == "/opt")
        ssh.forwarding?.destination = "other.internal"
        precondition(host.forwarding == rule)
        let file = copies.file(sftp)
        precondition(file.id != sftp.id && file.name == "Studio copy 2" && file.hasPassword == nil)
        precondition(file.location == sftp.location && file.localFolder == sftp.localFolder && sftp.hasPassword == true)
        var bucket = SavedConnection(name:"Objects",location:Location(provider:.s3,path:"inbox/",bucket:"sample",
            region:"us-west-2",endpoint:"https://storage.example.test",credentials:SessionKeys(access:"fixture",secret:"fixture")),hasKeys:true)
        let template = ConnectionTemplate(name:"New archive",item:.file(bucket))
        let encoded = try JSONEncoder().encode(template)
        precondition(!String(decoding:encoded,as:UTF8.self).contains("fixture"))
        guard case .file(let source) = try JSONDecoder().decode(ConnectionTemplate.self,from:encoded).source else { fatalError() }
        precondition(source.id != bucket.id && source.usesAccessKeys && source.location.credentials == nil)
        let batch = copies.batch([.ssh(host),.ssh(host),.file(bucket),.file(sftp)])
        precondition(Set(batch.map(\.id)).count == 4 && Set(batch.map(\.title)).count == 4)
        guard case .ssh(let first) = batch[0],case .ssh(let second) = batch[1],case .file(let cloud) = batch[2],case .file(let transfer) = batch[3] else { fatalError() }
        precondition(first.forwarding?.listen != second.forwarding?.listen && cloud.askForKeys == true)
        precondition(cloud.location.credentials == nil && !cloud.hasKeys && transfer.hasPassword == nil)
        precondition(LocalPort.suggestion(after:65535,excluding:[1024]) { $0 == 1025 ? .busy : .free } == 1026)
        precondition(LocalPort.suggestion(after:15432,excluding:[]) { _ in .unknown } == nil)
        precondition(LocalPort.status(0) == .unknown)
        print("PASS template isolation, batch names and port suggestions with busy or unverifiable listeners")
        let keys = copies.file(bucket)
        precondition(keys.id != bucket.id && !keys.hasKeys && keys.location.credentials == nil)
        precondition(keys.location.endpoint == bucket.location.endpoint && bucket.hasKeys && bucket.location.credentials != nil)
        bucket.hasKeys = false
        bucket.location.credentials = nil
        bucket.location.endpoint = nil
        for profile in ["","studio"] {
            bucket.location.account = profile
            precondition(copies.file(bucket).location == bucket.location)
        }
        let tunnel = copies.tunnel(proxy)
        precondition(tunnel.id != proxy.id && tunnel.hostID == host.id && tunnel.name == "Proxy copy")
        precondition(tunnel.rule.kind == .dynamic && tunnel.rule.listen == "15434" && !tunnel.database)
        let attached = copies.tunnel(Tunnel(hostID:host.id,name:host.title,rule:rule,database:false))
        let launched = try attached.launch(using:[host])
        precondition(launched.id == attached.id && launched.forwarding?.listen == "15434" && launched.identityID == identity)
        let direct = Tunnel(hostID:host.id,rule:Forward(listen:"65535",port:"5432"),server:host)
        let independent = copies.tunnel(direct)
        precondition(independent.database && independent.server?.id == independent.hostID && independent.hostID != host.id)
        precondition(independent.rule.listen == "1024" && independent.rule.port == "5432")
        let remote = copies.tunnel(reverse)
        precondition(remote.rule.kind == .remote && remote.rule.listen == "15435" && remote.rule.port == "80")
        print("PASS independent SSH, SFTP, S3 and tunnel copies, credential isolation and listening ports")
    }
    static func main() throws {
        var lines = DraftLines()
        let sample:NSString = "a\n🚀\r\nb\rc\u{2028}d\n"
        precondition(lines.line(at:sample.length,in:sample) == (6,sample.length))
        precondition(lines.line(at:4,in:sample) == (2,2))
        precondition(lines.line(at:6,in:sample) == (3,6))
        lines.invalidate(from:2)
        precondition(lines.line(at:5,in:"a\nbcd") == (2,2))
        lines.invalidate(from:1)
        precondition(lines.line(at:3,in:"abc") == (1,0))
        lines.invalidate(from:0)
        precondition(lines.line(at:0,in:"") == (1,0))
        print("PASS editor line offsets for Unicode, trailing lines, mixed endings and edits")
        try testDirectory()
        try testDuplicates()
        try testVault()
        precondition(HostOS.parse("Linux\r\nID=ubuntu\r\n") == .ubuntu)
        precondition(HostOS.parse("Linux\nID=\"amzn\"") == .amazon)
        precondition(HostOS.parse("Linux\nID='debian'") == .debian)
        precondition(HostOS.parse("Linux\nID=unknown") == .linux)
        precondition(HostOS.parse("Darwin\n") == .mac)
        precondition(HostOS.parse("Microsoft Windows [Version 10.0]") == .windows)
        precondition(HostOS.parse("SSH: session denied") == nil)
        let savedSystem = try JSONDecoder().decode(Host.self,from:JSONEncoder().encode(Host(address:"example.invalid",system:.ubuntu)))
        precondition(savedSystem.system == .ubuntu)
        print("PASS remote system detection, unknown fallback and host badge persistence")
        let (credentials,region) = try SessionKeys.parse("""
        export AWS_ACCESS_KEY_ID="ASIAEXAMPLE"
        export AWS_SECRET_ACCESS_KEY='fake-secret'
        export AWS_SESSION_TOKEN=example+token/==
        export AWS_DEFAULT_REGION="us-west-2"
        """)
        let folderURL = "s3://example-bucket/Team/Reports/"
        let s3 = try Location.s3("aws s3 ls " + folderURL,region:region,credentials:credentials)
        precondition(s3.label == folderURL && s3.region == "us-west-2")
        let encoded = try JSONEncoder().encode(s3)
        let json = String(decoding:encoded,as:UTF8.self)
        precondition(!json.contains("ASIAEXAMPLE") && !json.contains("fake-secret") && !json.contains("example+token"))
        let decoded = try JSONDecoder().decode(Location.self,from:encoded)
        precondition(decoded.label == folderURL && decoded.credentials == nil)
        let profile = try Location.s3("aws s3 ls " + folderURL + " --profile example --region us-west-2")
        precondition(profile.account == "example" && profile.region == region)
        rejects { _ = try Location.s3("aws s3 rm " + folderURL) }
        rejects { _ = try Location.s3("aws s3 ls " + folderURL + " --profile account",credentials:credentials) }
        rejects { _ = try SessionKeys.parse("export AWS_ACCESS_KEY_ID=$(echo bad)") }
        rejects { _ = try SessionKeys.parse("AWS_ACCESS_KEY_ID=ASIAEXAMPLE\nAWS_SECRET_ACCESS_KEY=dummy") }
        print("PASS S3 address, export parser, profile options and secret exclusion")
        var target = Host()
        try target.setEndpoint("ssh://alice@fixture.invalid:2200",username:"",port:"")
        precondition(target.hostname == "fixture.invalid" && target.username == "alice" && target.port == "2200")
        rejects { try target.setEndpoint("alice@fixture.invalid",username:"bob",port:"") }
        rejects { try target.setEndpoint("server",username:"",port:"99999") }
        try target.setEndpoint("alias",username:"",port:"")
        precondition(target.address == "alias" && target.port.isEmpty)
        var signal = LoginSignal()
        let event = Data(signal.token.utf8)
        let first = signal.consume(Data("prompt".utf8)+event.prefix(7))
        precondition(!signal.connected && first == Data("prompt".utf8))
        let second = signal.consume(Data(event.dropFirst(7))+Data("welcome".utf8))
        precondition(signal.connected && second == Data("welcome".utf8))
        print("PASS SSH endpoint fields, paste, invalid port, split login signal")
        let configured = Host(address:"user@fixture.invalid",port:"2200",keyPath:"/tmp/test identity",keychain:true,
                              forwarding:Forward(listen:"8080",port:"80"),filesFolder:"/var/www",terminalFolder:"/srv/foo's files")
        let restoredHost = try JSONDecoder().decode(Host.self,from:JSONEncoder().encode(configured))
        let fileArgs = try restoredHost.fileLoginArguments(socket:"/tmp/test/socket",signal:LoginSignal())
        precondition(fileArgs.contains("-N") && fileArgs.contains("-T") && fileArgs.contains("-oClearAllForwardings=yes"))
        precondition(!fileArgs.contains("-L") && fileArgs.last == configured.address && fileArgs.contains("2200"))
        precondition(fileArgs.contains("/tmp/test identity") && fileArgs.contains("-oUseKeychain=yes"))
        precondition(restoredHost.filesFolder == "/var/www" && restoredHost.terminalFolder == configured.terminalFolder)
        let command = try restoredHost.terminalArguments()
        precondition(command.contains("-tt") && command.last!.contains("cd '/srv/foo'\\''s files'"))
        let unmodified = try Host(address:"alias").terminalArguments()
        precondition(unmodified.last == "alias" && !unmodified.contains("-tt"))
        rejects { _ = try Host.startingFolder("/tmp\nexit") }
        rejects { _ = try Host.startingFolder("relative") }
        print("PASS independent SSH and SFTP starting folders, path quoting, isolated authentication and forwarding exclusion")
        do {
            let draft = Location(provider:.sftp,path:".")
            var first = FileLogin(server:"127.0.0.1",port:"2222")
            first.password = "form fixture"
            first.username = "q"
            first.username = "qa"
            let endpoint = try first.resolve(draft)
            precondition(endpoint.account == "qa@127.0.0.1" && first.password == "form fixture")
            first.username = "other"
            precondition(first.password.isEmpty && first.passwordCleared)
            first.password = "another fixture"
            precondition(!first.passwordCleared)
            first.server = "other.invalid"
            precondition(first.password.isEmpty && first.passwordCleared)
            var next = FileLogin()
            next.password = "first field"
            next.username = "qa"
            next.server = "fixture.invalid"
            _ = try next.resolve(draft)
            precondition(next.password == "first field")
            next.port = "2222"
            precondition(next.password.isEmpty && next.passwordCleared)
            next.password = "new fixture"
            next.remember = true
            next.usePassword = false
            precondition(next.password.isEmpty && !next.remember && !next.passwordCleared)
            print("PASS SFTP password before username, first field completion, changed account, server, default port and auth switch")
        }
        do {
            var login = FileLogin(server:"sftp://demo@fixture.invalid:2222",password:"temporary value")
            let targetSFTP = try login.resolve(Location(provider:.sftp,path:"",identityID:UUID()))
            precondition(targetSFTP.account == "demo@fixture.invalid" && targetSFTP.sftpPort == 2222)
            precondition(targetSFTP.path == "." && targetSFTP.identityID == nil && targetSFTP.passwordLogin == true)
            let fileHost = Host(address:targetSFTP.account,port:"2222",identityID:UUID())
            let passwordArgs = try fileHost.fileLoginArguments(socket:"/tmp/test/socket",signal:LoginSignal(),passwordLogin:true)
            for option in ["-N","-T","-oPubkeyAuthentication=no","-oBatchMode=no","-oStrictHostKeyChecking=ask","-F","/dev/null","-oPreferredAuthentications=password,keyboard-interactive"] {
                precondition(passwordArgs.contains(option))
            }
            precondition(!passwordArgs.joined().contains(login.password))
            let entry = SavedConnection(name:"Fixture",location:targetSFTP,localFolder:"/tmp",hasPassword:true)
            let metadata = try JSONEncoder().encode(entry)
            precondition(!String(decoding:metadata,as:UTF8.self).contains(login.password))
            let restored = try JSONDecoder().decode(SavedConnection.self,from:metadata)
            precondition(restored.location == targetSFTP && restored.localFolder == "/tmp" && restored.hasPassword == true)
            let record = try JSONEncoder().encode([fileHost.endpointID,login.password])
            let decoded = try SFTPKeychain.decode(record,host:fileHost)
            precondition(decoded == login.password)
            for changed in [Host(address:fileHost.address,port:"22"),Host(address:"other@fixture.invalid",port:"2222"),Host(address:"demo@other.invalid",port:"2222")] {
                rejects { _ = try SFTPKeychain.decode(record,host:changed) }
            }
            login.localFolder = "~"
            let expanded = try login.localPath()
            precondition(expanded == fm.homeDirectoryForCurrentUser.path)
            login.localFolder = "relative"
            rejects { _ = try login.localPath() }
            login.server = "fixture.invalid"
            rejects { _ = try login.resolve(targetSFTP) }
            login.username = "demo"
            login.password = "a\nb"
            rejects { _ = try login.resolve(targetSFTP) }
            login.password = ""
            login.server = "ftp://fixture.invalid"
            rejects { _ = try login.resolve(targetSFTP) }
            login.load(Location(provider:.sftp,account:"alias",path:"."))
            precondition(!login.usePassword && login.server == "alias")
            print("PASS SFTP password login, endpoint-bound credentials, local and remote folders, legacy aliases and secret exclusion")
        }
        let base = Host(address:"user@fixture.invalid")
        var legacy = try JSONSerialization.jsonObject(with:JSONEncoder().encode(base)) as! [String:Any]
        legacy.removeValue(forKey:"keyPath")
        var saved = try JSONDecoder().decode(Host.self,from:JSONSerialization.data(withJSONObject:legacy))
        let original = try saved.arguments()
        precondition(original.last == base.address && !original.contains("-i"))
        let example = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString+" example key")
        try Data().write(to:example,options:.withoutOverwriting)
        defer { try? fm.removeItem(at:example) }
        saved.keyPath = example.path
        saved.keychain = true
        saved.port = "2222"
        precondition(Tunnel.suggestedPort(for:"5432",excluding:[15432,15433]) == "15434")
        var db = Tunnel(hostID:saved.id)
        db.rule.destination = "db.example.internal"
        precondition(db.matches("DB.EXAMPLE",host:saved) && db.matches("15432",host:nil))
        precondition(db.matches(saved.address,host:saved) && !db.matches("absent.invalid",host:nil))
        precondition(db.listenerLabel == "127.0.0.1:15432" && db.destinationLabel == "db.example.internal:5432")
        var custom = db
        custom.database = false
        custom.rule.kind = .remote
        precondition(custom.listenerLabel == "Port 15432")
        custom.rule.kind = .dynamic
        precondition(custom.matches("SOCKS",host:saved) && !custom.destinationLabel.contains("5432"))
        print("PASS tunnel search and local, reverse and SOCKS address labels")
        let otherDB = Tunnel(hostID:saved.id,rule:Forward(listen:"13306",port:"3306"))
        let records = Tunnel.decode(try JSONEncoder().encode([db,otherDB]))
        precondition(records.count == 2 && records[0].id != records[1].id)
        let through = try records[0].launch(using:[saved])
        let dbArgs = try through.arguments()
        precondition(through.id != saved.id && db.hostID == saved.id && saved.forwarding == nil)
        precondition(dbArgs.contains("127.0.0.1:15432:db.example.internal:5432") && dbArgs.contains("-L"))
        precondition(dbArgs.contains("2222") && dbArgs.contains(example.path) && dbArgs.last == saved.address)
        var manual = db
        manual.server = Host(address:"tester@fixture.invalid",port:"2201")
        let roundTrip = Tunnel.decode(try JSONEncoder().encode([manual]))[0]
        let direct = try roundTrip.launch(using:[])
        let background = try direct.tunnelArguments(LoginSignal())
        precondition(background.contains("-N") && background.contains("-T") && background.contains("-oControlPath=none"))
        precondition(background.last == "tester@fixture.invalid" && background.contains("2201") && background.contains("-L"))
        let inspect = Process()
        inspect.executableURL = URL(fileURLWithPath:background[0])
        inspect.arguments = ["-q","-G","-F","/dev/null"] + Array(background.dropFirst())
        let config = Pipe()
        inspect.standardOutput = config
        try inspect.run()
        let sshConfig = String(decoding:config.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self)
        inspect.waitUntilExit()
        precondition(inspect.terminationStatus == 0 && sshConfig.contains("sessiontype none") && sshConfig.contains("requesttty false"))
        print("PASS direct tunnel without saved hosts, OpenSSH no shell and no remote TTY")
        var revised = saved
        revised.port = "2244"
        revised.identityID = UUID()
        let refreshed = try otherDB.launch(using:[revised])
        precondition(refreshed.port == "2244" && refreshed.identityID == revised.identityID)
        rejects { _ = try db.launch(using:[]) }
        db.rule.listen = "0"
        rejects { _ = try db.launch(using:[saved]) }
        print("PASS independent database tunnels, saved SSH login, updated identity, missing host and invalid port")
        for mode in Forward.Kind.allCases {
            saved.forwarding = Forward(kind:mode,listen:"8080",destination:"localhost",port:"80")
            let args = try saved.arguments()
            precondition(args.contains("-oUseKeychain=yes") && args.contains(example.path))
            precondition(args.contains(mode == .dynamic ? "127.0.0.1:8080" : "127.0.0.1:8080:localhost:80"))
            precondition(args.contains(mode == .local ? "-L" : mode == .remote ? "-R" : "-D"))
            let ssh = Process()
            ssh.executableURL = URL(fileURLWithPath:args[0])
            ssh.arguments = ["-q","-G","-F","/dev/null"] + Array(args.dropFirst())
            ssh.standardOutput = FileHandle.nullDevice
            try ssh.run()
            ssh.waitUntilExit()
            precondition(ssh.terminationStatus == 0)
        }
        saved.forwarding = Forward(listen:"0")
        rejects { _ = try saved.arguments() }
        saved.forwarding = Forward(listen:"80",destination:"bad:host",port:"80")
        rejects { _ = try saved.arguments() }
        saved.forwarding = nil
        saved.port = "65536"
        rejects { _ = try saved.arguments() }
        precondition(Snippet.allowed("git status") && !Snippet.allowed("a\nb") && !Snippet.allowed("a\u{1b}"))
        print("PASS legacy hosts, SSH option parsing, forwarding rules and snippet validation")
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let keyRoot = root.appendingPathComponent("test keys")
        let phrase = "test-only-and-temporary"
        print("Testing SSH key generation with a temporary fixture…")
        let identity = try SSHIdentity.generate(name:"Fixture",passphrase:phrase,useKeychain:true,root:keyRoot)
        precondition(identity.algorithm == "ssh-ed25519" && identity.fingerprint.hasPrefix("SHA256:"))
        let linked = try SSHIdentity.link(name:"Same",path:identity.path,passphrase:phrase,useKeychain:false)
        precondition(linked.fingerprint == identity.fingerprint)
        rejects { _ = try SSHIdentity.link(name:"Bad",path:identity.path,passphrase:"wrong",useKeychain:false) }
        rejects { _ = try SSHIdentity.link(name:"Public",path:identity.path+".pub",passphrase:"",useKeychain:false) }
        let pasted = try PastedKey(String(contentsOfFile:identity.path,encoding:.utf8).replacingOccurrences(of:"\n",with:"\r\n"))
        precondition(pasted.encrypted)
        let imported = try SSHIdentity.importing(pasted,name:"Pasted",passphrase:phrase,useKeychain:false,existing:[],root:keyRoot)
        precondition(imported.fingerprint == identity.fingerprint)
        rejects { _ = try PastedKey(identity.publicKey) }
        rejects { _ = try PastedKey("-----BEGIN OPENSSH PRIVATE KEY-----\npartial") }
        rejects { _ = try SSHIdentity.importing(pasted,name:"Duplicate",passphrase:phrase,useKeychain:false,existing:[identity],root:keyRoot) }
        let plainPath = keyRoot.appendingPathComponent("plain").path
        let generator = Process()
        generator.executableURL = URL(fileURLWithPath:"/usr/bin/ssh-keygen")
        generator.arguments = ["-q","-t","ed25519","-f",plainPath,"-N",""]
        try generator.run(); generator.waitUntilExit()
        let plain = try PastedKey(String(contentsOfFile:plainPath,encoding:.utf8))
        precondition(!plain.encrypted)
        rejects { _ = try SSHIdentity.importing(plain,name:"Blank",passphrase:"",useKeychain:false,existing:[],root:keyRoot) }
        rejects { _ = try SSHIdentity.importing(pasted,name:"Locked",passphrase:"",useKeychain:false,existing:[],allowPlain:true,root:keyRoot) }
        let unprotected = try SSHIdentity.importing(plain,name:"Plain",passphrase:"",useKeychain:false,existing:[],allowPlain:true,root:keyRoot)
        let generated = try SSHIdentity.generate(name:"Plain",passphrase:"",useKeychain:false,allowPlain:true,root:keyRoot)
        for item in [unprotected,generated] {
            let attrs = try fm.attributesOfItem(atPath:item.path)
            precondition(attrs[.posixPermissions] as? Int == 0o600)
            _ = try SSHIdentity.link(name:"Test",path:item.path,passphrase:"",useKeychain:false)
        }
        print("PASS explicit passphrase opt-out, private permissions and encrypted input guard")
        let protected = try SSHIdentity.importing(plain,name:"Protected",passphrase:phrase,useKeychain:false,existing:[],root:keyRoot)
        let reread = try PastedKey(String(contentsOfFile:protected.path,encoding:.utf8))
        precondition(reread.encrypted)
        rejects { _ = try SSHIdentity.link(name:"No password",path:protected.path,passphrase:"",useKeychain:false) }
        print("PASS encrypted paste, CRLF normalization, duplicate and public-key rejection, blank key protection")
        let metadata = try JSONEncoder().encode([identity])
        let text = String(decoding:metadata,as:UTF8.self)
        precondition(!text.contains(phrase) && !text.contains("PRIVATE KEY"))
        let suite = "test.shurongo."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        defaults.set(metadata,forKey:SSHIdentity.storage)
        let options = try SSHIdentity.resolve(identity.id,defaults:defaults).options()
        precondition(options.contains(identity.path) && options.contains("-oUseKeychain=yes"))
        let sftpLocation = Location(provider:.sftp,account:"fixture.invalid",path:".",sftpPort:2222,identityID:identity.id)
        let restored = try JSONDecoder().decode(Location.self,from:JSONEncoder().encode(sftpLocation))
        precondition(restored.identityID == identity.id && restored.sftpPort == 2222)
        rejects { _ = try Host(address:"fixture.invalid",identityID:UUID()).arguments() }
        rejects { _ = try SFTP("fixture.invalid",identityID:UUID()) }
        try Data("different".utf8).write(to:URL(fileURLWithPath:identity.path))
        rejects { _ = try SSHIdentity.resolve(identity.id,defaults:defaults) }
        print("PASS protected Ed25519 generation, import, identity metadata, SFTP persistence, missing and changed keys")
        func folder(_ name: String) throws -> Location {
            let path = root.appendingPathComponent(name)
            try fm.createDirectory(at:path,withIntermediateDirectories:false)
            return Location(path:path.path)
        }
        let source = try folder("source"), dest = try folder("dest"), back = try folder("back")
        var remote = try folder("remote")
        remote.provider = .sftp
        remote.account = "fixture.invalid"
        for location in [try folder("edit-local"), Location(provider:.sftp,account:"fixture.invalid",path:try folder("edit-remote").path)] {
            let path = location.child(".env")
            let input = Data("EXAMPLE=test\r\n".utf8)
            let created = try location.saveText(".env",bytes:input,original:nil)
            let loaded = try location.readText(".env")
            precondition(created == loaded && created.mode == 0o600)
            rejects { _ = try location.saveText(".env",bytes:Data(),original:nil) }
            chmod(path,0o750)
            let script = try location.readText(".env")
            let updated = try location.saveText(".env",bytes:Data("updated".utf8),original:script)
            precondition(updated.mode == 0o750)
            try input.write(to:URL(fileURLWithPath:path))
            rejects { _ = try location.saveText(".env",bytes:Data(),original:updated) }
            let after = try location.readText(".env")
            precondition(after.bytes == input)
            try fm.createSymbolicLink(atPath:location.child("link"),withDestinationPath:path)
            rejects { _ = try location.readText("link") }
            rejects { try location.checkFileName("../\u{301}bad") }
            rejects { _ = try location.saveText("../bad",bytes:input,original:nil) }
            rejects { _ = try location.saveText("binary",bytes:Data([0]),original:nil) }
            rejects { _ = try location.saveText("large",bytes:Data(repeating:65,count:TextFile.limit+1),original:nil) }
            let files = try fm.contentsOfDirectory(atPath:location.path)
            precondition(files.sorted() == [".env","link"])
        }
        print("PASS local and OpenSSH text creation, conflicts, private mode, scripts, links, limits and cleanup")
        for location in [source,remote] {
            try location.makeFolder("Week 01")
            let rows = try location.list()
            precondition(rows.contains { $0.name == "Week 01" && $0.folder && $0.metadata.modified != nil })
            rejects { try location.makeFolder("Week 01") }
            for name in ["","..","inside/folder","/tmp", "   ", "a\nb"] {
                rejects { try location.makeFolder(name) }
            }
        }
        var attrs = Packet(data:number(UInt32(14))+number(UInt32(42))+number(UInt32(55))+number(UInt32(0o100640))
            + number(UInt32(999))+number(UInt32(1704067200)))
        let (_,_,meta) = try attrs.attributes()
        precondition(meta.modified?.timeIntervalSince1970 == 1704067200 && meta.permissions == 0o640)
        precondition(meta.userID == 42 && meta.groupID == 55 && meta.created == nil && attrs.data.isEmpty)
        print("PASS SFTP v3 modification time, owner, group and permissions")
        let sftpDetails = FileDetails(Entry("reports",true),in:Location(provider:.sftp,account:"demo@fixture.invalid",path:"/work",sftpPort:2222))
        precondition(sftpDetails.origin.hasSuffix(":2222") && sftpDetails.path == "/work/reports")
        let cloud = Location(provider:.s3,path:"reports/",bucket:"sample")
        precondition(FileDetails(Entry("archive",true),in:cloud).path == "s3://sample/reports/archive/")
        precondition(FileDetails(Entry("info.txt",false),in:cloud).path == "s3://sample/reports/info.txt")
        let localDetails = FileDetails(Entry("data",false),in:source)
        precondition(localDetails.path == source.child("data"))
        print("PASS local, SFTP and S3 property paths")
        let batch = [Entry("a.csv",false),Entry("a copy.csv",false),Entry("b.pdf",false)]
        let existing = [Entry("a.csv",false),Entry("a copy 2.csv",false)]
        let renamed = CopyItem.plan(batch,existing:existing,keepBoth:true)
        precondition(renamed.map(\.target) == ["a copy 3.csv","a copy.csv","b.pdf"])
        precondition(CopyItem.plan(batch,existing:existing,keepBoth:false).count == 2)
        print("PASS local and SFTP mkdir, invalid paths, duplicate folders and batch conflict rules")
        let payload = Data((0..<90000).map { UInt8(truncatingIfNeeded:$0) })
        for (name,data) in [("café test.bin",payload),("empty",Data())] {
            try data.write(to:URL(fileURLWithPath:source.child(name)))
            let entry = try source.list().first { $0.name == name }!
            precondition(entry.metadata.modified != nil && entry.metadata.permissions != nil && entry.metadata.userID == getuid())
            try source.copy(entry,to:dest)
            rejects { try source.copy(entry,to:dest) }
            try source.copy(entry,to:dest,as:"renamed "+name)
            let result = try Data(contentsOf:URL(fileURLWithPath:dest.child("renamed "+name)))
            precondition(result == data)
            rejects { try source.copy(entry,to:dest,as:"../invalid") }
            try source.copy(entry,to:remote)
            rejects { try source.copy(entry,to:remote) }
            let uploaded = try remote.list().first { $0.name == name }!
            precondition(uploaded.metadata.modified != nil && uploaded.metadata.permissions != nil)
            try remote.copy(uploaded,to:back)
            let downloaded = try Data(contentsOf:URL(fileURLWithPath:back.child(name)))
            precondition(downloaded == data)
            let target = URL(fileURLWithPath:back.child(name))
            precondition(getxattr(target.path,"com.apple.quarantine",nil,0,0,XATTR_NOFOLLOW) > 0)
            if !data.isEmpty {
                rejects { try remote.copy(Entry(name,false,0),to:back,as:"oversized") }
                precondition(!fm.fileExists(atPath:back.child("oversized")))
            }
            let before = try back.list().first { $0.name == name }!.version!
            try Data("edited".utf8).write(to:target)
            rejects { try remote.copy(uploaded,to:back,replacing:before) }
            let current = LocalVersion(target.path)!
            rejects { try remote.copy(Entry(name,false,1000),to:back,replacing:current) }
            let saved = try Data(contentsOf:target)
            precondition(saved == Data("edited".utf8))
            try remote.copy(uploaded,to:back,replacing:current)
            let replaced = try Data(contentsOf:target)
            precondition(replaced == data)
        }
        print("PASS local and SFTP copies, no overwrite, multi-packet and empty round trips")
        rejects { try checkHost("-oBad") }
        rejects { try checkHost("a\nb") }
        precondition("project\nname\u{202e}".safeDisplay == "project\\u{000A}name\\u{202E}")
        precondition("my résumé".safeDisplay == "my résumé")
        rejects { try validateName("../unsafe") }
        try checkHost("user@dev-server")
        var short = Packet(data:Data([1]))
        rejects { _ = try short.uint() }
        print("PASS input validation and truncated packet handling")
        let bucket = Location(provider:.s3,path:"").entering("sample")
        let prefix = bucket.entering("a")
        precondition(prefix.parent() == bucket)
        print("PASS S3 prefix and folder parsing")
    }
}
