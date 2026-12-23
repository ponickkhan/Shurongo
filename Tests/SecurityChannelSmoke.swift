import Foundation

private final class ChannelFixture:DestinationStore,@unchecked Sendable {
    private let lock=NSLock()
    private var records=[ChannelKey:SecurityDestination]()
    private var posts=[(SecurityChannel,URLRequest)]()
    var requests:[(SecurityChannel,URLRequest)] { lock.withLock { posts } }
    func read(_ key:ChannelKey,interactive:Bool)throws ->SecurityDestination {
        guard let saved=lock.withLock({records[key]}) else { throw DeliveryFailure.credentials }
        return saved
    }
    func save(_ destination:SecurityDestination) { lock.withLock { records[destination.key]=destination } }
    func remove(_ key:ChannelKey) { lock.withLock { records[key]=nil } }
    func send(_ request:URLRequest,_ channel:SecurityChannel)throws {
        lock.withLock { posts.append((channel,request)) }
        if channel == .webhook { throw DeliveryFailure.rejected(401) }
    }
}

extension ProjectSmoke {
    @MainActor static func checkSecurityChannels() throws {
        let domain="shurongo.notification-tests."+UUID().uuidString
        let prefs=UserDefaults(suiteName:domain)!
        defer { prefs.removePersistentDomain(forName:domain) }
        let a=UUID(),b=UUID(),store=ChannelFixture()
        func service()->SecurityChannels {
            SecurityChannels(defaults:prefs,store:store,sender:{try store.send($0,$1)})
        }
        let editor=service()
        func key(_ type:SecurityChannel)->ChannelKey { ChannelKey(project:a,channel:type) }
        var telegram=SecurityDestination(key(.telegram))
        telegram.token="112233:fake_bot_token"
        telegram.recipient="-500"
        telegram.filters=[.keys]
        var ntfy=SecurityDestination(key(.ntfy))
        ntfy.token="fake_access"
        ntfy.recipient="private-test-topic"
        ntfy.filters=[.coverage]
        var hook=SecurityDestination(key(.webhook))
        hook.endpoint="https://hooks.invalid/secret-path"
        hook.filters=[.rootSSH,.keys]
        for route in [telegram,ntfy,hook] {
            precondition(route.validation==nil)
            try editor.save(route,active:true)
            let saved=try editor.load(route.key)
            precondition(saved==route)
        }
        let installed=service()
        precondition(installed.enabled.count==3)
        let stored=String(decoding:prefs.data(forKey:"security-watch.channels.v1")!,as:UTF8.self)
        for secret in [telegram.token,telegram.recipient,ntfy.token,ntfy.recipient,hook.endpoint] {
            precondition(!stored.contains(secret))
        }
        var login=URLComponents(string:hook.endpoint)!
        login.user="fixture"
        for bad in ["http://example.invalid",login.string!,"https://example.invalid#x","file:///tmp/a",""] {
            var invalid=hook; invalid.endpoint=bad
            precondition(invalid.validation != nil)
        }
        var invalid=telegram
        invalid.token="1:abc/other"
        precondition(invalid.validation != nil)
        invalid=ntfy;invalid.recipient="../secret"
        precondition(invalid.validation != nil)
        invalid=hook;invalid.token="a\r\nX-Test: b"
        precondition(invalid.validation != nil)
        invalid=hook;invalid.filters=[]
        precondition(invalid.validation != nil)
        let test=try telegram.request(events:[],test:true)!
        precondition(test.url?.host=="api.telegram.org" && test.url?.path=="/bot112233:fake_bot_token/sendMessage")
        let testData=try JSONSerialization.jsonObject(with:test.httpBody!) as! [String:Any]
        precondition((testData["text"] as? String)?.contains("Test notification")==true)
        let suppressed=try telegram.request(events:[.failed,.unavailable(.keys),.finding(.root)])
        precondition(suppressed==nil)
        let alerts:[SecurityEvent]=[.finding(.keys),.finding(.root),.unavailable(.shadow)]
        installed.publish(project:b,events:alerts)
        installed.publish(project:a,events:alerts)
        let deadline=Date.now.addingTimeInterval(4)
        while installed.status.count<3 && Date.now<deadline { RunLoop.main.run(until:Date.now.addingTimeInterval(0.02)) }
        precondition(store.requests.count==3 && installed.failed==[hook.key])
        for (type,request) in store.requests {
            precondition(request.httpMethod=="POST")
            let body=try JSONSerialization.jsonObject(with:request.httpBody!) as! [String:Any]
            switch type {
            case .telegram:
                precondition(body["chat_id"] as? String=="-500" && body["text"] as? String=="Shurongo Security\nSSH key changes")
                precondition(request.value(forHTTPHeaderField:"Authorization")==nil)
            case .ntfy:
                precondition(body["message"] as? String=="Password file permissions unavailable")
                precondition(request.value(forHTTPHeaderField:"Authorization")=="Bearer fake_access")
            case .webhook:
                precondition(body["alerts"] as? [String]==["keys","rootSSH"])
            }
        }
        // Simulate a crash between sending and receiving the provider's response.
        let mailbox=a.uuidString+"/outbox/"+telegram.key.channel.rawValue
        let pending=PendingAlert(state:.sending,events:[.finding(.keys)])
        var expired=PendingAlert(events:[.finding(.keys)])
        expired.created=Date.now.addingTimeInterval(-90000)
        try WatchStore.shared.put(mailbox,[pending,expired])
        let restarted=service()
        restarted.resume()
        precondition(restarted.queues[telegram.key]?.map(\.state)==[.review,.review])
        precondition(store.requests.count==3)
        restarted.resolve(telegram.key,id:expired.id,retry:false)
        restarted.resolve(telegram.key,id:pending.id,retry:true)
        let timeout=Date.now.addingTimeInterval(3)
        while restarted.queues[telegram.key]?.isEmpty != true && Date.now<timeout {
            RunLoop.main.run(until:Date.now.addingTimeInterval(0.02))
        }
        precondition(store.requests.count==4 && restarted.queues[telegram.key]?.isEmpty==true)
        print("PASS interrupted notification, expiry, manual discard and explicit retry")
        installed.pause(telegram.key)
        try installed.remove(hook.key)
        let reopened=service()
        precondition(reopened.enabled[telegram.key]==false && reopened.enabled[hook.key]==nil)
        reopened.publish(project:a,events:[.finding(.keys)])
        RunLoop.main.run(until:Date.now.addingTimeInterval(0.1))
        precondition(store.requests.count==4)
        try reopened.deleteProject(a)
        precondition(service().enabled.isEmpty)
        print("PASS security channels, per-project filters, independent failures, privacy, URL validation, pause and removal")
    }
}
