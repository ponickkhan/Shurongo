import Foundation
import CryptoKit

@main struct UpdateSmoke {
    // Exercise the same extraction, signature checks, atomic replacement and
    // rollback as the installed helper. Only the final launch is simulated.
    @MainActor static func installFixture(_ root:URL,_ key:Curve25519.Signing.PrivateKey) async throws {
        let fm = FileManager.default
        let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
        let old = ReleaseVersion("v0.1.1-beta.12")!
        let new = ReleaseVersion("v0.1.1-beta.13")!
        let app = root.appendingPathComponent("Applications/Shurongo.app")
        let link = root.appendingPathComponent("Caskroom/shurongo/0.1.1-beta.12/Shurongo.app")
        let candidate = root.appendingPathComponent("candidate/Shurongo.app")
        let runner = UpgradeProcess()
        for (bundle,version) in [(app,old),(candidate,new)] {
            let contents = bundle.appendingPathComponent("Contents")
            let bin = contents.appendingPathComponent("MacOS/Shurongo")
            try fm.createDirectory(at:bin.deletingLastPathComponent(),withIntermediateDirectories:true)
            let info = ["CFBundleIdentifier":"local.shurongo.workspace","CFBundleExecutable":"Shurongo",
                        "CFBundlePackageType":"APPL","ShurongoReleaseTag":version.tag,"ShurongoUpdateKey":publicKey]
            try PropertyListEncoder().encode(info).write(to:contents.appendingPathComponent("Info.plist"))
            try fm.copyItem(at:Bundle.main.executableURL!,to:bin)
            try runner.run("/usr/bin/codesign",["--force","--sign","-",bundle.path],failure:"fixture sign")
        }
        try fm.createDirectory(at:link.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.createSymbolicLink(at:link,withDestinationURL:app)
        let zip = root.appendingPathComponent("fixture.zip")
        try runner.run("/usr/bin/ditto",["-c","-k","--keepParent",candidate.path,zip.path],failure:"fixture zip")
        let bytes = try Data(contentsOf:zip)
        let proof = Data((new.tag+"\n").utf8)+Data(SHA256.hash(data:bytes))
        let signature = try key.signature(for:proof)
        let folder = app.deletingLastPathComponent().appendingPathComponent(".shurongo-update-"+UUID().uuidString)
        func stage(_ data:Data)throws {
            try fm.createDirectory(at:folder,withIntermediateDirectories:false)
            try data.write(to:folder.appendingPathComponent("update.zip"))
        }
        let lock = try UpdateHandoff.hold(app)
        precondition(UpdateHandoff.replacing(app))
        precondition(!UpdateHandoff.replacing(candidate))
        try stage(bytes+Data([1]))
        do {
            try await SignedAppUpdate.install(app:app,folder:folder,current:old,target:new,key:publicKey,signature:signature) {
                fatalError("Tampered update launched")
            }
            fatalError("Tampered update accepted")
        } catch is UpgradeError {}
        try ReleaseProof.validate(app,version:old,key:publicKey)
        try stage(bytes)
        var opened = 0
        do {
            try await SignedAppUpdate.install(app:app,folder:folder,current:old,target:new,key:publicKey,signature:signature) {
                try ReleaseProof.validate(app,version:new,key:publicKey)
                precondition(!UpdateHandoff.replacing(app))
                opened += 1
                throw URLError(.cannotOpenFile)
            }
            fatalError("Expected a launch failure")
        } catch let error as URLError where error.code == .cannotOpenFile {}
        precondition(opened == 1 && UpdateHandoff.replacing(app))
        try lock.close()
        precondition(!UpdateHandoff.replacing(app))
        print("PASS restart lock follows the outgoing bundle and releases after rollback")
        try ReleaseProof.validate(app,version:old,key:publicKey)
        try stage(bytes)
        try await SignedAppUpdate.install(app:app,folder:folder,current:old,target:new,key:publicKey,signature:signature) {
            try ReleaseProof.validate(app,version:new,key:publicKey)
            opened += 1
        }
        precondition(opened == 2 && !fm.fileExists(atPath:folder.path))
        let destination = try fm.destinationOfSymbolicLink(atPath:link.path)
        precondition(destination == app.path)
        try ReleaseProof.validate(link,version:new,key:publicKey)
        print("PASS signed app replacement through a Homebrew-style link, preserved receipt, tamper rejection and rollback on failed launch")
    }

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
        let runner = UpgradeProcess()
        let output = try runner.run("/usr/bin/printf",["%s","verified"],failure:"test")
        precondition(output == Data("verified".utf8))
        runner.cancel()
        do { try runner.run("/usr/bin/true",[],failure:"test"); fatalError() } catch is CancellationError {}
        print("PASS signed package verification, tamper and replay rejection and cancellation")
        let suite = "shurongo.tests."+UUID().uuidString
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let installed = ReleaseVersion("v0.1.0-beta.1")!
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:temp) }
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:true)
        try await installFixture(temp,key)
        let zipped = temp.appendingPathComponent("update.zip")
        try file.write(to:zipped)
        let copy = try ReleaseProof.verifiedArchive(zipped,signature:signature,key:pub,version:version)
        precondition(copy == file)
        try Data("replaced".utf8).write(to:zipped)
        do {
            _ = try ReleaseProof.verifiedArchive(zipped,signature:signature,key:pub,version:version)
            fatalError("Staged ZIP replacement accepted")
        } catch is UpgradeError {}
        let fed = try UpgradeProcess().run("/bin/cat",[],input:copy,failure:"stdin failed")
        precondition(fed == file)
        func item(_ tag:String) -> [String:Any] { ["tag":tag,"notes":"Release notes"] }
        func manifest(_ items:[[String:Any]]) throws ->Data {
            try JSONSerialization.data(withJSONObject:["schema":1,"releases":items])
        }
        let beta9 = ReleaseVersion("v0.1.0-beta.9")!
        let patch = ReleaseVersion("v0.1.1-beta.9")!
        let patchFeed = try manifest([item(patch.tag)])
        let availablePatch = try ReleaseVersion.newest(in:patchFeed,after:beta9)
        precondition(availablePatch == patch && patch.label.contains("Beta 9.1"))
        let ten = ReleaseVersion("v0.1.1-beta.10")!
        precondition(patch < ten)
        let tenFeed = try manifest([item(ten.tag)])
        let offered = try ReleaseVersion.newest(in:tenFeed,after:patch)
        precondition(offered == ten && ten.label == "0.1.1 Beta 10")
        let twelve = ReleaseVersion("v0.1.1-beta.12")!
        let twelveFeed = try manifest([item(twelve.tag)])
        let upgrade = try ReleaseVersion.newest(in:twelveFeed,after:ten)
        precondition(upgrade == twelve && twelve.label == "0.1.1 Beta 12")
        let same = try ReleaseVersion.newest(in:twelveFeed,after:twelve)
        precondition(same == nil)
        let releaseNotes = try String(contentsOfFile:"BETA.md",encoding:.utf8)
        let highlights = ReleaseVersion.highlights(releaseNotes)
        // The website feed contains just the What’s new section, without its heading.
        let sections = releaseNotes.components(separatedBy:"## What’s new")
        precondition(sections.count == 2)
        let feedNotes = sections[1].components(separatedBy:"\n## ")[0]
        precondition(!highlights.isEmpty && highlights == ReleaseVersion.highlights(feedNotes))
        let example = "# Beta\n## What’s new\n- **Agents** checks\n- Signed updates\n## Install\n- Download"
        precondition(ReleaseVersion.highlights(example) == ["Agents checks", "Signed updates"])
        print("PASS Beta 10 discovers Beta 12 directly and Beta 12 does not offer itself")
        print("PASS Beta 9.1 recognizes the Beta 10 fixture without contacting GitHub")
        print("PASS Beta 9 discovers the Beta 9.1 security update")
        for bad in ["v1.0.0-beta.0","v1.0.0-beta.2/other","v1.1","v1.02.3","v0.1.0\n","v1.0.0-rc.1"] {
            precondition(ReleaseVersion(bad) == nil)
        }
        let feed = try manifest([item("v0.1.0-beta.10"),item("v0.0.9")])
        let next = try ReleaseVersion.newest(in:feed,after:installed)
        precondition(next?.page.absoluteString == "https://github.com/ponickkhan/Shurongo/releases/tag/v0.1.0-beta.10")
        let stable = ReleaseVersion("v0.1.0")!
        precondition(stable > next!)
        let newer = try manifest([item("v0.2.0-beta.1"),item("v0.1.1")])
        let choice = try ReleaseVersion.newest(in:newer,after:stable)
        precondition(choice?.tag == "v0.1.1")
        let current = try ReleaseVersion.newest(in:feed,after:stable)
        precondition(current == nil)
        var count = 0
        let now = Date()
        let center = UpdateCenter(defaults:defaults,installed:installed) { _ in count += 1; return feed }
        await center.check(now:now)
        await center.check(now:now.addingTimeInterval(86000))
        precondition(count == 1 && center.notice == next)
        center.skip()
        precondition(center.notice == nil && center.latest == next)
        let reopened = UpdateCenter(defaults:defaults,installed:installed) { _ in count += 1; return newer }
        precondition(reopened.notice == nil && reopened.latest == next)
        await reopened.check(now:now.addingTimeInterval(86400))
        precondition(count == 2 && reopened.notice?.tag == "v0.2.0-beta.1")
        reopened.automatic = false
        let offline = UpdateCenter(defaults:defaults,installed:installed) { _ in count += 1; throw URLError(.notConnectedToInternet) }
        await offline.check(now:now.addingTimeInterval(172800))
        precondition(count == 2)
        await offline.check(manual:true)
        precondition(count == 3 && offline.failed && offline.notice == reopened.notice && !offline.checking)
        precondition(offline.failure?.contains("offline") == true)
        let installedBeta = ReleaseVersion("v0.1.0-beta.5")!
        for invalid in [try manifest([]),try manifest([item("v1.0.0"),item("v2.0.0")]),
                        try manifest([item("v1.0.0-beta.1/other")]),Data(repeating:32,count:ReleaseRequest.limit+1),
                        Data(#"{"schema":2,"releases":[{"tag":"v1.0.0","notes":""}]}"#.utf8),
                        Data(#"{"schema":1,"releases":[{"tag":"v1.0.0","notes":"","bytes":-1}]}"#.utf8)] {
            do { _ = try ReleaseVersion.newest(in:invalid,after:installed); fatalError("Invalid feed accepted") }
            catch UpdateCheckError.invalidFeed {}
        }
        var untrusted = item("v1.0.0")
        untrusted["url"] = "https://example.invalid/other.zip"
        let fixed = try ReleaseVersion.newest(in:manifest([untrusted]),after:installed)!
        precondition(ReleaseProof.archiveURL(fixed).absoluteString == "https://github.com/ponickkhan/Shurongo/releases/download/v1.0.0/Shurongo-1.0.0-macOS-universal.zip")
        let sample = Date(timeIntervalSince1970:100)
        for code in [403,429] {
            let response = HTTPURLResponse(url:ReleaseRequest.feed,statusCode:code,httpVersion:nil,
                headerFields:["Retry-After":"45"])!
            do { try ReleaseRequest.validate(response,now:sample); fatalError("Limit ignored") }
            catch UpdateCheckError.rateLimited(let date) { precondition(date == sample.addingTimeInterval(45)) }
        }
        let denied = HTTPURLResponse(url:ReleaseRequest.feed,statusCode:403,httpVersion:nil,headerFields:nil)!
        do { try ReleaseRequest.validate(denied); fatalError("HTTP denial ignored") }
        catch UpdateCheckError.status(let code) { precondition(code == 403) }
        var urls:[URL] = []
        defaults.set(installedBeta.tag,forKey:"updates.retryBuild")
        defaults.set(now.addingTimeInterval(5000),forKey:"updates.retryAt")
        let check = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            urls.append(url)
            return twelveFeed
        }
        check.automatic = true
        await check.check(now:now)
        precondition(urls.map(\.absoluteString) == ["https://ponickkhan.github.io/Shurongo/updates.json"])
        precondition(check.latest == twelve && !check.failed)
        let failed = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            urls.append(url)
            throw URLError(.cannotFindHost)
        }
        await failed.check(manual:true)
        precondition(urls == [ReleaseRequest.feed,ReleaseRequest.feed] && failed.latest == twelve && failed.failed)
        let invalid = UpdateCenter(defaults:defaults,installed:installedBeta) { _ in Data("<html>Blocked</html>".utf8) }
        await invalid.check(manual:true)
        precondition(invalid.failure?.contains("release list") == true)
        let valid = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            precondition(url == ReleaseRequest.feed)
            return try manifest([item(installedBeta.tag)])
        }
        await valid.check(manual:true)
        precondition(!valid.failed && valid.latest == nil)
        var record = item("v0.1.0-beta.7")
        record["notes"] = "# Release\nIntro\n## What’s new\n- Use **Update Now**.\n- Visit [Help](https://example.invalid).\n## Install\nOther text"
        record["bytes"] = 33554432
        let news = try manifest([record])
        let promptSuite = "updates.prompt."+UUID().uuidString
        let preferences = UserDefaults(suiteName:promptSuite)!
        defer { preferences.removePersistentDomain(forName:promptSuite) }
        let prompt = UpdateCenter(defaults:preferences,installed:installedBeta) { _ in news }
        await prompt.check(now:now)
        precondition(prompt.latest?.notes == ["Use Update Now.","Visit Help."] && prompt.latest?.archiveBytes == 33554432)
        precondition(prompt.claimPrompt(now:now) && !prompt.claimPrompt(now:now))
        prompt.remind(now:now)
        let relaunch = UpdateCenter(defaults:preferences,installed:installedBeta) { _ in news }
        precondition(relaunch.latest?.notes == prompt.latest?.notes && !relaunch.claimPrompt(now:now.addingTimeInterval(86399)))
        precondition(relaunch.claimPrompt(now:now.addingTimeInterval(86400)))
        relaunch.skip()
        await relaunch.check(manual:true,now:now)
        precondition(!relaunch.claimPrompt(now:now) && relaunch.latest != nil && relaunch.notice == nil)
        let later = UpdateCenter(defaults:preferences,installed:installedBeta) { _ in feed }
        later.automatic = false
        await later.check(manual:true,now:now)
        precondition(!later.claimPrompt(now:now))
        later.automatic = true
        precondition(later.claimPrompt(now:now) && later.latest == next)
        print("PASS single update prompt, notes and size cache, next-day reminder, per-version skip and manual checks")
        var calls = 0
        let retrySuite = "updates.retry."+UUID().uuidString
        let retryDefaults = UserDefaults(suiteName:retrySuite)!
        defer { retryDefaults.removePersistentDomain(forName:retrySuite) }
        let broken:ReleaseRequest.Fetch = { _ in calls += 1; throw URLError(.notConnectedToInternet) }
        let first = UpdateCenter(defaults:retryDefaults,installed:installedBeta,fetch:broken)
        await first.check(now:now)
        precondition(first.retryAt == now.addingTimeInterval(300))
        let retry = UpdateCenter(defaults:retryDefaults,installed:installedBeta,fetch:broken)
        await retry.check(now:now.addingTimeInterval(299))
        precondition(calls == 1 && retry.failed && !retry.claimPrompt(now:now))
        await retry.check(now:now.addingTimeInterval(300))
        precondition(calls == 2 && retry.retryAt == now.addingTimeInterval(1200))
        await retry.check(now:now.addingTimeInterval(1200))
        precondition(calls == 3 && retry.retryAt == now.addingTimeInterval(4800))
        let limited = UpdateCenter(defaults:retryDefaults,installed:installedBeta) { _ in
            throw UpdateCheckError.rateLimited(now.addingTimeInterval(9000))
        }
        await limited.check(manual:true,now:now)
        precondition(limited.retryAt == now.addingTimeInterval(9000))
        let recovery = UpdateCenter(defaults:retryDefaults,installed:installedBeta) { _ in news }
        await recovery.check(manual:true,now:now)
        precondition(recovery.retryAt == nil && recovery.claimPrompt(now:now))
        print("PASS failed check retry schedule persists across launches, respects rate limits and clears after recovery")
        print("PASS static manifest only, old API backoff ignored, channel checks, invalid feed, fixed download origin and offline cache")
        print("PASS updates, beta ordering, stable channel, fixed GitHub URL, daily checks, skip, opt-out and offline recovery")
    }
}
