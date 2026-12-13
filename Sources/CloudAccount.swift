import Foundation
import CryptoKit
import Security

struct FirebaseConfig {
    let project:String
    let apiKey:String
    let clientID:String
    var scheme:String { clientID.components(separatedBy:".").reversed().joined(separator:".") }

    static var bundled:Self? {
        guard let info = Bundle.main.infoDictionary,let project = info["ShurongoProject"] as? String,
              let apiKey = info["ShurongoFirebaseKey"] as? String,let client = info["GIDClientID"] as? String else { return nil }
        return Self(project:project,apiKey:apiKey,clientID:client)
    }
}

private func form(_ fields:[String:String]) -> String {
    let allowed = CharacterSet(charactersIn:"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    return fields.sorted { $0.key < $1.key }.map {
        $0.key+"="+($0.value.addingPercentEncoding(withAllowedCharacters:allowed) ?? "")
    }.joined(separator:"&")
}

struct GoogleFlow {
    let config:FirebaseConfig
    var chooseAccount = false
    private let verifier = random()
    private let state = random()
    private static func random() -> String {
        SymmetricKey(size:.bits256).withUnsafeBytes { base64(Data($0)) }
    }
    private static func base64(_ data:Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"+",with:"-")
            .replacingOccurrences(of:"/",with:"_").replacingOccurrences(of:"=",with:"")
    }
    private var redirect:String { config.scheme+":/oauthredirect" }
    var authorization:URL {
        let challenge = Self.base64(Data(SHA256.hash(data:Data(verifier.utf8))))
        var fields = ["client_id":config.clientID,"redirect_uri":redirect,"response_type":"code",
                      "scope":"openid email","state":state,"code_challenge":challenge,
                      "code_challenge_method":"S256"]
        if chooseAccount { fields["prompt"] = "select_account" }
        let request = form(fields)
        return URL(string:"https://accounts.google.com/o/oauth2/v2/auth?"+request)!
    }
    func exchange(_ url:URL) throws -> Data {
        let failed = Failure("Google sign-in did not complete. Try again.")
        guard let parts = URLComponents(url:url,resolvingAgainstBaseURL:false),
            parts.scheme == config.scheme,parts.host == nil,parts.path == "/oauthredirect",
            parts.fragment == nil,let params = parts.queryItems else { throw failed }
        let states = params.filter { $0.name == "state" }, codes = params.filter { $0.name == "code" }
        guard states.count == 1,states.first?.value == state,codes.count == 1,
              let code = codes.first?.value,!code.isEmpty,!params.contains(where:{ $0.name == "error" }) else { throw failed }
        return Data(form(["code":code,"client_id":config.clientID,"redirect_uri":redirect,
                          "grant_type":"authorization_code","code_verifier":verifier]).utf8)
    }
}

struct CloudSession {
    let uid:String
    let email:String
    let verified:Bool
    let idToken:String
    let refresh:String
}

struct CloudBackup {
    let encrypted:Data
    let revision:String
    var displayTime:String {
        let date = (try? Date(revision,strategy:.iso8601.time(includingFractionalSeconds:true))) ?? (try? Date(revision,strategy:.iso8601))
        return date?.formatted(date:.abbreviated,time:.shortened) ?? revision
    }
}

// Never follow a redirect with a password, authorization code or bearer token.
private final class AccountTransport:NSObject,URLSessionTaskDelegate {
    static let session:URLSession = {
        let options = URLSessionConfiguration.ephemeral
        options.httpCookieStorage = nil
        options.urlCredentialStorage = nil
        options.urlCache = nil
        options.timeoutIntervalForRequest = 25
        options.timeoutIntervalForResource = 45
        return URLSession(configuration:options,delegate:AccountTransport(),delegateQueue:nil)
    }()
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

struct FirebaseAPI {
    typealias Transport = (URLRequest) async throws -> (Data,Int)
    let config:FirebaseConfig
    private let transport:Transport
    init(_ config:FirebaseConfig,transport:Transport? = nil) {
        self.config = config
        self.transport = transport ?? { request in
            let (data,response) = try await AccountTransport.session.data(for:request)
            return (data,(response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }
    private let invalid = Failure("The account service returned an unexpected response.")
    private func request(_ url:String,method:String = "POST",json:[String:Any]? = nil,
                         body:Data? = nil,bearer:String? = nil,allowMissing:Bool = false) async throws -> [String:Any] {
        guard let url = URL(string:url) else { throw invalid }
        var req = URLRequest(url:url)
        req.httpMethod = method
        if let json {
            req.httpBody = try JSONSerialization.data(withJSONObject:json)
            req.setValue("application/json",forHTTPHeaderField:"Content-Type")
        } else if let body {
            req.httpBody = body
            req.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type")
        }
        req.setValue("local.shurongo.workspace",forHTTPHeaderField:"X-Ios-Bundle-Identifier")
        if let bearer { req.setValue("Bearer "+bearer,forHTTPHeaderField:"Authorization") }
        let result:(Data,Int)
        do { result = try await transport(req) } catch { throw Failure("Couldn’t reach Google. Check your network and try again.") }
        try Task.checkCancellation()
        let (data,status) = result
        let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
        if status == 404 && allowMissing { return [:] }
        guard (200..<300).contains(status) else {
            let reason = (object?["error"] as? [String:Any])?["message"] as? String ?? ""
            if status == 429 || reason.hasPrefix("TOO_MANY_ATTEMPTS") { throw Failure("Too many attempts. Wait a few minutes before trying again.") }
            if status == 409 || status == 412 || (status == 400 && bearer != nil) { throw Failure("The backup may have changed. Refresh before trying again.") }
            if status == 403 { throw Failure("Access denied. Check email verification, Firebase providers and the database rules.") }
            if status == 401 || ["TOKEN_EXPIRED","USER_DISABLED","INVALID_ID_TOKEN","INVALID_REFRESH_TOKEN","INVALID_GRANT_TYPE"].contains(reason) {
                throw Failure("Please sign out and sign in again.")
            }
            if reason.hasPrefix("WEAK_PASSWORD") || reason.hasPrefix("PASSWORD_DOES_NOT_MEET_REQUIREMENTS") {
                throw Failure("Choose a longer password with a mix of letters, numbers and symbols.")
            }
            if reason == "OPERATION_NOT_ALLOWED" || reason == "CONFIGURATION_NOT_FOUND" {
                throw Failure("This sign-in provider hasn’t been enabled in Firebase.")
            }
            if reason == "EMAIL_EXISTS" { throw Failure("Couldn’t create this account. Try signing in or resetting your password.") }
            if status >= 500 { throw Failure("Google’s service is unavailable. Try again later.") }
            throw Failure(bearer == nil ? "Couldn’t authenticate. Check the sign-in method and credentials." : "Couldn’t access the online backup. Check the Firebase setup.")
        }
        guard let object else { throw invalid }
        return object
    }
    private func auth(_ operation:String,_ json:[String:Any]) async throws -> [String:Any] {
        try await request("https://identitytoolkit.googleapis.com/v1/accounts:"+operation+"?key="+config.apiKey,json:json)
    }
    private func identify(_ response:[String:Any]) async throws -> CloudSession {
        guard response["needConfirmation"] as? Bool != true,let id = response["idToken"] as? String,!id.isEmpty,
              let refresh = response["refreshToken"] as? String,!refresh.isEmpty else { throw invalid }
        let account = try await auth("lookup",["idToken":id])
        guard let users = account["users"] as? [[String:Any]],users.count == 1,
              let uid = users[0]["localId"] as? String,let email = users[0]["email"] as? String,!email.isEmpty,
              uid.range(of:#"^[a-zA-Z0-9_-]{1,128}\z"#,options:.regularExpression) != nil else { throw invalid }
        return CloudSession(uid:uid,email:email,verified:users[0]["emailVerified"] as? Bool == true,idToken:id,refresh:refresh)
    }
    func login(_ email:String,password:String,create:Bool) async throws -> CloudSession {
        let result = try await auth(create ? "signUp" : "signInWithPassword",
                                    ["email":email,"password":password,"returnSecureToken":true])
        return try await identify(result)
    }
    func google(_ flow:GoogleFlow,callback:URL) async throws -> CloudSession {
        let google = try await request("https://oauth2.googleapis.com/token",body:flow.exchange(callback))
        guard let token = google["id_token"] as? String,!token.isEmpty else { throw invalid }
        let result = try await auth("signInWithIdp",["postBody":form(["id_token":token,"providerId":"google.com"]),
            "requestUri":"https://"+config.project+".firebaseapp.com/__/auth/handler","returnSecureToken":true])
        return try await identify(result)
    }
    func renew(_ refresh:String) async throws -> CloudSession {
        let data = Data(form(["grant_type":"refresh_token","refresh_token":refresh]).utf8)
        let result = try await request("https://securetoken.googleapis.com/v1/token?key="+config.apiKey,body:data)
        guard let id = result["id_token"] as? String,let next = result["refresh_token"] as? String else { throw invalid }
        return try await identify(["idToken":id,"refreshToken":next])
    }
    func verify(_ session:CloudSession) async throws {
        _ = try await auth("sendOobCode",["requestType":"VERIFY_EMAIL","idToken":session.idToken])
    }
    func reset(_ email:String) async throws {
        _ = try await auth("sendOobCode",["requestType":"PASSWORD_RESET","email":email])
    }
    private func document(_ session:CloudSession) throws -> String {
        guard session.verified else { throw Failure("Verify your email to use cloud backups.") }
        return "https://firestore.googleapis.com/v1/projects/"+config.project+"/databases/(default)/documents/shurongoBackups/"+session.uid
    }
    func download(_ session:CloudSession) async throws -> CloudBackup? {
        let result = try await request(document(session),method:"GET",bearer:session.idToken,allowMissing:true)
        if result.isEmpty { return nil }
        guard let fields = result["fields"] as? [String:[String:String]],let value = fields["encrypted"]?["bytesValue"],
              let data = Data(base64Encoded:value),data.count <= ConnectionBackup.maxBytes,
              let revision = result["updateTime"] as? String,!revision.isEmpty else { throw invalid }
        return CloudBackup(encrypted:data,revision:revision)
    }
    func upload(_ data:Data,session:CloudSession,replacing:CloudBackup?) async throws {
        let precondition = replacing.map { form(["currentDocument.updateTime":$0.revision]) } ?? "currentDocument.exists=false"
        let url = try document(session)+"?"+precondition
        _ = try await request(url,method:"PATCH",json:["fields":["encrypted":["bytesValue":data.base64EncodedString()]]],bearer:session.idToken)
    }
    func delete(_ backup:CloudBackup,session:CloudSession) async throws {
        let url = try document(session)+"?"+form(["currentDocument.updateTime":backup.revision])
        _ = try await request(url,method:"DELETE",bearer:session.idToken)
    }
}

// Only the refresh token belongs in Keychain. Preferences store an opt-in flag.
struct RememberedLogin {
    private let account:String
    init(_ config:FirebaseConfig) { account = config.project+"."+config.clientID }
    private var flag:String { "restoreLogin."+account }
    var enabled:Bool { UserDefaults.standard.bool(forKey:flag) }
    private var query:[String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.shurongo.workspace.firebase",
         kSecAttrAccount as String:account]
    }
    func read() throws -> String {
        var request = query
        request[kSecReturnData as String] = true
        var data:CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&data)
        guard status == errSecSuccess,let bytes = data as? Data,let value = String(data:bytes,encoding:.utf8),!value.isEmpty else {
            if status == errSecItemNotFound { UserDefaults.standard.removeObject(forKey:flag) }
            throw Failure("Couldn’t restore sign-in. Unlock your login Keychain or sign in again.")
        }
        return value
    }
    func save(_ token:String) throws {
        let value = [kSecValueData as String:Data(token.utf8)]
        var request = query.merging(value) { _,new in new }
        request[kSecAttrLabel as String] = "Shurongo account"
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query as CFDictionary,value as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure("Keychain couldn’t save your sign-in. This session ends when you quit.") }
        UserDefaults.standard.set(true,forKey:flag)
    }
    func remove() throws {
        UserDefaults.standard.removeObject(forKey:flag)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw Failure("Automatic sign-in is off. Unlock Keychain and remove the Shurongo account item in Keychain Access.")
        }
    }
}
