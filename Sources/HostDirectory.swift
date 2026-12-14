import Foundation
import CoreGraphics

struct SavedConnection: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var location = Location(provider:.s3,path:"")
    var hasKeys = false
    var favorite = false
    // Older S3 and SFTP records have no group field.
    var group:String?
    var localFolder:String?
    var hasPassword:Bool?
    var askForKeys:Bool?
    var usesAccessKeys:Bool { hasKeys || askForKeys == true }
}

enum DirectoryItem:Identifiable,Codable {
    case ssh(Host), file(SavedConnection)
    var id:UUID {
        switch self { case .ssh(let h): return h.id; case .file(let h): return h.id }
    }
    var title:String {
        switch self { case .ssh(let h): return h.title; case .file(let h): return h.name }
    }
    var group:String {
        switch self { case .ssh(let h): return h.group; case .file(let h): return h.group ?? "" }
    }
    var favorite:Bool {
        switch self { case .ssh(let h): return h.favorite; case .file(let h): return h.favorite }
    }
    var service:String {
        switch self { case .ssh: return "SSH"; case .file(let h): return h.location.provider.rawValue }
    }
    func matches(_ term:String) -> Bool {
        if term.isEmpty { return true }
        var fields = [title,group,service]
        switch self {
        case .ssh(let h): fields += [h.address,h.system?.rawValue ?? ""]
        case .file(let h):
            fields += [h.location.label,h.location.region,h.location.endpoint ?? ""]
            if h.location.provider == .s3 { fields.append("Amazon S3") }
        }
        return fields.contains { $0.localizedCaseInsensitiveContains(term) }
    }
}

enum ConnectionOrder: String, CaseIterable {
    case manual = "Manual", recent = "Recently used", frequent = "Most used", name = "Name", group = "Group"
}

struct ConnectionArrangement: Codable {
    static let storage = "connections.arrangement.v1"
    static let tunnelStorage = "tunnels.arrangement.v1"
    static let keyStorage = "keys.arrangement.v1"
    static let orderKey = "connections.order.v1"
    struct Usage: Codable {
        var count = 0
        var date = Date.distantPast
    }
    var manual = [UUID]()
    var usage = [UUID:Usage]()
    var track = true
    static func decode(_ data: Data?) -> Self {
        guard let data, let value = try? JSONDecoder().decode(Self.self,from:data) else { return Self() }
        return value
    }
    static var current: Self { decode(UserDefaults.standard.data(forKey:storage)) }
    static var order: ConnectionOrder {
        UserDefaults.standard.string(forKey:orderKey).flatMap(ConnectionOrder.init(rawValue:)) ?? .manual
    }
    @MainActor static func record(_ id: UUID) {
        let defaults = UserDefaults.standard
        let hosts = Host.saved()
        let files = (try? JSONDecoder().decode([SavedConnection].self,from:defaults.data(forKey:"vault.connections.v1") ?? Data())) ?? []
        let known = Set(hosts.map(\.id) + files.map(\.id))
        record(id,known:known,storage:storage,defaults:defaults)
    }
    static func record(_ id:UUID,known:Set<UUID>,storage:String,defaults:UserDefaults = .standard) {
        var value = decode(defaults.data(forKey:storage))
        guard value.track,known.contains(id) else { return }
        value.usage = value.usage.filter { known.contains($0.key) }
        value.usage[id,default:Usage()].count += 1
        value.usage[id]?.date = Date()
        if let data = try? JSONEncoder().encode(value) { defaults.set(data,forKey:storage) }
    }
    func sorted<Item:Identifiable>(_ items:[Item],by order:ConnectionOrder,title:(Item)->String,
                                   favorite:(Item)->Bool = { _ in false },group:(Item)->String = { _ in "" }) -> [Item] where Item.ID == UUID {
        let positions = Dictionary(manual.enumerated().map { ($0.element,$0.offset) },uniquingKeysWith:min)
        return items.sorted {
            switch order {
            case .manual:
                let a = positions[$0.id] ?? Int.max, b = positions[$1.id] ?? Int.max
                if a != b { return a < b }
                if favorite($0) != favorite($1) { return favorite($0) }
            case .recent, .frequent:
                let a = usage[$0.id] ?? .init(), b = usage[$1.id] ?? .init()
                if order == .frequent && a.count != b.count { return a.count > b.count }
                if a.date != b.date { return a.date > b.date }
            case .group:
                let byGroup = group($0).localizedStandardCompare(group($1))
                if byGroup != .orderedSame { return byGroup == .orderedAscending }
            case .name: break
            }
            let order = title($0).localizedStandardCompare(title($1))
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }
    // Gaps between cells belong to the nearest edge. Ignore releases outside the collection.
    static func dropTarget(at point:CGPoint,frames:[UUID:CGRect],excluding source:UUID) -> UUID? {
        if frames[source]?.contains(point) == true { return nil }
        var best:UUID?
        var distance:CGFloat = 15
        for (id,rect) in frames where id != source && !rect.isEmpty {
            let dx = max(rect.minX-point.x,point.x-rect.maxX,0)
            let dy = max(rect.minY-point.y,point.y-rect.maxY,0)
            let d = hypot(dx,dy)
            if d < distance { best = id; distance = d }
        }
        return best
    }
    // Only reorder visible slots. A filtered drag cannot rearrange hidden groups.
    @discardableResult
    mutating func move(_ id: UUID, to target: UUID, visible: [UUID], all: [UUID]) -> Bool {
        guard let from = visible.firstIndex(of:id), let to = visible.firstIndex(of:target), from != to else { return false }
        var changed = visible
        changed.insert(changed.remove(at:from),at:to)
        let slots = Set(visible)
        guard all.filter({ slots.contains($0) }) == visible else { return false }
        var next = changed.makeIterator()
        manual = all.map { slots.contains($0) ? (next.next() ?? $0) : $0 }
        return true
    }
}

struct HostDirectory {
    let groups:[String]
    let results:[DirectoryItem]
    let counts:[String:Int]
    let favoriteCount:Int

    static func groupName(_ input:String,among groups:[String]) -> String {
        let name = input.trimmingCharacters(in:.whitespacesAndNewlines)
        return groups.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    init(hosts:[Host],files:[SavedConnection],query:String,service:String,group:String?,favorites:Bool,
         order:ConnectionOrder = .manual, arrangement:ConnectionArrangement = .init()) {
        let all = hosts.map(DirectoryItem.ssh) + files.map(DirectoryItem.file)
        let names = Set(all.map(\.group).filter { !$0.isEmpty }).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen = Set<String>()
        groups = names.filter { seen.insert($0.lowercased()).inserted }
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let matches = all.filter { item in
            (group.map { item.group.caseInsensitiveCompare($0) == .orderedSame } ?? true) && item.matches(term)
        }
        favoriteCount = matches.filter { $0.favorite && (service == "All" || $0.service == service) }.count
        let scoped = favorites ? matches.filter(\.favorite) : matches
        var totals = ["All":scoped.count]
        for item in scoped { totals[item.service,default:0] += 1 }
        counts = totals
        results = arrangement.sorted(scoped.filter { service == "All" || $0.service == service },
                                     by:order,title:\.title,favorite:\.favorite,group:\.group)
    }
}

// Prepare independent drafts. Only the editors persist them or start sessions.
struct ConnectionCopies {
    let hosts:[Host]
    let files:[SavedConnection]
    let tunnels:[Tunnel]

    private func name(_ title:String,among names:[String]) -> String {
        let base = title.replacingOccurrences(of:" copy( [0-9]+)?$",with:"",options:[.regularExpression,.caseInsensitive])
        let used = Set(names.map { $0.lowercased() })
        var candidate = base+" copy"
        var index = 2
        while used.contains(candidate.lowercased()) {
            candidate = base+" copy "+String(index)
            index += 1
        }
        return candidate
    }

    private var connectionNames:[String] { hosts.map(\.title) + files.map(\.name) }

    // Local and SOCKS listeners share the Mac. Reverse forwards listen on the server.
    func usedPorts(remote:Bool = false,except id:UUID? = nil) -> Set<UInt16> {
        let rules = tunnels.filter { $0.id != id }.map(\.rule) + hosts.filter { $0.id != id }.compactMap(\.forwarding)
        return Set(rules.filter { ($0.kind == .remote) == remote }.compactMap { UInt16($0.listen) })
    }

    private func duplicateRule(_ rule:Forward) -> Forward {
        var copy = rule
        let used = usedPorts(remote:rule.kind == .remote)
        let current = UInt16(rule.listen) ?? 1023
        var candidate = current
        for _ in 0...used.count {
            candidate = candidate == .max ? 1024 : candidate + 1
            if candidate != current && !used.contains(candidate) {
                copy.listen = String(candidate)
                return copy
            }
        }
        copy.listen = ""
        return copy
    }

    func host(_ source:Host) -> Host {
        var copy = source
        copy.id = UUID()
        copy.name = name(source.title,among:connectionNames)
        copy.forwarding = source.forwarding.map(duplicateRule)
        return copy
    }

    func file(_ source:SavedConnection) -> SavedConnection {
        var copy = source
        copy.id = UUID()
        copy.name = name(source.name.isEmpty ? source.location.label : source.name,among:connectionNames)
        copy.askForKeys = source.usesAccessKeys ? true : nil
        copy.hasKeys = false
        copy.hasPassword = nil
        copy.location.credentials = nil
        copy.location.fileLink = nil
        return copy
    }

    func batch(_ selection:[DirectoryItem]) -> [DirectoryItem] {
        var servers = hosts, storage = files
        return selection.map { item in
            let current = ConnectionCopies(hosts:servers,files:storage,tunnels:tunnels)
            switch item {
            case .ssh(let host):
                let copy = current.host(host)
                servers.append(copy)
                return .ssh(copy)
            case .file(let file):
                let copy = current.file(file)
                storage.append(copy)
                return .file(copy)
            }
        }
    }

    func tunnel(_ source:Tunnel) -> Tunnel {
        var copy = source
        copy.id = UUID()
        copy.name = name(source.title,among:tunnels.map(\.title))
        copy.pinned = nil
        copy.rule = duplicateRule(source.rule)
        if var server = source.server {
            server.id = UUID()
            copy.server = server
            copy.hostID = server.id
        }
        return copy
    }
}

struct ConnectionTemplate:Identifiable,Codable {
    static let storage = "connectionTemplates.v1"
    let id:UUID
    var name:String
    let source:DirectoryItem

    init(name:String,item:DirectoryItem) {
        id = UUID()
        self.name = name
        switch item {
        case .ssh(var host):
            host.id = id
            host.system = nil
            source = .ssh(host)
        case .file(var file):
            file.id = id
            file.hasPassword = nil
            file.location.credentials = nil
            file.location.fileLink = nil
            // hasKeys only identifies the sign-in method. Never use a template ID for a Keychain lookup.
            source = .file(file)
        }
    }
}

enum LocalPort {
    enum Status { case free, busy, unknown }
    // Probe only the loopback interface used by OpenSSH. Never accept connections.
    static func status(_ port:UInt16) -> Status {
        guard port != 0 else { return .unknown }
        let fd = socket(AF_INET,SOCK_STREAM,0)
        guard fd >= 0 else { return .unknown }
        defer { close(fd) }
        // Match OpenSSH's listener when prior client sockets are in TIME_WAIT.
        var reuse:Int32 = 1
        _ = setsockopt(fd,SOL_SOCKET,SO_REUSEADDR,&reuse,socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let result = withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
                Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return .free }
        return errno == EADDRINUSE ? .busy : .unknown
    }
    static func suggestion(after port:UInt16,excluding used:Set<UInt16>,probe:(UInt16)->Status = status) -> UInt16? {
        var next = port
        for _ in 0..<min(65535,used.count + 64) {
            next = next == .max ? 1024 : next + 1
            if next != port && !used.contains(next) && probe(next) == .free { return next }
        }
        return nil
    }
}
