import Foundation

@main struct UsageSmoke {
    @MainActor static func main() async throws {
        let name = "shurongo.test.usage."+UUID().uuidString
        let prefs = UserDefaults(suiteName:name)!
        defer { prefs.removePersistentDomain(forName:name) }
        let url = "https://collector.example.test/v1/usage"
        let start = Date(timeIntervalSince1970: 20000 * 86400)
        func at(_ day:Int) -> Date { start.addingTimeInterval(Double(day)*86400) }
        for invalid in ["http://collector.example.test/v1/usage",url+"?identifier=abc",url+"/redirect"] {
            precondition(Usage(defaults:prefs,endpoint:invalid).endpoint == nil)
        }
        let local = Usage(defaults:prefs, endpoint:url) { _,_ in fatalError("Unexpected network") }
        for event in [UsageReport.Event.sshAuthenticated,.foreground,.agentSubmitted,.agentCompleted] {
            local.observe(event)
        }
        precondition(local.report == nil && prefs.persistentDomain(forName:name)?.isEmpty != false)
        local.begin(share:false,now:start)
        local.observe(.agentCompleted,now:at(1))
        precondition(local.report?.agentResult == false)
        local.observe(.sshAuthenticated,now:at(1))
        local.observe(.agentSubmitted,now:at(2))
        local.observe(.agentCompleted,now:at(2))
        local.observe(.foreground,now:at(6))
        let first = local.report!
        precondition(first.connected && first.triedAgents && first.agentResult && !first.day7 && !first.week7)
        let restored = Usage(defaults:prefs,endpoint:url) { _,_ in fatalError("Manual report leaked") }
        precondition(restored.report == first)
        for day in [7,7,30,30] { restored.observe(.foreground,now:at(day)) }
        let later = restored.report!
        precondition(first.receipt == later.receipt && later.day7 && later.day30 && later.week7 && later.week30)
        var windows = UsageReport(joined:20000)
        for day in [-1,6,14,29,37] { windows.observe(.foreground,on:at(day)) }
        precondition(!windows.week7 && !windows.week30)
        for day in [13,36] { windows.observe(.foreground,on:at(day)) }
        precondition(windows.week7 && windows.week30 && !windows.day7 && !windows.day30)
        let fields = try JSONSerialization.jsonObject(with:later.data()) as! [String:Any]
        precondition(Set(fields.keys) == ["version","receipt","joined","connected","triedAgents","agentResult","day7","day30","week7","week30"])
        if CommandLine.arguments.count == 2 {
            try later.data().write(to:URL(fileURLWithPath:CommandLine.arguments[1]))
        }
        restored.stop()
        precondition(Usage(defaults:prefs,endpoint:url).report == nil)
        print("PASS opt-in only, local mode, allowed fields, persistence, exact days and windows")

        var attempts = [UsageReport]()
        let online = Usage(defaults:prefs,endpoint:url) { dest,data in
            precondition(dest.absoluteString == url)
            attempts.append(try JSONDecoder().decode(UsageReport.self,from:data))
            return attempts.count != 1
        }
        online.begin(share:true,now:start)
        for _ in 0..<100 where attempts.isEmpty { try await Task.sleep(for:.milliseconds(5)) }
        precondition(!online.delivered && attempts.count == 1)
        online.observe(.sshAuthenticated,now:at(1))
        precondition(attempts.count == 1)
        online.flush(manual:true)
        online.observe(.agentSubmitted,now:at(2))
        for _ in 0..<100 where !online.delivered { try await Task.sleep(for:.milliseconds(5)) }
        precondition(online.delivered && attempts.count == 3 && attempts.last == online.report)
        precondition(Set(attempts.map(\.receipt)).count == 1)
        online.observe(.agentSubmitted,now:at(2))
        precondition(attempts.count == 3)
        let changed = Usage(defaults:prefs,endpoint:"https://other.example.test/v1/usage") { _,_ in fatalError("Consent moved to different host") }
        changed.observe(.foreground,now:at(7))
        precondition(!changed.automatic)
        online.observe(.foreground,now:at(7))
        online.stop()
        try await Task.sleep(for:.milliseconds(20))
        precondition(attempts.count == 3 && online.report == nil && Usage(defaults:prefs,endpoint:url).report == nil)
        print("PASS offline retry, coalescing, no duplicate sends, destination binding and cancellation")

        var vault: FirebaseUsage.Login?
        var signups = 0, refreshes = 0
        var documents = [[String:Any]]()
        let firebase = FirebaseUsage(project:"demo-shurongo",apiKey:"fixture",defaults:prefs,send:{ req in
            let body = req.httpBody!
            precondition(req.httpMethod == "POST")
            switch req.url!.host {
            case "identitytoolkit.googleapis.com":
                signups += 1
                precondition(req.value(forHTTPHeaderField:"Authorization") == nil)
                let auth = try JSONSerialization.jsonObject(with:body) as! [String:Bool]
                precondition(auth == ["returnSecureToken":true])
                return (Data(#"{"localId":"pilot","refreshToken":"a+b","idToken":"first"}"#.utf8),200)
            case "securetoken.googleapis.com":
                refreshes += 1
                precondition(String(decoding:body,as:UTF8.self) == "grant_type=refresh_token&refresh_token=a%2Bb")
                return (Data(#"{"user_id":"pilot","refresh_token":"a+b","id_token":"next"}"#.utf8),200)
            case "firestore.googleapis.com":
                precondition(req.url!.path.hasSuffix("/documents:commit"))
                precondition(req.value(forHTTPHeaderField:"Authorization") == (documents.isEmpty ? "Bearer first" : "Bearer next"))
                let payload = try JSONSerialization.jsonObject(with:body) as! [String:Any]
                let writes = payload["writes"] as! [[String:Any]]
                let doc = writes.first!["update"] as! [String:Any]
                precondition(vault?.uid == "pilot" && writes.count == 1)
                precondition(doc["name"] as? String == "projects/demo-shurongo/databases/(default)/documents/shurongoPilotV1/pilot")
                documents.append(doc["fields"] as! [String:Any])
                if documents.count == 1 { throw URLError(.timedOut) }
                return (Data(#"{"writeResults":[{}]}"#.utf8),200)
            default: fatalError("Unexpected network destination")
            }
        },load:{_ in vault},save:{_,item in vault = item})
        let automatic = Usage(defaults:prefs,endpoint:nil,firebase:firebase)
        automatic.observe(.foreground)
        automatic.begin(share:false,now:start)
        automatic.observe(.agentSubmitted)
        automatic.stop()
        precondition(signups == 0 && vault == nil)
        automatic.begin(share:true,now:start)
        for _ in 0..<100 where automatic.status == "Sending…" { try await Task.sleep(for:.milliseconds(5)) }
        precondition(!automatic.delivered && documents.count == 1 && Set(documents[0].keys) == ["joined"])
        let resumed = Usage(defaults:prefs,endpoint:nil,firebase:firebase)
        resumed.flush(manual:true)
        for _ in 0..<100 where !resumed.delivered { try await Task.sleep(for:.milliseconds(5)) }
        precondition(resumed.delivered && signups == 1 && refreshes == 1 && documents.count == 2)
        resumed.observe(.sshAuthenticated,now:at(1))
        resumed.observe(.agentSubmitted,now:at(2))
        resumed.observe(.foreground,now:at(7))
        for _ in 0..<100 where !resumed.delivered { try await Task.sleep(for:.milliseconds(5)) }
        precondition(Set(documents.last!.keys) == ["joined","connected","triedAgents","both","day7","week7"])
        precondition(documents.last!.values.allSatisfy { ($0 as? [String:String]) == ["integerValue":"20000"] })
        let other = FirebaseUsage(project:"demo-other",apiKey:"fixture",defaults:prefs,send:{_ in fatalError("Consent transferred")})
        precondition(!Usage(defaults:prefs,endpoint:nil,firebase:other).automatic)
        vault = nil
        do {
            _ = try await firebase.submit(resumed.report!)
            fatalError("Lost credentials must not create another enrollment")
        } catch FirebaseUsage.Problem.storage {}
        vault = .init(uid:"pilot",refresh:"a+b")
        resumed.stop()
        precondition(vault == nil && signups == 1 && resumed.report == nil)
        print("PASS anonymous signup, lost reply, refresh, minimal fields, missing login and opt-out")
    }
}
