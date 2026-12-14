import Foundation
import CryptoKit

// This tool takes only a trusted PUBLIC key. No Keychain access or app launch.
func fail(_ reason:String) -> Never {
    FileHandle.standardError.write(Data((reason+"\n").utf8))
    exit(1)
}
let args = CommandLine.arguments
guard args.count == 4 else { fail("Usage: swift Tools/VerifyUpdate.swift TAG ZIP TRUSTED_BASE64_PUBLIC_KEY") }
let archive = URL(fileURLWithPath:args[2])
guard let bytes = Data(base64Encoded:args[3]),
      let key = try? Curve25519.Signing.PublicKey(rawRepresentation:bytes) else { fail("Invalid publisher public key.") }
guard let zip = try? Data(contentsOf:archive,options:.mappedIfSafe),
      let signature = try? Data(contentsOf:archive.appendingPathExtension("sig")),signature.count == 64 else {
    fail("Expected the ZIP and its adjacent .zip.sig file.")
}
let proof = Data((args[1]+"\n").utf8) + Data(SHA256.hash(data:zip))
guard key.isValidSignature(signature,for:proof) else { fail("Signature mismatch. Stop installation.") }
print("Verified \(args[1]) with publisher key SHA-256 \(SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined())")
