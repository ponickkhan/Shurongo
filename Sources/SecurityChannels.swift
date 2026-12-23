#if OLONGHON_WORKSPACE
import Foundation
import Combine
import Security
import LocalAuthentication

protocol DestinationStore:Sendable {
    func read(_ key:ChannelKey,interactive:Bool)throws ->SecurityDestination
    func save(_ destination:SecurityDestination)throws
    func remove(_ key:ChannelKey)throws
}

// Bind each complete destination, including its token and URL, to one project.
// Only identifiers and paused/enabled flags go in application preferences.
struct DestinationKeychain:DestinationStore {
    private func query(_ key:ChannelKey)->[String:Any] {
        MacKeychain.query(service:"security-watch.v1",account:key.account)
    }
    func read(_ key:ChannelKey,interactive:Bool)throws ->SecurityDestination {
        var request=query(key)
        if !interactive {
            let context=LAContext()
            context.interactionNotAllowed=true
            request[kSecUseAuthenticationContext as String]=context
        }
        request[kSecReturnData as String]=true
        var result:CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary,&result)==errSecSuccess,
              let data=result as? Data,let route=try? JSONDecoder().decode(SecurityDestination.self,from:data),
              route.key==key else { throw DeliveryFailure.credentials }
        return route
    }
    func save(_ destination:SecurityDestination)throws {
        let key=destination.key,data=try JSONEncoder().encode(destination)
        var item=query(key)
        item[kSecAttrLabel as String]="Shurongo Security · "+key.channel.rawValue
        item[kSecValueData as String]=data
        var status=SecItemAdd(item as CFDictionary,nil)
        if status==errSecDuplicateItem {
            status=SecItemUpdate(query(key) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard status==errSecSuccess else { throw DeliveryFailure.credentials }
    }
    func remove(_ key:ChannelKey)throws {
        let status=SecItemDelete(query(key) as CFDictionary)
        guard status==errSecSuccess || status==errSecItemNotFound else { throw DeliveryFailure.credentials }
    }
}

@MainActor final class SecurityChannels:ObservableObject {
    static let shared=SecurityChannels()
    typealias Sender = @Sendable (URLRequest,SecurityChannel) async throws ->Void
    private let store:any DestinationStore
    private let defaults:UserDefaults
    private let sender:Sender
    private let preference="security-watch.channels.v1"
    private var jobs=[ChannelKey:Task<Void,Never>]()
    private var timers=[ChannelKey:Task<Void,Never>]()
    private let archive:WatchStore
    @Published private(set) var queues=[ChannelKey:[PendingAlert]]()
    private var blocked=Set<ChannelKey>()
    @Published var project:UUID?
    @Published private(set) var enabled=[ChannelKey:Bool]()
    @Published private(set) var status=[ChannelKey:String]()
    @Published private(set) var failed=Set<ChannelKey>()

    init(defaults:UserDefaults = .standard,archive:WatchStore?=nil,store:any DestinationStore=DestinationKeychain(),
         sender:@escaping Sender = { try await SecurityDelivery.send($0,to:$1) }) {
        self.archive=archive ?? WatchStore.shared
        self.store=store
        self.defaults=defaults
        self.sender=sender
        if let data=defaults.data(forKey:preference),let values=try? JSONDecoder().decode([ChannelKey:Bool].self,from:data) {
            enabled=values
        }
    }
    private func set(_ key:ChannelKey,_ value:Bool?) {
        jobs.removeValue(forKey:key)?.cancel()
        timers.removeValue(forKey:key)?.cancel()
        queues[key]=nil
        blocked.remove(key)
        status[key]=nil
        failed.remove(key)
        enabled[key]=value
        if let data=try? JSONEncoder().encode(enabled) { defaults.set(data,forKey:preference) }
    }
    func load(_ key:ChannelKey)throws ->SecurityDestination {
        guard enabled[key] != nil else { return SecurityDestination(key) }
        return try store.read(key,interactive:true)
    }
    func save(_ destination:SecurityDestination,active:Bool)throws {
        guard destination.validation==nil else { throw DeliveryFailure.invalid }
        // Never replay alerts addressed to an earlier recipient after a change.
        try archive.put(queueID(destination.key),[PendingAlert]())
        set(destination.key,false)
        try store.save(destination)
        set(destination.key,active)
    }
    func pause(_ key:ChannelKey) {
        if enabled[key] != nil {
            set(key,false)
            try? archive.put(queueID(key),[PendingAlert]())
        }
    }
    func remove(_ key:ChannelKey)throws {
        pause(key)
        try store.remove(key)
        set(key,nil)
    }
    func deleteProject(_ id:UUID)throws {
        for key in enabled.keys.filter({ $0.project==id }) { try remove(key) }
    }

    func test(_ route:SecurityDestination) async throws {
        guard let request=try route.request(events:[],test:true) else { throw DeliveryFailure.invalid }
        try await sender(request,route.key.channel)
    }

    private func queueID(_ key:ChannelKey)->String {
        key.project.uuidString+"/outbox/"+key.channel.rawValue
    }
    // Persist before dispatch, and never replay a request left in flight by a crash.
    func resume() {
        for (key,on) in enabled where on && queues[key]==nil {
            do {
                var items=try archive.get(queueID(key),as:[PendingAlert].self) ?? []
                for index in items.indices {
                    if items[index].state == .sending {
                        items[index].hold("Shurongo closed during delivery. Check the destination before retrying.")
                    } else if items[index].state == .waiting && Date.now.timeIntervalSince(items[index].created)>86400 {
                        items[index].hold("This alert is over a day old.")
                    }
                }
                if commit(items,key) { drain(key) }
            } catch { storageFailure(key) }
        }
    }

    private func storageFailure(_ key:ChannelKey) {
        blocked.insert(key)
        failed.insert(key)
        status[key]="Local queue unavailable. Check disk space and restart Shurongo."
        ActivityLog.shared.record(.ssh,"Notification queue unavailable",key.channel.rawValue,.failed)
    }
    @discardableResult private func commit(_ items:[PendingAlert],_ key:ChannelKey)->Bool {
        do {
            try archive.put(queueID(key),items)
            queues[key]=items
            if items.contains(where:{ $0.reason != nil }) { failed.insert(key) }
            else { failed.remove(key) }
            return true
        } catch { storageFailure(key); return false }
    }
    func publish(project:UUID,events:[SecurityEvent]) {
        guard !events.isEmpty else { return }
        resume()
        for channel in SecurityChannel.allCases {
            let key=ChannelKey(project:project,channel:channel)
            guard enabled[key]==true,!blocked.contains(key) else { continue }
            var items=queues[key] ?? []
            guard items.count<256 else {
                failed.insert(key)
                status[key]="Queue full. New alert was not saved. Review pending messages."
                ActivityLog.shared.record(.ssh,"Notification queue full",channel.rawValue,.failed)
                continue
            }
            items.append(PendingAlert(events:events))
            if commit(items,key) { drain(key) }
        }
    }

    func resolve(_ key:ChannelKey,id:UUID,retry:Bool) {
        guard enabled[key]==true,var items=queues[key],let i=items.firstIndex(where:{$0.id==id}),
              items[i].state == .review else { return }
        if retry {
            items[i].attempts=0; items[i].reason=nil; items[i].due = .now; items[i].state = .waiting
        } else { items.remove(at:i) }
        status[key]=nil
        if commit(items,key) { drain(key) }
    }

    private func drain(_ key:ChannelKey) {
        guard jobs[key]==nil,!blocked.contains(key),enabled[key]==true else { return }
        timers.removeValue(forKey:key)?.cancel()
        guard let item=queues[key]?.filter({$0.state == .waiting}).min(by:{ $0.due<$1.due }) else { return }
        if item.attempts>0 && Date.now.timeIntervalSince(item.created)>86400,
           var items=queues[key],let i=items.firstIndex(where:{$0.id==item.id}) {
            items[i].hold("This alert is over a day old.")
            if commit(items,key) { drain(key) }
            return
        }
        let delay=item.due.timeIntervalSinceNow
        if delay>0 {
            timers[key]=Task { [weak self] in
                do { try await Task.sleep(for:.seconds(min(86400,delay))) } catch { return }
                self?.drain(key)
            }
            return
        }
        jobs[key]=Task { [weak self,store,sender] in
            guard let self else { return }
            defer {
                if !Task.isCancelled {
                    self.jobs[key]=nil
                    self.drain(key)
                }
            }
            do {
                let route=try await Task.detached(priority:.utility) { try store.read(key,interactive:false) }.value
                guard !Task.isCancelled else { return }
                guard route.key==key else { throw DeliveryFailure.credentials }
                guard let request=try route.request(events:item.events,deliveryID:item.id,occurred:item.created) else {
                    self.complete(item,key,nil,filtered:true)
                    return
                }
                guard var items=self.queues[key],let i=items.firstIndex(where:{$0.id==item.id}) else { return }
                items[i].state = .sending
                // Keep only the selected findings in a failed delivery review.
                items[i].events=item.events.filter { route.filters.contains(AlertFilter($0)) }
                guard self.commit(items,key) else { return }
                try await sender(request,key.channel)
                if !Task.isCancelled { self.complete(item,key,nil) }
            } catch {
                if !Task.isCancelled { self.complete(item,key,error) }
            }
        }
    }

    private func complete(_ item:PendingAlert,_ key:ChannelKey,_ error:Error?,filtered:Bool=false) {
        guard var items=queues[key],let i=items.firstIndex(where:{$0.id==item.id}) else { return }
        if let error { items[i].fail(error,now:.now) }
        else { items.remove(at:i) }
        guard commit(items,key),!filtered else { return }
        let time=Date.now.formatted(date:.omitted,time:.standard)
        status[key]=time+" · "+(error==nil ? "Alert accepted by "+key.channel.rawValue : "Delivery needs attention")
        ActivityLog.shared.record(.ssh,error==nil ? "Security alert accepted" : "Security alert delivery failed",
                                  key.channel.rawValue,error==nil ? .success : .failed)
    }
}

struct PendingAlert:Codable,Identifiable {
    enum State:String,Codable { case waiting,sending,review }
    var id=UUID()
    var created=Date.now
    var due=Date.now
    var attempts=0
    var state=State.waiting
    var reason:String?
    var events:[SecurityEvent]
    mutating func hold(_ message:String) {
        state = .review; reason=message
    }
    mutating func fail(_ error:Error,now:Date) {
        attempts+=1
        let failure=error as? DeliveryFailure ?? .connection
        var retryAfter=0
        let retry:Bool
        if let url=error as? URLError {
            retry=[.notConnectedToInternet,.cannotFindHost,.cannotConnectToHost,.dnsLookupFailed].contains(url.code)
        } else {
            switch failure {
            case .rateLimited(let seconds): retryAfter=seconds; retry=true
            case .rejected(let code): retry=[429,503].contains(code)
            case .credentials: retry=true
            default: retry=false
            }
        }
        let delays=[15,60,300,900,3600,10800]
        guard retry,attempts<=delays.count,retryAfter<=86400,now.timeIntervalSince(created)<86400 else {
            hold(failure.message)
            return
        }
        state = .waiting
        reason=failure.message
        due=now.addingTimeInterval(Double(max(delays[attempts-1],retryAfter)))
    }
}
#endif
