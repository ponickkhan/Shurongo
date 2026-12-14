import Foundation
import Security

struct VaultError:LocalizedError {
    let status:OSStatus
    var errorDescription:String? {
        let message:String
        switch status {
        case errSecUserCanceled: message = "Keychain access was cancelled. Retry when you’re ready."
        case errSecItemNotFound: message = "These keys are missing from this Mac’s Keychain. Enter your S3 keys again."
        case errSecAuthFailed: message = "Keychain didn’t grant access. Unlock your login keychain and retry. If macOS asks, approve access only for a trusted copy of Shurongo."
        case errSecInteractionNotAllowed,errSecInteractionRequired:
            message = "macOS couldn’t ask for permission. Unlock your Mac and login keychain, then retry with Shurongo in front."
        case errSecNotAvailable: message = "Keychain is unavailable. Open Keychain Access and check your login keychain."
        case errSecDecode: message = "The saved S3 keys couldn’t be decoded. Enter your credentials again."
        case errSecMissingEntitlement: message = "macOS blocked this build’s Keychain access. Check the app’s signing configuration."
        default: message = "macOS couldn’t complete the Keychain request. Retry or use credentials for this session."
        }
        return message+" (Keychain \(status))"
    }
}

// The ad hoc build uses the same macOS file-based Keychain as previous releases.
// Access follows that keychain's lock state and ACLs. Data Protection accessibility
// classes do not apply here. Keep service/account stable for all CRUD operations.
enum MacKeychain {
    static func query(service:String,account:String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecUseDataProtectionKeychain as String:false,
         kSecAttrService as String:"local.shurongo.workspace."+service,
         kSecAttrAccount as String:account]
    }
}

struct S3BindingError:LocalizedError {
    var errorDescription:String? {
        "These keys can’t be verified for this server. Check the address and enter your keys again."
    }
}

enum VaultKeychain {
    private struct Record:Codable {
        let version:Int
        let connection:UUID
        let provider:Provider
        let endpoint:String
        let access:String
        let secret:String
        let token:String
    }
    private static func query(_ id:UUID) -> [String:Any] {
        MacKeychain.query(service:"s3",account:id.uuidString)
    }
    static func encode(_ keys:SessionKeys,id:UUID,for location:Location) throws -> Data {
        try keys.validate()
        guard location.provider == .s3 else { throw S3BindingError() }
        let endpoint = location.endpoint ?? ""
        try S3Client.validateEndpoint(endpoint)
        return try JSONEncoder().encode(Record(version:1,connection:id,provider:.s3,endpoint:endpoint,
                                              access:keys.access,secret:keys.secret,token:keys.token))
    }
    static func save(_ keys:SessionKeys,id:UUID,for location:Location) throws {
        let data = try encode(keys,id:id,for:location)
        var request = query(id)
        request[kSecValueData as String] = data
        request[kSecAttrLabel as String] = "Shurongo • Amazon S3"
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(id) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw VaultError(status:status) }
    }
    static func read(_ id:UUID,for location:Location) throws -> SessionKeys {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&result)
        return try decode(status:status,data:result as? Data,id:id,for:location)
    }
    static func decode(status:OSStatus,data:Data?,id:UUID,for location:Location) throws -> SessionKeys {
        guard status == errSecSuccess else { throw VaultError(status:status) }
        guard let data else { throw VaultError(status:errSecDecode) }
        // Legacy arrays have no trusted destination. Never infer one from editable preferences.
        let decoder = JSONDecoder()
        guard let record = try? decoder.decode(Record.self,from:data) else {
            if let legacy = try? decoder.decode([String].self,from:data),legacy.count == 3,
               !legacy[0].isEmpty,!legacy[1].isEmpty { throw S3BindingError() }
            throw VaultError(status:errSecDecode)
        }
        let endpoint = location.endpoint ?? ""
        guard record.version == 1,record.connection == id,record.provider == .s3,
              location.provider == .s3,record.endpoint.utf8.elementsEqual(endpoint.utf8)
        else { throw S3BindingError() }
        try S3Client.validateEndpoint(endpoint)
        let keys = SessionKeys(access:record.access,secret:record.secret,token:record.token)
        guard (try? keys.validate()) != nil else { throw VaultError(status:errSecDecode) }
        return keys
    }
    static func remove(_ id:UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("Couldn’t remove the saved keys. The connection was kept.") }
    }
}

// Distinct service and endpoint binding prevent credential reuse after an address change.
enum SFTPKeychain {
    private static func query(_ id:UUID) -> [String:Any] {
        MacKeychain.query(service:"sftp",account:id.uuidString)
    }
    static func save(_ password:String,id:UUID,host:Host) throws {
        try FileLogin.validatePassword(password)
        let data = try JSONEncoder().encode([host.endpointID,password])
        var request = query(id)
        request[kSecValueData as String] = data
        request[kSecAttrLabel as String] = "Shurongo • SFTP"
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(id) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure("Couldn’t save the SFTP password. Unlock Keychain or turn off Remember password.") }
    }
    // A host may have been removed or edited while the pane was connecting.
    // A successful retry must not recreate a removed item or rebind another account.
    static func replace(_ password:String,id:UUID,host:Host) throws {
        try FileLogin.validatePassword(password)
        _ = try read(id,host:host)
        let data = try JSONEncoder().encode([host.endpointID,password])
        let status = SecItemUpdate(query(id) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        guard status == errSecSuccess else { throw Failure("Couldn’t update the saved SFTP password.") }
    }
    static func read(_ id:UUID,host:Host) throws -> String {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result:CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&result)
        guard status == errSecSuccess else { throw Failure("Couldn’t read the SFTP password.") }
        return try decode(result as? Data,host:host)
    }
    static func decode(_ data:Data?,host:Host) throws -> String {
        guard let data,let values = try? JSONDecoder().decode([String].self,from:data),
              values.count == 2,values[0] == host.endpointID else { throw Failure("Enter the password for this SFTP account.") }
        try FileLogin.validatePassword(values[1])
        return values[1]
    }
    static func remove(_ id:UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("Couldn’t remove the saved SFTP password. Unlock Keychain and try again.") }
    }
}
