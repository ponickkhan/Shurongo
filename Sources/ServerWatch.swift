#if OLONGHON_WORKSPACE
import Foundation
import Combine
import CryptoKit

struct WebHealthCheck:Equatable {
    let url:String
    let expected:Int
    init?(_ input:String,expected:Int=0) {
        let raw=input.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.utf8.count<=2048, raw.utf8.allSatisfy({ (33...126).contains($0) }),
              !raw.contains("\\"), let parts=URLComponents(string:raw,encodingInvalidCharacters:false),
              ["http","https"].contains(parts.scheme?.lowercased() ?? ""),
              let host=parts.host,host.wholeMatch(of:#/[a-zA-Z0-9.:-]{1,253}/#) != nil,
              parts.user==nil,parts.password==nil,parts.query==nil,parts.fragment==nil,
              !parts.percentEncodedPath.hasPrefix("//"),
              let authority=raw.components(separatedBy:"://").dropFirst().first?.split(separator:"/").first,
              !authority.hasSuffix(":"),!authority.contains("%"),
              parts.port.map({ (1...65535).contains($0) }) ?? true,
              expected==0 || (200...299).contains(expected) else { return nil }
        self.url=raw
        self.expected=expected
    }
}

struct ServerWatchStatus:Decodable {
    struct Entry:Decodable { let at:Int,text:String }
    struct Delivery:Decodable,Identifiable {
        let id:String,kind:String,created:Int,text:String,review:Bool
    }
    let error:String?
    let misses,downSince,lastOK,failures:Int?
    let monitorLabel:String?
    let webURL,webResult:String?
    let expected:Int?
    // An incident opens on a scheduled reading. Delivery has its own latency.
    static func timing(interval:Int,failures:Int)->String {
        let minutes=interval/60
        let earliest=(failures-1)*minutes
        let latest=failures*minutes
        let window=earliest==0 ? "up to \(latest) min" : "\(earliest)–\(latest) min"
        return "Typical detection time · \(window). A successful check resets the count."
    }
    var reviewChannels:[String] {
        Array(Set((pending ?? []).filter(\.review).map(\.kind))).sorted()
    }
    var availabilityTitle:String {
        guard running else { return title }
        if (downSince ?? 0)>0 { return webURL==nil ? "SSH unreachable" : "Web check failing" }
        if let misses,misses>0 { return "Missed \(misses) of \(failures ?? 2) checks" }
        return (lastOK ?? 0)>0 ? (webURL==nil ? "SSH reachable" : "Web check passing") : "Waiting for first check"
    }
    let installed,scheduled,broken,overflow:Bool?
    let age,heartbeat,last,interval,sent,total:Int?
    let active,missing,channels:[String]?
    let tested:[String:Bool]?
    let history:[Entry]?
    let pending:[Delivery]?
    var running:Bool {
        installed==true && scheduled==true && broken != true && (heartbeat ?? 0)>0 && (0...150).contains(age ?? -1)
    }
    var title:String {
        if installed != true { return "Ready for setup" }
        if scheduled != true || broken==true { return "Schedule needs repair" }
        if running { return "Running on server" }
        if heartbeat==0 && (0...150).contains(age ?? -1) { return "Waiting for first scheduled check" }
        return "No recent check · Check cron on this server"
    }
}

struct ServerWatchRequest:Identifiable {
    enum Action:String { case status,apply,remove,retry,discard,test }
    let project:UUID
    let target:ResourceHost
    // The SSH installation host doubles as observer for an external check.
    var monitored:ResourceHost?=nil
    var webID:UUID?=nil
    var id:String {
        guard let monitored else { return scope.id }
        let pair=scope.id+"/availability/"+WatchScope(project,monitored).id
        if let webID { return pair+"/web/"+webID.uuidString }
        return pair
    }
    static func candidates(_ hosts:[ResourceHost],for observed:ResourceHost)->[ResourceHost] {
        hosts.filter { $0.id != observed.id && $0.host.hostname.lowercased() != observed.host.hostname.lowercased() }
    }
    var scope:WatchScope { WatchScope(project,target) }
    static func key(_ id:String)->String {
        SHA256.hash(data:Data(id.utf8)).prefix(16).map { String(format:"%02x",$0) }.joined()
    }
    var key:String { Self.key(id) }
    enum Issue:Error {
        case setup(String)
        var message:String {
            guard case let .setup(code)=self else { return "Setup unavailable." }
            if code.hasPrefix("web/") {
                return "First check failed · "+String(code.dropFirst(4).prefix(70))+". Check the URL and expected status."
            }
            switch code {
            case "web": return "Use a complete HTTP or HTTPS URL without credentials, query or fragment."
            case "endpoint": return "The observer must reach the saved SSH address before setup. Check DNS, firewall access and the port. Choose a separate server."
            case "incident": return "Wait for recovery before changing an active outage monitor."
            case "scheduler": return "This account needs access to crontab. Ask the server administrator to enable cron."
            case "platform": return "Use a Linux server with Python 3.8 or newer and cron."
            case "account": return "Use a non-root SSH account with a private home folder and standard Linux paths."
            case "busy": return "A server check is in progress. Refresh in a few seconds."
            case "reference": return "Run Check now on this Mac. Review both account and key references before applying."
            case "pending": return "Resolve pending deliveries before changing these settings."
            case "config": return "Choose an enabled destination. Verify its settings in Channels."
            case "conflict": return "The schedule or delivery changed. Refresh before making another change."
            case "storage": return "Check the watch folder’s permissions, available space and saved state."
            default: return "Couldn’t confirm the result. Check SSH and refresh the server status."
            }
        }
    }

    @MainActor func configuration(_ destinations:[SecurityDestination],interval:Int,
                                  archive:WatchStore,failures:Int=2,label:String="",web:WebHealthCheck?=nil) throws ->[String:Any] {
        let nameForAlerts=label.trimmingCharacters(in:.whitespacesAndNewlines)
        var routes=[String:Any]()
        for route in destinations {
            guard route.validation==nil, route.key.project==project else { throw Issue.setup("config") }
            let name=route.key.channel.rawValue
            let filters=monitored==nil ? route.filters.map(\.rawValue) : ["unreachable","available"]
            routes[name]=["kind":name,"filters":filters,"label":monitored==nil ? route.label : nameForAlerts,
                          "token":route.token,"recipient":route.recipient,"endpoint":route.endpoint] as [String:Any]
        }
        guard !routes.isEmpty,[60,300,600].contains(interval) else { throw Issue.setup("config") }
        if let monitored {
            guard !Self.candidates([target],for:monitored).isEmpty,
                  let port=UInt16(monitored.host.port.isEmpty ? "22" : monitored.host.port),port>0 else { throw Issue.setup("endpoint") }
            guard (1...5).contains(failures),(1...48).contains(nameForAlerts.unicodeScalars.count),
                  nameForAlerts.rangeOfCharacter(from:.controlCharacters)==nil else { throw Issue.setup("config") }
            let endpoint:[String:Any]
            if webID != nil {
                guard let web else { throw Issue.setup("web") }
                endpoint=["url":web.url,"expected":web.expected]
            } else {
                guard web==nil else { throw Issue.setup("web") }
                endpoint=["host":monitored.host.hostname,"port":Int(port)]
            }
            return ["interval":interval,"failures":failures,"endpoint":endpoint,"routes":routes]
        }
        let ref=try archive.reference(scope)
        guard let keys=ref[.keys],let accounts=ref[.accounts] else { throw Issue.setup("reference") }
        let rules=try archive.rules(scope)
        var limits=[String:Int]()
        for (kind,value) in rules.limits {
            limits[AlertFilter(.recovered(kind)).rawValue]=value
        }
        return ["interval":interval,"limits":limits,"minutes":rules.minutes,"failures":rules.failures,
                "refs":["keys":keys,"accounts":accounts],"routes":routes]
    }

    // Only the signed app's fixed helper and collectors are executable. Destination
    // fields stay in JSON on SSH stdin, never in argv, the environment or Activity.
    func payload(_ action:Action,config:[String:Any]?=nil,item:String?=nil)throws ->Data {
        #if SECURITY_WATCH_LAB || PROJECT_TEST
        let url=URL(fileURLWithPath:"Tools/ServerWatch.py")
        #else
        guard let url=Bundle.main.url(forResource:"ServerWatch",withExtension:"py") else { throw Issue.setup("storage") }
        #endif
        let source=try String(contentsOf:url,encoding:.utf8)
        let probes=["security":SecuritySnapshot.command,"metrics":ServerMetrics.command]
        let encoded=try JSONSerialization.data(withJSONObject:probes,options:.withoutEscapingSlashes)
        let program=monitored != nil ? source : source.replacingOccurrences(of:"COLLECTORS = {}",with:"COLLECTORS = "+String(decoding:encoded,as:UTF8.self))
        var body:[String:Any]=["source":program,"key":key,"action":action.rawValue]
        if action == .apply { guard let config else { throw Issue.setup("config") }; body["config"]=config }
        if let item { body["item"]=item }
        return try JSONSerialization.data(withJSONObject:body,options:.withoutEscapingSlashes)
    }
    static let command = #"""
    export PATH=/usr/bin:/bin:/usr/local/bin
    if command -v python3 >/dev/null 2>&1; then
      exec python3 -I -c 'import sys,json; REQUEST=json.load(sys.stdin); SOURCE=REQUEST.pop("source").encode(); exec(compile(SOURCE,"watch.py","exec"))'
    else
      printf '%s\n' '{"error":"platform"}'
    fi
    """#
    func perform(_ data:Data)throws ->ServerWatchStatus {
        let gate=MonitorGate()
        let bytes=try target.runSSH(Self.command,input:nil,limit:32768,timeout:52,watchInput:data,gate:gate) {
            let saved=ResourceCatalog.load(project).hosts
            return saved.contains(target) && (monitored.map { saved.contains($0) } ?? true)
        }
        let response=try JSONDecoder().decode(ServerWatchStatus.self,from:bytes)
        if let error=response.error { throw Issue.setup(error) }
        guard response.installed != nil else { throw Issue.setup("unknown") }
        return response
    }
}

@MainActor final class ServerWatches:ObservableObject {
    static let shared=ServerWatches()
    private let preference="server-watches.v1"
    private let defaults:UserDefaults
    @Published private(set) var webLabels:[String:String]
    @Published private(set) var registered:Set<String>
    @Published private(set) var busy=Set<String>()
    @Published private(set) var results=[String:ServerWatchStatus]()
    @Published private(set) var errors=[String:String]()
    init(defaults:UserDefaults = .standard) {
        self.defaults=defaults
        webLabels=defaults.dictionary(forKey:"server-watch-labels.v1") as? [String:String] ?? [:]
        registered=Set(defaults.stringArray(forKey:preference) ?? [])
    }
    func has(_ project:UUID)->Bool { registered.contains { $0.hasPrefix(project.uuidString+"/") } }
    func tracks(_ scope:WatchScope)->Bool { registered.contains(scope.id) }
    func stale(_ project:UUID,hosts:[ResourceHost])->[String] {
        let available=Set(hosts.map { WatchScope(project,$0).id })
        return registered.filter { entry in
            guard entry.hasPrefix(project.uuidString+"/") else { return false }
            if available.contains(entry) { return false }
            // A saved route can itself end in "web". Only strip a trailing check ID.
            return !available.contains { observer in
                let prefix=observer+"/availability/"
                guard entry.hasPrefix(prefix) else { return false }
                let observed=String(entry.dropFirst(prefix.count))
                if available.contains(observed) { return true }
                guard let suffix=observed.range(of:"/web/",options:.backwards),
                      UUID(uuidString:String(observed[suffix.upperBound...])) != nil else { return false }
                return available.contains(String(observed[..<suffix.lowerBound]))
            }
        }.sorted()
    }
    func webChecks(_ pair:ServerWatchRequest)->[ServerWatchRequest] {
        let prefix=pair.id+"/web/"
        return registered.sorted().compactMap { id in
            guard id.hasPrefix(prefix), let uuid=UUID(uuidString:String(id.dropFirst(prefix.count))) else { return nil }
            var check=pair
            check.webID=uuid
            return check
        }
    }
    func forget(_ id:String) {
        guard !busy.contains(id) else { return }
        remember(id,false)
        results[id]=nil
        errors[id]=nil
    }
    private func remember(_ id:String,_ on:Bool) {
        if on { registered.insert(id) } else { registered.remove(id) }
        if !on { webLabels[id]=nil }
        defaults.set(webLabels,forKey:"server-watch-labels.v1")
        defaults.set(Array(registered),forKey:preference)
    }
    func run(_ action:ServerWatchRequest.Action,request:ServerWatchRequest,watch:SecurityWatch,
             selection:Set<SecurityChannel>=[],interval:Int=60,item:String?=nil,failures:Int=2,label:String="",web:WebHealthCheck?=nil) {
        let id=request.id
        guard !busy.contains(id) else { return }
        errors[id]=nil
        let data:Data
        do {
            var config:[String:Any]?
            if action == .apply {
                let routes=try selection.map { kind -> SecurityDestination in
                    let key=ChannelKey(project:request.project,channel:kind)
                    guard watch.channels.enabled[key]==true else { throw ServerWatchRequest.Issue.setup("config") }
                    return try watch.channels.load(key)
                }
                config=try request.configuration(routes,interval:interval,archive:watch.archive,failures:failures,label:label,web:web)
            }
            data=try request.payload(action,config:config,item:item)
        } catch {
            errors[id]=(error as? ServerWatchRequest.Issue)?.message ?? "Check local history and Keychain access."
            return
        }
        busy.insert(id)
        let known=registered.contains(id)
        let activity=request.monitored==nil ? "Server watch · " : "Availability observer · "
        if action == .apply {
            if request.webID != nil { webLabels[id]=label }
            remember(id,true)
        }
        Task {
            defer { busy.remove(id) }
            do {
                let status=try await Task.detached(priority:.utility) { try request.perform(data) }.value
                results[id]=status
                if request.webID != nil,let name=status.monitorLabel { webLabels[id]=name }
                remember(id,status.installed==true)
                if request.monitored==nil && status.installed==true && watch.servers[request.target.id]?.interval != nil {
                    watch.stop(request.target.id)
                }
                if action != .status {
                    ActivityLog.shared.record(.ssh,activity+action.rawValue,request.target.host.logTarget)
                }
            } catch {
                // A lost SSH reply is ambiguous. Keep the local marker until an
                // explicit status read confirms whether the server has the job.
                if let problem=error as? ServerWatchRequest.Issue {
                    if case .setup(let reason)=problem,reason=="web" || reason.hasPrefix("web/") {
                        if !known { remember(id,false) }
                        else { webLabels[id]=results[id]?.monitorLabel; remember(id,true) }
                        errors[id]=problem.message
                        ActivityLog.shared.record(.ssh,"Web check setup failed",request.target.host.logTarget,.failed)
                        return
                    }
                    if case .setup(let reason)=problem,["reference","config","account","platform","busy","endpoint"].contains(reason),
                       !known && action == .apply { remember(id,false) }
                    errors[id]=problem.message
                } else { errors[id]=ServerWatchRequest.Issue.setup("unknown").message }
                results[id]=nil
                ActivityLog.shared.record(.ssh,activity+action.rawValue,request.target.host.logTarget,.failed)
            }
        }
    }
}
#endif
