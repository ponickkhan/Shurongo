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
