import Foundation
import Security

// The pilot has its own anonymous login. Never call AccountStore, reuse the
// backup token or send the report's local receipt with the Firestore document.
@MainActor final class FirebaseUsage {
    struct Login: Codable { let uid, refresh: String }
    enum Problem: Error { case rejected, storage }
    typealias Transport = (URLRequest) async throws -> (Data, Int)
    private let project, apiKey: String
    private let defaults: UserDefaults
    private let send: Transport
    private let load: (String) throws -> Login?
    private let save: (String,Login?) throws -> Void

    static var bundled: FirebaseUsage? {
        guard let info = Bundle.main.infoDictionary, info["ShurongoFirebaseUsage"] as? Bool == true,
              let project = info["ShurongoProject"] as? String,
              let key = info["ShurongoFirebaseKey"] as? String,
              key.range(of:#"^[a-zA-Z0-9_-]{39}$"#,options:.regularExpression) != nil,
              project.range(of:#"^[a-z][a-z0-9-]{4,28}[a-z0-9]$"#,options:.regularExpression) != nil else { return nil }
        return FirebaseUsage(project:project,apiKey:key)
    }

    // Persisted as the consent destination. Actual writes use the commit API.
    var destination: URL {
        URL(string:"https://firestore.googleapis.com/v1/projects/"+project+"/databases/(default)/documents/shurongoPilotV1")!
    }

    init(project:String,apiKey:String,defaults:UserDefaults = .standard,
         send:@escaping Transport = FirebaseUsage.perform,
         load:@escaping (String)throws -> Login? = FirebaseUsage.loadKey,
         save:@escaping (String,Login?)throws -> Void = FirebaseUsage.saveKey) {
        self.defaults = defaults
        self.project = project
        self.apiKey = apiKey
        self.send = send
        self.load = load
        self.save = save
    }

    // Each present milestone stores the SAME UTC join day. Single-field count
    // queries can then restrict numerator and denominator to mature cohorts.
    static func fields(_ r:UsageReport) -> [String:[String:String]] {
        let value = ["integerValue":String(r.joined)]
        var fields = ["joined":value]
        for (name,reached) in [("connected",r.connected),("triedAgents",r.triedAgents),
            ("agentResult",r.agentResult),("both",r.connected && r.triedAgents),
            ("day7",r.day7),("day30",r.day30),("week7",r.week7),("week30",r.week30)] where reached {
            fields[name] = value
        }
        return fields
    }

    private func account(_ receipt:UUID) -> String { project+"."+receipt.uuidString }

    func forget(_ receipt:UUID) throws {
        let key = account(receipt)
        defaults.removeObject(forKey:"pilot.issued."+key)
        try save(key,nil)
    }

    func submit(_ report:UsageReport) async throws -> Bool {
        let key = account(report.receipt)
        let login = try load(key)
        // A restored consent record without its Keychain item must not
        // silently create a second participant.
        if login == nil && defaults.bool(forKey:"pilot.issued."+key) { throw Problem.storage }
        let endpoint = login == nil ? "https://identitytoolkit.googleapis.com/v1/accounts:signUp" :
            "https://securetoken.googleapis.com/v1/token"
        var auth = URLRequest(url:URL(string:endpoint+"?key="+apiKey)!,timeoutInterval:15)
        auth.httpMethod = "POST"
        auth.setValue("local.shurongo.workspace",forHTTPHeaderField:"X-Ios-Bundle-Identifier")
        if let login {
            let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            guard let escaped = login.refresh.addingPercentEncoding(withAllowedCharacters:allowed) else { throw Problem.rejected }
            auth.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
            auth.httpBody = Data(("grant_type=refresh_token&refresh_token="+escaped).utf8)
        } else {
            auth.setValue("application/json",forHTTPHeaderField:"Content-Type")
            auth.httpBody = try JSONSerialization.data(withJSONObject:["returnSecureToken":true])
        }
        try Task.checkCancellation()
        let (data,code) = try await send(auth)
        try Task.checkCancellation()
        guard code == 200, let fields = try JSONSerialization.jsonObject(with:data) as? [String:Any],
              let uid = fields[login == nil ? "localId" : "user_id"] as? String,
              uid.range(of:#"^[a-zA-Z0-9_-]{1,128}\z"#,options:.regularExpression) != nil,
              login == nil || login?.uid == uid,
              let token = fields[login == nil ? "idToken" : "id_token"] as? String, !token.isEmpty,
              let refresh = fields[login == nil ? "refreshToken" : "refresh_token"] as? String, !refresh.isEmpty
        else { throw Problem.rejected }
        // Save before writing so a lost response cannot create another enrollment.
        if refresh != login?.refresh { try save(key,Login(uid:uid,refresh:refresh)) }
        defaults.set(true,forKey:"pilot.issued."+key)
        let parent = "projects/"+project+"/databases/(default)/documents"
        var write = URLRequest(url:URL(string:"https://firestore.googleapis.com/v1/"+parent+":commit")!,timeoutInterval:15)
        write.httpMethod = "POST"
        write.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        write.setValue("application/json",forHTTPHeaderField:"Content-Type")
        let document:[String:Any] = ["name":parent+"/shurongoPilotV1/"+uid, "fields":Self.fields(report)]
        write.httpBody = try JSONSerialization.data(withJSONObject:["writes":[["update":document]]])
        try Task.checkCancellation()
        let (response,status) = try await send(write)
        guard status == 200, let ack = try JSONSerialization.jsonObject(with:response) as? [String:Any],
              let writes = ack["writeResults"] as? [[String:Any]], writes.count == 1 else { throw Problem.rejected }
        return true
    }

    private nonisolated static func perform(_ request:URLRequest) async throws -> (Data,Int) {
        let session = Usage.privateSession()
        defer { session.invalidateAndCancel() }
        var outbound = request
        outbound.setValue("Shurongo-Usage/1",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await session.data(for:outbound)
        return (data,(response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private nonisolated static func query(_ account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String:false,
         kSecAttrService as String:"local.shurongo.workspace.pilot",
         kSecAttrAccount as String:account]
    }

    private nonisolated static func loadKey(_ account:String) throws -> Login? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var result:CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data else { throw Problem.storage }
        return try JSONDecoder().decode(Login.self,from:data)
    }

    private nonisolated static func saveKey(_ account:String,_ login:Login?) throws {
        let target = query(account)
        guard let login else {
            let status = SecItemDelete(target as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw Problem.storage }
            return
        }
        let data = [kSecValueData as String:try JSONEncoder().encode(login)]
        var request = target.merging(data) { _,new in new }
        request[kSecAttrLabel as String] = "Shurongo · Anonymous pilot"
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(target as CFDictionary,data as CFDictionary)
        }
        guard status == errSecSuccess else { throw Problem.storage }
    }
}
