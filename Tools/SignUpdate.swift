import Foundation
import CryptoKit
import Security

// Only the maintainer runs this tool. Private key bytes never go to stdout or a build file.
func abortSigning(_ message:String) -> Never {
    FileHandle.standardError.write(Data((message+"\n").utf8))
    exit(1)
}
// A nil application list permits every program. An empty list permits none.
// Check every decrypt rule, including on legacy items, before asking for any secret.
func signingRules(_ access:SecAccess) -> [SecACL] {
    guard let rules = SecAccessCopyMatchingACLList(access,kSecACLAuthorizationDecrypt) as? [SecACL],
          !rules.isEmpty else { abortSigning("Cannot inspect the signing key permissions.") }
    return rules
}

func configureNew(_ access:SecAccess) {
    for rule in signingRules(access) {
        guard SecACLSetContents(rule,[] as CFArray,"Shurongo release signing" as CFString,.requirePassphase) == errSecSuccess else {
            abortSigning("Cannot require a Keychain password for signing.")
        }
    }
}

enum SigningIssue:String, CaseIterable {
    case unrestricted = "Select “Confirm before allowing access”."
    case preapproved = "Remove all apps from the allowed applications list with the minus button."
    case password = "Select “Ask for Keychain password”."
}

struct SigningRule {
    let rule:SecACL
    private(set) var apps:CFArray?
    private(set) var caption:CFString?
    private(set) var prompt = SecKeychainPromptSelector(rawValue:0)

    init(_ rule:SecACL) {
        self.rule = rule
        guard SecACLCopyContents(rule,&apps,&caption,&prompt) == errSecSuccess else {
            abortSigning("Cannot inspect the signing key access list.")
        }
    }
}

func policyIssues(_ access:SecAccess) -> Set<SigningIssue> {
    var issues = Set<SigningIssue>()
    for rule in signingRules(access) {
        let contents = SigningRule(rule)
        if let apps = contents.apps {
            if CFArrayGetCount(apps) != 0 { issues.insert(.preapproved) }
        } else {
            issues.insert(.unrestricted)
        }
        if !contents.prompt.contains(.requirePassphase) { issues.insert(.password) }
    }
    return issues
}

#if SIGNING_ACCESS_TOOL || SIGNING_POLICY_TEST
// Change only the prompt flag on an in-memory copy. Never grant an app access.
func preparePasswordPrompt(_ access:SecAccess) -> Bool {
    guard policyIssues(access) == [.password] else { return false }
    for rule in signingRules(access) {
        let current = SigningRule(rule)
        if current.prompt.contains(.requirePassphase) { continue }
        guard let apps = current.apps, CFArrayGetCount(apps) == 0,
              let caption = current.caption,
              SecACLSetContents(rule,apps,caption,current.prompt.union(.requirePassphase)) == errSecSuccess else {
            abortSigning("Cannot prepare the password prompt. No changes saved.")
        }
    }
    checkPolicy(access)
    return true
}
#endif
func checkPolicy(_ access:SecAccess) {
    let issues = policyIssues(access)
    guard issues.isEmpty else {
        let steps = SigningIssue.allCases.filter { issues.contains($0) }
            .map { "• " + $0.rawValue }.joined(separator:"\n")
        abortSigning("Open Keychain Access → login → local.shurongo.release-signing (Ed25519) → Access Control.\n\(steps)\nKeep the existing key. Save Changes, then rerun the check.")
    }
}
#if SIGNING_POLICY_TEST
// Build only in test.sh. No lookup, Keychain item or signing key is involved.
var fixture:SecAccess?
guard SecAccessCreate("Disposable" as CFString,[] as CFArray,&fixture) == errSecSuccess,
      let access = fixture else { abortSigning("Cannot create a test access list.") }
precondition(policyIssues(access).contains(.password))
configureNew(access)
precondition(policyIssues(access).isEmpty)
let rule = signingRules(access)[0]
var app:SecTrustedApplication?
guard SecTrustedApplicationCreateFromPath("/usr/bin/true",&app) == errSecSuccess,
      let trusted = app else { abortSigning("Cannot create a test application reference.") }
precondition(SecACLSetContents(rule,[trusted] as CFArray,"Disposable" as CFString,.requirePassphase) == errSecSuccess)
precondition(policyIssues(access) == [.preapproved])
precondition(SecACLSetContents(rule,[trusted] as CFArray,"Disposable" as CFString,SecKeychainPromptSelector(rawValue:0)) == errSecSuccess)
precondition(policyIssues(access) == [.preapproved,.password])
precondition(!preparePasswordPrompt(access))
precondition(policyIssues(access) == [.preapproved,.password])
precondition(SecACLSetContents(rule,nil,"Disposable" as CFString,.requirePassphase) == errSecSuccess)
precondition(policyIssues(access) == [.unrestricted])
precondition(!preparePasswordPrompt(access))
let extra = SecKeychainPromptSelector(rawValue:0x0010)
precondition(SecACLSetContents(rule,[] as CFArray,"Disposable" as CFString,extra) == errSecSuccess)
precondition(preparePasswordPrompt(access))
precondition(policyIssues(access).isEmpty)
let saved = SigningRule(rule)
precondition(saved.prompt == extra.union(.requirePassphase) && saved.caption as String? == "Disposable")
precondition(!preparePasswordPrompt(access))
print("PASS signing policy rejects missing password confirmation, trusted executables and unrestricted applications")
#else
let args = CommandLine.arguments
let query:[String:Any] = [
    kSecClass as String:kSecClassGenericPassword,
    kSecAttrService as String:"local.shurongo.release-signing",
    kSecAttrAccount as String:"Ed25519"
]
var result:CFTypeRef?
#if SIGNING_ACCESS_TOOL
// The helper has no code to create, read or replace key material.
guard args.count == 2, ["check-access","require-password"].contains(args[1]) else {
    abortSigning("Expected check-access or require-password.")
}
let lookup = query.merging([kSecReturnRef as String:true,kSecMatchLimit as String:kSecMatchLimitAll] as [String:Any]) { _,b in b }
let status = SecItemCopyMatching(lookup as CFDictionary,&result)
guard status == errSecSuccess, let items = result as? [SecKeychainItem], !items.isEmpty else {
    abortSigning("Release signing key unavailable. Check the publishing Mac and login Keychain (status \(status)).")
}
guard items.count == 1 else {
    abortSigning("Multiple matching signing items found. Review the keychains before continuing. No changes saved.")
}
let item = items[0]
var access:SecAccess?
guard SecKeychainItemCopyAccess(item,&access) == errSecSuccess, let access else {
    abortSigning("Cannot inspect the existing signing key permissions.")
}
if args[1] == "require-password" {
    var chain:SecKeychain?
    var path = [CChar](repeating:0,count:Int(PATH_MAX)+1)
    var length = UInt32(PATH_MAX)
    let login = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Keychains/login.keychain").path
    guard SecKeychainItemCopyKeychain(item,&chain) == errSecSuccess, let chain,
          SecKeychainGetPath(chain,&length,&path) == errSecSuccess,
          [login,login+"-db"].contains(String(cString:path)) else {
        abortSigning("The signing item could not be confirmed in your login keychain. No changes saved.")
    }
    if preparePasswordPrompt(access) {
        let saved = SecKeychainItemSetAccess(item,access)
        guard saved == errSecSuccess else {
            abortSigning("Keychain did not save the password requirement (status \(saved)).")
        }
    }
    checkPolicy(access)
} else {
    checkPolicy(access)
    print("PASS signing key requires a password and has no preapproved applications")
}
#else
guard args.count >= 2,["check-access","public","initialize","sign"].contains(args[1]) else { abortSigning("Expected check-access, public, initialize or sign") }
let status = SecItemCopyMatching(query.merging([kSecReturnRef as String:true]) { _,b in b } as CFDictionary,&result)
let key:Curve25519.Signing.PrivateKey
if status == errSecItemNotFound && args[1] == "initialize" {
    key = Curve25519.Signing.PrivateKey()
    var item = query
    item[kSecValueData as String] = key.rawRepresentation
    var access:SecAccess?
    guard SecAccessCreate("Shurongo release signing" as CFString,[] as CFArray,&access) == errSecSuccess,
          let access else { abortSigning("Couldn’t configure signing key access.") }
    configureNew(access)
    checkPolicy(access)
    item[kSecAttrAccess as String] = access
    guard SecItemAdd(item as CFDictionary,nil) == errSecSuccess else { abortSigning("Couldn’t store the update key in Keychain.") }
} else {
    guard status == errSecSuccess,let item = result else { abortSigning("Release signing key unavailable. Check the publishing Mac and login Keychain.") }
    var access:SecAccess?
    guard SecKeychainItemCopyAccess(item as! SecKeychainItem,&access) == errSecSuccess,let access else {
        abortSigning("Cannot inspect the existing signing key permissions.")
    }
    checkPolicy(access)
    if args[1] == "check-access" {
        print("PASS signing key requires a password and has no preapproved applications")
        exit(0)
    }
    // Read the exact item whose permissions were checked, not a second service lookup.
    var count:UInt32 = 0, buffer:UnsafeMutableRawPointer?
    guard SecKeychainItemCopyContent(item as! SecKeychainItem,nil,nil,&count,&buffer) == errSecSuccess,
          let buffer else { abortSigning("Keychain access to the signing key was declined or unavailable.") }
    defer { SecKeychainItemFreeContent(nil,buffer) }
    key = try Curve25519.Signing.PrivateKey(rawRepresentation:Data(bytes:buffer,count:Int(count)))
}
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
#endif
#endif
