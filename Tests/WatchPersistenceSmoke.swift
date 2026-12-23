import Foundation

extension ProjectSmoke {
    @MainActor static func checkWatchPersistence() throws {
        func check(_ value:Bool,_ line:UInt = #line) { precondition(value,"Watch assertion at \(line)") }
        let directory=URL(fileURLWithPath:"build",isDirectory:true).appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let file=directory.appendingPathComponent("history.sqlite")
        let host=Host(name:"Test server")
        let target=ResourceHost(host:host,env:.local,route:"a")
        let scope=WatchScope(UUID(),target), other=WatchScope(UUID(),target)
        let changed=WatchScope(scope.project,ResourceHost(host:host,env:.local,route:"b"))
        let observer=ResourceHost(host:Host(name:"Observer",address:"user@other.invalid"),env:.local,route:"observer")
        let web=ResourceHost(host:Host(name:"Web",address:"fixture@web.invalid",port:"2222",keyPath:"test-key-path"),env:.local,route:"web")
        let alternate=ResourceHost(host:Host(name:"Alias",address:"alternate@WEB.invalid"),env:.local,route:"alias")
        check(ServerWatchRequest.candidates([web,alternate,observer],for:web)==[observer])
        check(ServerWatchStatus.timing(interval:60,failures:1).contains("up to 1 min"))
        check(ServerWatchStatus.timing(interval:300,failures:3).contains("10–15 min"))
        let queued = #"""
        {"pending":[{"id":"a","kind":"Telegram","created":60,"text":"Failed","review":true},
        {"id":"b","kind":"ntfy","created":60,"text":"Retrying","review":false},
        {"id":"c","kind":"Telegram","created":120,"text":"Recovered","review":true}]}
        """#
        let status=try JSONDecoder().decode(ServerWatchStatus.self,from:Data(queued.utf8))
        check(status.reviewChannels==["Telegram"])
        print("PASS availability timing and delivery review by channel")
        let monitor=ServerWatchRequest(project:scope.project,target:observer,monitored:web)
        let local=ServerWatchRequest(project:scope.project,target:observer)
        check(local.id==local.scope.id && local.key != monitor.key)
        var channel=SecurityDestination(ChannelKey(project:scope.project,channel:.webhook))
        channel.endpoint="https://inbox.invalid/alerts"
        channel.filters=[.keys]
        let body=try monitor.configuration([channel],interval:60,archive:.shared,label:"Web")
        let endpoint=body["endpoint"] as? [String:Any]
        check(endpoint?["host"] as? String=="web.invalid" && endpoint?["port"] as? Int==2222)
        let payload=String(decoding:try monitor.payload(.apply,config:body),as:UTF8.self)
        check(!payload.contains("test-key-path") && !payload.contains("fixture@") && !payload.contains("user@other"))
        check(body["refs"]==nil && body["limits"]==nil)
        do {
            _=try monitor.configuration([channel],interval:60,archive:.shared,failures:0,label:"Web")
            preconditionFailure()
        } catch ServerWatchRequest.Issue.setup("config") {}
        let prefsID="availability-test."+UUID().uuidString
        let prefs=UserDefaults(suiteName:prefsID)!
        defer { prefs.removePersistentDomain(forName:prefsID) }
        prefs.set([monitor.id],forKey:"server-watches.v1")
        let service=ServerWatches(defaults:prefs)
        check(!service.tracks(local.scope) && service.has(scope.project))
        check(service.stale(scope.project,hosts:[observer,web]).isEmpty)
        check(service.stale(scope.project,hosts:[observer])==[monitor.id])
        check(service.stale(scope.project,hosts:[web])==[monitor.id])
        print("PASS observer selection, endpoint privacy, thresholds, stale links and independent watch IDs")
        do {
            var site=monitor, api=monitor
            site.webID=UUID()
            api.webID=UUID()
            let health=WebHealthCheck("https://api.example.invalid/ready",expected:204)!
            check(WebHealthCheck("http://site.invalid:8080/")?.expected==0)
            for url in ["ftp://site.invalid","https://user@site.invalid","https://site.invalid/?a",
                        "https://site.invalid/#part","http://site.invalid:0","http://site.invalid//other"] {
                check(WebHealthCheck(url)==nil)
            }
            check(WebHealthCheck(health.url,expected:302)==nil)
            let cfg=try api.configuration([channel],interval:60,archive:.shared,label:"API",web:health)
            let ep=cfg["endpoint"] as? [String:Any]
            check(ep?["url"] as? String==health.url && ep?["expected"] as? Int==204 && ep?["host"]==nil)
            check(Set([site.key,api.key,monitor.key]).count==3)
            prefs.set([monitor.id,site.id,api.id],forKey:"server-watches.v1")
            let watches=ServerWatches(defaults:prefs)
            check(watches.webChecks(monitor).count==2 && watches.stale(scope.project,hosts:[web,observer]).isEmpty)
            check(watches.stale(scope.project,hosts:[web]).count==3)
            watches.forget(site.id)
            let restored=ServerWatches(defaults:prefs)
            check(restored.webChecks(monitor).map({ $0.id })==[api.id] && restored.registered.contains(monitor.id))
        }
        print("PASS HTTP and HTTPS settings, independent registration and removal alongside SSH")
        let now=Date(timeIntervalSince1970:floor(Date.now.timeIntervalSince1970/60)*60+10)
        func sample(_ offset:Int,_ cpu:Int=90)throws ->ServerMetrics {
            try ServerMetrics(Data("V1 \(cpu) 1000 890 1000 790 210 524288 524288\n4 privateProcess 11 128\n".utf8),
                              at:now.addingTimeInterval(Double(offset)))
        }
        let rules=WatchRules(limits:[.cpu:90,.memory:89,.disk:79,.network:1],minutes:1,failures:2)
        let refs:[SecurityCheck.Rule:String]=[.keys:"absent",.accounts:String(repeating:"f",count:64)]
        do {
            let archive=WatchStore(file:file)
            check(archive.ready)
            try archive.save(rules,scope)
            try archive.save(rules,other)
            try archive.put(scope.id+"/files",refs)
            try archive.record(scope,["old"],at:now.addingTimeInterval(-31*86400))
            try archive.record(scope,["recent"],at:now)
            for offset in [-31*86400,-8*86400,-2*86400,-7200,-5] { try archive.append(sample(offset),scope) }
            try archive.append(sample(0,10),scope)
            do {
                try archive.transaction {
                    try archive.put(scope.id+"/files","incomplete")
                    throw WatchStore.Problem.damaged
                }
            } catch WatchStore.Problem.damaged {}
        }
        let db=WatchStore(file:file)
        check(try db.reference(scope)==refs)
        check(try db.rules(scope)==rules)
        check(try db.reference(changed).isEmpty)
        check(try db.reference(other).isEmpty)
        check(try db.rules(changed)==WatchRules())
        check(try db.changes(scope).map(\.text)==["recent"])
        check(try db.buckets(changed,minutes:60,at:now).isEmpty)
        for (range,count) in [(60,2),(1440,3),(10080,4),(43200,5)] {
            let buckets=try db.buckets(scope,minutes:range,at:now)
            check(buckets.reduce(0){$0+$1.count}==count)
            // The 30-day view combines the 2h-old sample and both current
            // samples into a single 3h bucket. Weight samples, not minutes.
            let mean=range==43200 ? 190.0/3 : 50
            check(buckets.last?.count==(range==43200 ? 3 : 2))
            check(buckets.last?.value(.cpu,maximum:false)==mean)
            check(buckets.last?.value(.cpu,maximum:true)==90)
            check(buckets.last?.value(.network,maximum:false)==1)
        }
        check(try db.buckets(scope,minutes:60,at:now.addingTimeInterval(-31*86400)).isEmpty)
        for url in try FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil) {
            check(try !Data(contentsOf:url).contains(Data("privateProcess".utf8)))
        }
        try db.put(scope.id+"/files","invalid")
        do { _=try db.reference(scope); preconditionFailure() } catch WatchStore.Problem.damaged {}
        try db.remove(scope.project)
        check(try db.changes(scope).isEmpty)
        check(try db.buckets(scope,minutes:43200,at:now).isEmpty)
        check(try db.rules(other)==rules)
        print("PASS security reference persistence, rollback, corruption, isolation, history, peaks, 30-day expiry and project removal")

        var engine=MetricEvaluator()
        func evaluate(_ time:Int,_ value:Int=90)throws ->[SecurityEvent] {
            engine.sample(try sample(time,value),rules:rules,interval:60)
        }
        check(try evaluate(0).isEmpty)
        check(try evaluate(120).isEmpty)
        check(engine.sample(nil,rules:rules,interval:60)==[.metricsMissing])
        check(engine.sample(nil,rules:rules,interval:60).isEmpty)
        check(try evaluate(180).isEmpty)
        check(try evaluate(240)==MetricKind.allCases.map { .threshold($0,rules.limits[$0]!,1) })
        check(try evaluate(300).isEmpty)
        check(try evaluate(360,89)==[.recovered(.cpu)])
        check(try evaluate(420,89).isEmpty)
        check(engine.sample(try sample(480),rules:WatchRules(),interval:60).isEmpty && engine.firing.isEmpty)
        check(!WatchRules(limits:[.cpu:101]).valid && !WatchRules(minutes:0).valid && !WatchRules(failures:501).valid)
        print("PASS sustained usage limits, delayed and missing readings, one recovery and configuration changes")

        var alert=PendingAlert(events:[.finding(.keys)])
        let date=alert.created
        alert.fail(URLError(.notConnectedToInternet),now:date)
        check(alert.state == .waiting && alert.due==date.addingTimeInterval(15))
        alert.fail(DeliveryFailure.rateLimited(180),now:date)
        check(alert.state == .waiting && alert.due==date.addingTimeInterval(180))
        alert.fail(URLError(.timedOut),now:date)
        check(alert.state == .review)
        var unavailable=PendingAlert(events:[.failed])
        for _ in 0..<7 { unavailable.fail(DeliveryFailure.rejected(503),now:date) }
        check(unavailable.state == .review)
        print("PASS offline delay, rate limiting, ambiguous reply and retry ceiling")
    }
}
