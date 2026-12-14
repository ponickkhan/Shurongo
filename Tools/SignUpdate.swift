import Foundation
import CryptoKit
import Security

// Only the maintainer runs this tool. Private key bytes never go to stdout or a build file.
func abortSigning(_ message:String) -> Never {
    FileHandle.standardError.write(Data((message+"\n").utf8))
    exit(1)
}
let args = CommandLine.arguments
guard args.count >= 2 else { abortSigning("Expected public, initialize or sign") }
let query:[String:Any] = [
    kSecClass as String:kSecClassGenericPassword,
    kSecAttrService as String:"local.shurongo.release-signing",
    kSecAttrAccount as String:"Ed25519"
]
var result:CFTypeRef?
let status = SecItemCopyMatching(query.merging([kSecReturnData as String:true]) { _,b in b } as CFDictionary,&result)
let key:Curve25519.Signing.PrivateKey
if status == errSecItemNotFound && args[1] == "initialize" {
    key = Curve25519.Signing.PrivateKey()
    var item = query
    item[kSecValueData as String] = key.rawRepresentation
    // File-based macOS Keychain. No application gets implicit access to a new key.
    var access:SecAccess?
    guard SecAccessCreate("Shurongo release signing" as CFString,[] as CFArray,&access) == errSecSuccess,
          let access else { abortSigning("Couldn’t configure signing key access.") }
    item[kSecAttrAccess as String] = access
    guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { abortSigning("Couldn’t store the update key in Keychain.") }
} else if status == errSecSuccess,let data = result as? Data {
    key = try Curve25519.Signing.PrivateKey(rawRepresentation:data)
} else { abortSigning("Release signing key unavailable. Use the original publishing Mac and unlock Keychain.") }
let pub = key.publicKey.rawRepresentation.base64EncodedString()
switch args[1] {
case "initialize","public": print(pub)
case "sign":
    guard args.count == 5,args[4] == pub else { abortSigning("The embedded update key and signing key differ.") }
    let zip = URL(fileURLWithPath:args[3])
    let proof = Data((args[2]+"\n").utf8) + Data(SHA256.hash(data:try Data(contentsOf:zip)))
    let signature = try key.signature(for:proof)
    guard key.publicKey.isValidSignature(signature,for:proof) else { abortSigning("Signature check failed.") }
    try signature.write(to:zip.appendingPathExtension("sig"),options:.atomic)
default: abortSigning("Unknown signing operation")
}
