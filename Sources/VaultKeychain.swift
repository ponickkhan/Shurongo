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

enum VaultKeychain {
    private static func query(_ id:UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.shurongo.workspace.s3",
         kSecAttrAccount as String:id.uuidString]
    }
    static func save(_ keys:SessionKeys, id:UUID) throws {
        try keys.validate()
        let data = try JSONEncoder().encode([keys.access,keys.secret,keys.token])
        var request = query(id)
        request[kSecValueData as String] = data
        request[kSecAttrLabel as String] = "Shurongo • Amazon S3"
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(id) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw VaultError(status:status) }
    }
    static func read(_ id:UUID) throws -> SessionKeys {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary,&result)
        return try decode(status:status,data:result as? Data)
    }
    static func decode(status:OSStatus,data:Data?) throws -> SessionKeys {
        guard status == errSecSuccess else { throw VaultError(status:status) }
        guard let data,let values = try? JSONDecoder().decode([String].self,from:data),
              values.count == 3 else { throw VaultError(status:errSecDecode) }
        let keys = SessionKeys(access:values[0],secret:values[1],token:values[2])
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
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.shurongo.workspace.sftp",
         kSecAttrAccount as String:id.uuidString]
    }
    static func save(_ password:String,id:UUID,host:Host) throws {
        try FileLogin.validatePassword(password)
        let data = try JSONEncoder().encode([host.endpointID,password])
        var request = query(id)
        request[kSecValueData as String] = data
        request[kSecAttrLabel as String] = "Shurongo • SFTP"
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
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
