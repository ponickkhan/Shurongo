import Foundation
import CryptoKit

private func mustFail(_ work:() throws -> Void) {
    do { try work(); fatalError("Unexpected success") } catch {}
}

@main struct AccountSmoke {
    @MainActor static func main() async throws {
        let suite = "account.test."+UUID().uuidString
        let store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        let host = Host(name:"Build",address:"dev@fixture.invalid",port:"2201",group:"Engineering",favorite:true,
            keyPath:"private-key-path",identityID:UUID(),forwarding:Forward(listen:"9999",destination:"private-network",port:"80"),terminalFolder:"private-path")
        let l = Location(provider:.sftp,account:"dev@fixture.invalid",path:"/srv",sftpPort:22,identityID:UUID(),passwordLogin:true)
        let files = [
            SavedConnection(name:"Files",location:l,localFolder:"private-folder",hasPassword:true),
            SavedConnection(name:"Reports",location:Location(provider:.s3,account:"private-profile",path:"daily/",bucket:"example-bucket",region:"us-west-2"),hasKeys:true),
            SavedConnection(name:"private-custom",location:Location(provider:.s3,path:"",endpoint:"https://example.invalid"))
        ]
        let h = try JSONEncoder().encode([host])
        try store.set(JSONEncoder().encode(files),forKey:"vault.connections.v1")
        store.set(h,forKey:"savedHosts.v1")
        store.set("private-history",forKey:"log")
        let snapshot = try ConnectionBackup.capture(store)
        let plain = String(decoding:try JSONEncoder().encode(snapshot),as:UTF8.self)
        precondition(snapshot.records.count == 3 && !plain.contains("private-") && !plain.contains("identityID") && !plain.contains("hasKeys"))
        let key = "backup "+UUID().uuidString
        let encrypted = try snapshot.encrypt(key,owner:"first")
        precondition(encrypted.range(of:Data("fixture.invalid".utf8)) == nil)
        let second = try snapshot.encrypt(key,owner:"first")
        precondition(second != encrypted)
        var edited = encrypted
        edited[edited.count-1] ^= 1
        mustFail { _ = try ConnectionBackup.decrypt(edited,key,owner:"first") }
        mustFail { _ = try ConnectionBackup.decrypt(encrypted,"wrong",owner:"first") }
        mustFail { _ = try ConnectionBackup.decrypt(encrypted,key,owner:"second") }
        mustFail { _ = try ConnectionBackup.decrypt(Data(),"") }
        mustFail { _ = try snapshot.encrypt("short") }
        let opened = try ConnectionBackup.decrypt(encrypted,key,owner:"first")
        let same = try opened.merge(store)
        precondition(same == 0 && store.data(forKey:"savedHosts.v1") == h)
        store.removePersistentDomain(forName:suite)
        let added = try opened.merge(store),again = try opened.merge(store)
        precondition(added == 3 && again == 0)
        let restored = try JSONDecoder().decode([Host].self,from:store.data(forKey:"savedHosts.v1")!)[0]
        precondition(restored.favorite && restored.group == host.group && restored.keyPath == nil && restored.id != host.id && restored.forwarding == nil)
        let restoredFiles = try JSONDecoder().decode([SavedConnection].self,from:store.data(forKey:"vault.connections.v1")!)
        precondition(restoredFiles[0].hasPassword == nil && restoredFiles[0].location.passwordLogin == true && !restoredFiles[1].hasKeys)
        store.set(Data([255]),forKey:"savedHosts.v1")
        mustFail { _ = try opened.merge(store) }
        precondition(store.data(forKey:"savedHosts.v1") == Data([255]))
        print("PASS encrypted backup, tampering, wrong password, user binding, secret exclusions and additive restore")

        store.removePersistentDomain(forName:suite)
        var source = host
        source.environment = .production
        let target = ProjectLink.ssh(source)
        let folder = ProjectFolder(side:.right,location:l,target:.file(files[0]))!
        var extra = folder
        extra.id = UUID()
        extra.path = "/other"
        let project = Project(name:"Build",terminals:[.ssh(target),.local(path:"/private-start",studio:true)],
                              splits:[.init(first:0,second:1)],stacked:true,selected:0,focused:1,folders:[folder,extra])
        try ProjectStore(defaults:store).save(project)
        let portable = try ConnectionBackup.capture(store)
        let json = String(decoding:try JSONEncoder().encode(portable),as:UTF8.self)
        precondition(!json.contains("private-") && !json.contains(source.id.uuidString) && !json.contains(target.fingerprint.base64EncodedString()))
        let layouts = try ConnectionBackup.decrypt(portable.encrypt(key),key)
        store.removePersistentDomain(forName:suite)
        let skipped = try layouts.merge(store,includeProjects:false)
        precondition(skipped == 0)
        try store.set(JSONEncoder().encode([source]),forKey:"savedHosts.v1")
        let imported = try layouts.merge(store)
        let repeated = try layouts.merge(store)
        let saved = ProjectStore(defaults:store).projects[0]
        precondition(imported == 1 && repeated == 0 && saved.id != project.id && saved.focused == 1 && saved.stacked)
        precondition(saved.folders.count == 2 && saved.folders[0].id != folder.id && saved.folders[1].path == "/other")
        precondition(saved.folders.allSatisfy { $0.side == .right })
        precondition(saved.links.allSatisfy { $0.fingerprint.isEmpty } && saved.terminals.first?.environment == .production)
        store.removeObject(forKey:ProjectStore.key)
        let proposed = layouts.layouts[0].links[0].id
        mustFail { _ = try layouts.merge(store,replacements:[proposed:.file(files[0])]) }
        _ = try layouts.merge(store,replacements:[proposed:target])
        let mapped = ProjectStore(defaults:store).projects[0]
        precondition(mapped.links[0] == target && mapped.links[1].fingerprint.isEmpty)
        print("PASS project-only encrypted backup, local path redaction, explicit mapping and duplicate restore")
        let config = FirebaseConfig(project:"sample-project",apiKey:"fixture",clientID:"123-example.apps.googleusercontent.com")
        let flow = GoogleFlow(config:config)
        let items = URLComponents(url:flow.authorization,resolvingAgainstBaseURL:false)!.queryItems!
        func field(_ name:String) -> String { items.first { $0.name == name }!.value! }
        precondition(field("scope") == "openid email" && field("code_challenge_method") == "S256")
        precondition(!items.contains { $0.name == "prompt" || $0.name == "max_age" })
        let picker = GoogleFlow(config:config,chooseAccount:true)
        let options = URLComponents(url:picker.authorization,resolvingAgainstBaseURL:false)!.queryItems!
        precondition(options.filter { $0.name == "prompt" }.map(\.value) == ["select_account"])
        precondition(options.contains { $0.name == "code_challenge" && $0.value != field("code_challenge") })
        print("PASS Google authorization omits forced prompts by default and supports explicit account selection")
        let callback = URL(string:field("redirect_uri")+"?code=example&state="+field("state"))!
        let body = String(decoding:try flow.exchange(callback),as:UTF8.self)
        let verifier = URLComponents(string:"https://example.invalid/?"+body)!.queryItems!.first { $0.name == "code_verifier" }!.value!
        let digest = Data(SHA256.hash(data:Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
        precondition(digest == field("code_challenge") && !body.contains("secret"))
        mustFail { _ = try GoogleFlow(config:config).exchange(callback) }
        mustFail { _ = try flow.exchange(URL(string:callback.absoluteString+"&code=duplicate")!) }
        mustFail { _ = try flow.exchange(URL(string:"https://example.invalid/?code=x&state="+field("state"))!) }
        print("PASS Google PKCE, restrictive scope, state binding and duplicate callback rejection")

        var calls = [String]()
        let api = FirebaseAPI(config) { request in
            let url = request.url!
            precondition(url.scheme == "https" && !url.absoluteString.contains("example-password"))
            let path = url.path
            calls.append(path)
            var reply:[String:Any] = [:]
            switch path {
            case "/token": reply = ["id_token":"example.google"]
            case "/v1/accounts:signInWithIdp","/v1/accounts:signUp","/v1/accounts:signInWithPassword":
                reply = ["idToken":"sample-id","refreshToken":"sample-refresh"]
            case "/v1/token": reply = ["id_token":"sample-id","refresh_token":"sample-refresh-2"]
            case "/v1/accounts:lookup":
                reply = ["users":[["localId":"first","email":"example@fixture.invalid","emailVerified":true]]]
            case "/v1/accounts:sendOobCode": break
            case "/v1/projects/sample-project/databases/(default)/documents/shurongoBackups/first":
                precondition(request.value(forHTTPHeaderField:"Authorization") == "Bearer sample-id")
                if request.httpMethod == "GET" {
                    reply = ["fields":["encrypted":["bytesValue":encrypted.base64EncodedString()]],"updateTime":"fixture"]
                } else {
                    precondition(url.query == "currentDocument.updateTime=fixture" || url.query == "currentDocument.exists=false")
                    if request.httpMethod == "PATCH" { precondition(request.httpBody!.range(of:Data("fixture.invalid".utf8)) == nil) }
                }
            default: fatalError("Unrecognized account request")
            }
            return (try JSONSerialization.data(withJSONObject:reply),200)
        }
        let user = try await api.google(flow,callback:callback)
        _ = try await api.login(user.email,password:"example-password",create:true)
        _ = try await api.login(user.email,password:"example-password",create:false)
        try await api.verify(user)
        try await api.reset(user.email)
        let refreshed = try await api.renew(user.refresh)
        precondition(refreshed.refresh == "sample-refresh-2" && refreshed.verified)
        let pending = CloudSession(uid:"unknown",email:"",verified:false,idToken:"",refresh:"")
        let count = calls.count
        do { _ = try await api.download(pending); fatalError() } catch {}
        precondition(count == calls.count)
        let backup = try await api.download(user)!
        precondition(backup.encrypted == encrypted)
        try await api.upload(encrypted,session:user,replacing:nil)
        try await api.upload(encrypted,session:user,replacing:backup)
        try await api.delete(backup,session:user)
        let denied = FirebaseAPI(config) { _ in (Data(#"{"error":{"message":"private-server-output"}}"#.utf8),403) }
        do { _ = try await denied.download(user); fatalError() }
        catch { precondition(!error.localizedDescription.contains("private-server-output")) }
        print("PASS simulated Firebase Google and email sessions, reset, verification, refresh, access checks and conditional backup writes")
    }
}
