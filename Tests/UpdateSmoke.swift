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
        let staleCask = Data(#"{"casks":[{"tap":"ponickkhan/tap","token":"shurongo","version":"0.9.0"}]}"#.utf8)
        var refreshed = false
        try ReleaseProof.requireCask(version,info:{ metadata },refresh:{ fatalError("Unnecessary refresh") })
        try ReleaseProof.requireCask(version,info:{ refreshed ? metadata : staleCask },refresh:{
            refreshed = true
            throw URLError(.cannotConnectToHost)
        })
        precondition(refreshed)
        do {
            try ReleaseProof.requireCask(version,info:{ staleCask },refresh:{})
            fatalError("Stale cask accepted")
        } catch is UpgradeError {}
        do {
            try ReleaseProof.requireCask(version,info:{ staleCask },refresh:{ throw CancellationError() })
            fatalError("Cancellation ignored")
        } catch is CancellationError {}
        print("PASS current Homebrew cask avoids refresh, partial refresh recovery, stale version rejection and cancellation")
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
        let zipped = temp.appendingPathComponent("update.zip")
        try file.write(to:zipped)
        let sha = SHA256.hash(data:file).map { String(format:"%02x",$0) }.joined()
        func caskInfo(_ digest:String) throws -> Data {
            try JSONSerialization.data(withJSONObject:["casks":[["version":"1.0.0","tap":"ponickkhan/tap",
                "token":"shurongo","url":ReleaseProof.archiveURL(version).absoluteString,"sha256":digest]]])
        }
        let copy = try ReleaseProof.verifiedArchive(zipped,signature:signature,key:pub,version:version,cask:caskInfo(sha))
        precondition(copy == file)
        do {
            _ = try ReleaseProof.verifiedArchive(zipped,signature:signature,key:pub,version:version,cask:caskInfo("different"))
            fatalError("Wrong cask hash accepted")
        } catch is UpgradeError {}
        try Data("replaced".utf8).write(to:zipped)
        do {
            _ = try ReleaseProof.verifiedArchive(zipped,signature:signature,key:pub,version:version)
            fatalError("Staged ZIP replacement accepted")
        } catch is UpgradeError {}
        let fed = try UpgradeProcess().run("/bin/cat",[],input:copy,failure:"stdin failed")
        precondition(fed == file)
        print("PASS signed Homebrew ZIP, checksum, stage replacement rejection and verified installer input")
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
        let beta9 = ReleaseVersion("v0.1.0-beta.9")!
        let patch = ReleaseVersion("v0.1.1-beta.9")!
        let patchFeed = try JSONSerialization.data(withJSONObject:[item(patch.tag,true),item(beta9.tag,true)])
        let availablePatch = try ReleaseVersion.newest(in:patchFeed,after:beta9)
        precondition(availablePatch == patch && patch.label.contains("Beta 9.1"))
        let ten = ReleaseVersion("v0.1.1-beta.10")!
        precondition(patch < ten)
        let tenFeed = try JSONSerialization.data(withJSONObject:[item(patch.tag,true),item(ten.tag,true)])
        let offered = try ReleaseVersion.newest(in:tenFeed,after:patch)
        precondition(offered == ten && ten.label == "0.1.1 Beta 10")
        let twelve = ReleaseVersion("v0.1.1-beta.12")!
        let twelveFeed = try JSONSerialization.data(withJSONObject:[item(ten.tag,true),item(twelve.tag,true)])
        let upgrade = try ReleaseVersion.newest(in:twelveFeed,after:ten)
        precondition(upgrade == twelve && twelve.label == "0.1.1 Beta 12")
        let same = try ReleaseVersion.newest(in:twelveFeed,after:twelve)
        precondition(same == nil)
        let releaseNotes = try String(contentsOfFile:"BETA.md",encoding:.utf8)
        let highlights = ReleaseVersion.highlights(releaseNotes)
        precondition(!highlights.isEmpty && highlights.joined().contains("Agents"))
        print("PASS Beta 10 discovers Beta 12 directly and Beta 12 does not offer itself")
        print("PASS Beta 9.1 recognizes the Beta 10 fixture without contacting GitHub")
        print("PASS Beta 9 discovers the Beta 9.1 security update")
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
        func caskFixture(_ number:String) -> Data {
            Data("cask \"shurongo\" do\n  version \"\(number)\"\nend\n".utf8)
        }
        precondition(ReleaseRequest.newerCask(caskFixture("0.1.1-beta.9"),after:beta9) == patch)
        precondition(ReleaseRequest.newerCask(caskFixture("0.1.1-beta.12"),after:ten) == twelve)
        let available = caskFixture("0.1.0-beta.6")
        precondition(ReleaseRequest.newerCask(available,after:stable) == nil)
        precondition(ReleaseRequest.newerCask(caskFixture("0.1.0-beta.5"),after:installedBeta) == nil)
        precondition(ReleaseRequest.newerCask(caskFixture("0.1.0-beta.6/other"),after:installedBeta) == nil)
        precondition(ReleaseRequest.newerCask(caskFixture("0.1.0-beta.6\"\n  version \"2.0.0"),after:installedBeta) == nil)
        let sample = Date(timeIntervalSince1970:100)
        for code in [403,429] {
            let response = HTTPURLResponse(url:ReleaseRequest.api,statusCode:code,httpVersion:nil,
                headerFields:["X-RateLimit-Remaining":"0","Retry-After":"45"])!
            do { try ReleaseRequest.validate(response,now:sample); fatalError("Limit ignored") }
            catch UpdateCheckError.rateLimited(let date) { precondition(date == sample.addingTimeInterval(45)) }
        }
        let denied = HTTPURLResponse(url:ReleaseRequest.api,statusCode:403,httpVersion:nil,headerFields:nil)!
        do { try ReleaseRequest.validate(denied); fatalError("HTTP denial ignored") }
        catch UpdateCheckError.status(let code) { precondition(code == 403) }
        var urls:[URL] = []
        let fallback = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            urls.append(url)
            if url == ReleaseRequest.api { throw UpdateCheckError.rateLimited(nil) }
            return available
        }
        await fallback.check(manual:true)
        precondition(urls == [ReleaseRequest.api,ReleaseRequest.tap] && fallback.latest?.tag == "v0.1.0-beta.6" && !fallback.failed)
        let stale = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            if url == ReleaseRequest.api { throw URLError(.cannotFindHost) }
            return caskFixture("0.1.0-beta.5")
        }
        await stale.check(manual:true)
        precondition(stale.failure?.contains("api.github.com") == true && stale.latest == fallback.latest)
        let invalid = UpdateCenter(defaults:defaults,installed:installedBeta) { _ in Data("<html>Blocked</html>".utf8) }
        await invalid.check(manual:true)
        precondition(invalid.failure?.contains("release list") == true)
        let valid = UpdateCenter(defaults:defaults,installed:installedBeta) { url in
            precondition(url == ReleaseRequest.api)
            return Data("[]".utf8)
        }
        await valid.check(manual:true)
        precondition(!valid.failed && valid.latest == nil)
        var record = item("v0.1.0-beta.7",true)
        record["body"] = "# Release\nIntro\n## What’s new\n- Use **Update Now**.\n- Visit [Help](https://example.invalid).\n## Install\nOther text"
        record["assets"] = [["name":"Shurongo-0.1.0-beta.7-macOS-universal.zip","state":"uploaded","size":1073741824]]
        let news = try JSONSerialization.data(withJSONObject:[record,item("v0.1.0-beta.6",true)])
        let promptSuite = "updates.prompt."+UUID().uuidString
        let preferences = UserDefaults(suiteName:promptSuite)!
        defer { preferences.removePersistentDomain(forName:promptSuite) }
        let prompt = UpdateCenter(defaults:preferences,installed:installedBeta) { _ in news }
        await prompt.check(now:now)
        precondition(prompt.latest?.notes == ["Use Update Now.","Visit Help."] && prompt.latest?.archiveBytes == 1073741824)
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
        print("PASS GitHub rate limits, denied requests, invalid feed, DNS errors, fallback version and stale cask")
        print("PASS updates, beta ordering, stable channel, fixed GitHub URL, daily checks, skip, opt-out and offline recovery")
    }
}
