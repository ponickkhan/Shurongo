import Foundation
import CryptoKit

@main struct UpdateSmoke {
    @MainActor static func main() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let file = Data("test".utf8)
        let version = ReleaseVersion("v1.0.0")!
        let proof = Data("v1.0.0\n".utf8) + Data(SHA256.hash(data:file))
        let signature = try key.signature(for:proof)
        let pub = key.publicKey.rawRepresentation
        try ReleaseProof.verify(file,signature:signature,key:pub,version:version)
        for (bytes,tag) in [(file,"v2.0.0"),(Data(),"v1.0.0")] {
            do { try ReleaseProof.verify(bytes,signature:signature,key:pub,version:ReleaseVersion(tag)!); fatalError() }
            catch is UpgradeError {}
        }
        let metadata = Data(#"{"casks":[{"tap":"ponickkhan/tap","token":"shurongo","version":"1.0.0"}]}"#.utf8)
        precondition(ReleaseProof.caskMatches(metadata,version:version))
        precondition(!ReleaseProof.caskMatches(metadata,version:ReleaseVersion("v1.0.1")!))
        let runner = UpgradeProcess()
        let output = try runner.run("/usr/bin/printf",["%s","verified"],failure:"test")
        precondition(output == Data("verified".utf8))
        runner.cancel()
        do { try runner.run("/usr/bin/true",[],failure:"test"); fatalError() } catch is CancellationError {}
        print("PASS signed package verification, tamper and replay rejection, cask version checks and cancellation")
        let suite = "shurongo.tests."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let installed = ReleaseVersion("v0.1.0-beta.1")!
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        let app = temp.appendingPathComponent("Example.app")
        let cask = temp.appendingPathComponent("Caskroom/shurongo/0.1.0-beta.1")
        let bin = temp.appendingPathComponent("bin")
        for directory in [app,cask,bin] { try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true) }
        try FileManager.default.createSymbolicLink(at:bin.appendingPathComponent("brew"),withDestinationURL:URL(fileURLWithPath:"/usr/bin/true"))
        precondition(!BrewUpdate.linked(app:app,version:installed,root:temp))
        try FileManager.default.createSymbolicLink(at:cask.appendingPathComponent("Shurongo.app"),withDestinationURL:app)
        precondition(BrewUpdate.linked(app:app,version:installed,root:temp))
        precondition(!BrewUpdate.linked(app:bin,version:installed,root:temp))
        precondition(!BrewUpdate.linked(app:app,version:ReleaseVersion("v0.1.0-beta.2")!,root:temp))
        print("PASS Homebrew handoff only for matching installed cask, bundle and version")
        func item(_ tag:String,_ beta:Bool,draft:Bool = false,state:String = "uploaded") -> [String:Any] {
            ["tag_name":tag,"draft":draft,"prerelease":beta,"html_url":"https://example.invalid",
             "assets":[["name":"Shurongo-"+tag.dropFirst()+"-macOS-universal.zip","state":state]]]
        }
        for bad in ["v1.0.0-beta.0","v1.0.0-beta.2/other","v1.1","v1.02.3","v0.1.0\n","v1.0.0-rc.1"] {
            precondition(ReleaseVersion(bad) == nil)
        }
        let feed = try JSONSerialization.data(withJSONObject:[
            item("v0.1.0-beta.10",true),item("v0.1.0-beta.2",true),item("v0.0.9",false),
            item("v9.0.0",false,draft:true),item("v3.0.0",false,state:"new"),item("v2.0.0",true)])
        let next = try ReleaseVersion.newest(in:feed,after:installed)
        precondition(next?.page.absoluteString == "https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.10")
        let stable = ReleaseVersion("v0.1.0")!
        precondition(stable > next!)
        let newer = try JSONSerialization.data(withJSONObject:[item("v0.2.0-beta.1",true),item("v0.1.1",false)])
        let choice = try ReleaseVersion.newest(in:newer,after:stable)
        precondition(choice?.tag == "v0.1.1")
        let current = try ReleaseVersion.newest(in:feed,after:stable)
        precondition(current == nil)
        var count = 0
        let now = Date()
        let center = UpdateCenter(defaults:defaults,installed:installed) { count += 1; return feed }
        await center.check(now:now)
        await center.check(now:now.addingTimeInterval(86000))
        precondition(count == 1 && center.notice == next)
        center.skip()
        precondition(center.notice == nil && center.latest == next)
        let reopened = UpdateCenter(defaults:defaults,installed:installed) { count += 1; return newer }
        precondition(reopened.notice == nil && reopened.latest == next)
        await reopened.check(now:now.addingTimeInterval(86400))
        precondition(count == 2 && reopened.notice?.tag == "v0.2.0-beta.1")
        reopened.automatic = false
        let offline = UpdateCenter(defaults:defaults,installed:installed) { count += 1; throw URLError(.notConnectedToInternet) }
        await offline.check(now:now.addingTimeInterval(172800))
        precondition(count == 2)
        await offline.check(manual:true)
        precondition(count == 3 && offline.failed && offline.notice == reopened.notice && !offline.checking)
        print("PASS updates, beta ordering, stable channel, fixed GitHub URL, daily checks, skip, opt-out and offline recovery")
    }
}
