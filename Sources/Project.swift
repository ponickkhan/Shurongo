import Foundation
import CryptoKit
import Observation

// Only a stable ID and a fingerprint of the launch settings cross the persistence
// boundary. The current saved record is resolved again at the user's click.
struct ProjectLink: Codable, Equatable, Identifiable {
    enum Kind:String,Codable { case ssh, sftp, s3, tunnel }
    let kind:Kind
    let id:UUID
    let name:String
    let fingerprint:Data
    var fileStart:String?
    var environment:SessionEnvironment?

    private static func digest<T:Encodable>(_ value:T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let bytes = try? encoder.encode(value) else { return Data() }
        return Data(SHA256.hash(data:bytes))
    }
    static func ssh(_ host:Host) -> Self {
        var route = host
        route.name = ""
        route.group = ""
        route.favorite = false
        route.system = nil
        return Self(kind:.ssh,id:host.id,name:host.name.isEmpty ? "SSH host" : host.name,fingerprint:digest(route),environment:host.environment)
    }
    static func file(_ entry:SavedConnection) -> Self {
        var route = entry
        route.group = nil
        route.favorite = false
        route.name = ""
        route.localFolder = nil
        // A prompted S3 key may subsequently be stored for the same account.
        if route.usesAccessKeys { route.hasKeys = true; route.askForKeys = nil }
        return Self(kind:entry.location.provider == .s3 ? .s3 : .sftp,id:entry.id,name:entry.name,fingerprint:digest(route))
    }
    static func tunnel(_ item:Tunnel,hosts:[Host]) -> Self {
        let server = item.server ?? hosts.first { $0.id == item.hostID }
        var route = item
        route.name = ""
        route.pinned = nil
        route.server = nil
        let signature = server.map { digest([digest(route),ssh($0).fingerprint]) } ?? Data()
        return Self(kind:.tunnel,id:item.id,name:item.title,fingerprint:signature)
    }
    func matches(_ current:Self) -> Bool {
        kind == current.kind && id == current.id && !fingerprint.isEmpty && fingerprint == current.fingerprint
    }
}

extension Host {
    func reconnectHost(saved:[Host],wasSaved:Bool) throws -> Host {
        if let latest = saved.first(where:{ $0.id == id }) {
            guard ProjectLink.ssh(self).matches(.ssh(latest)) else {
                throw Failure("SSH settings changed. Review this host in Connections before opening a new session.")
            }
            return latest
        }
        guard !wasSaved else { throw Failure("The saved host was removed. Choose a connection again.") }
        return self
    }
}

struct ProjectCatalog {
    let hosts:[Host]
    let files:[SavedConnection]
    let tunnels:[Tunnel]
    static func current() -> Self {
        let bytes = UserDefaults.standard.data(forKey:"vault.connections.v1") ?? Data()
        return Self(hosts:Host.saved(),files:(try? JSONDecoder().decode([SavedConnection].self,from:bytes)) ?? [],tunnels:Tunnel.saved())
    }
    func host(_ link:ProjectLink) -> Host? {
        hosts.first { $0.id == link.id && link.matches(.ssh($0)) }
    }
    func file(_ link:ProjectLink) -> SavedConnection? {
        files.first { $0.id == link.id && link.matches(.file($0)) }
    }
    func tunnel(_ link:ProjectLink) -> Tunnel? {
        tunnels.first { $0.id == link.id && link.matches(.tunnel($0,hosts:hosts)) }
    }
    func available(_ link:ProjectLink) -> Bool {
        switch link.kind {
        case .ssh: return host(link) != nil
        case .sftp,.s3: return file(link) != nil
        case .tunnel: return tunnel(link) != nil
        }
    }
}

enum ProjectTerminal:Codable,Equatable {
    case local(path:String,studio:Bool)
    case ssh(ProjectLink)
    var environment:SessionEnvironment? {
        switch self {
        case .local: return .local
        case .ssh(let link): return link.environment
        }
    }
    var title:String {
        switch self {
        case .local(_,let studio): return studio ? "Studio" : "Local"
        case .ssh(let target): return target.name
        }
    }
}

struct ProjectFolder:Codable,Equatable,Identifiable {
    enum Side:String,Codable { case left = "Left", right = "Right" }
    var id = UUID()
    var side:Side
    var target:ProjectLink?
    var path:String
    var bucket:String
    var providerName:String {
        target == nil ? "On this Mac" : target?.kind == .s3 ? "Amazon S3" : "SFTP"
    }
    var address:String {
        guard target?.kind == .s3 else { return path == "." ? "Home folder" : path }
        return bucket.isEmpty ? "All buckets" : "s3://"+bucket+"/"+path
    }
    var title:String {
        if let target { return target.name }
        return (path as NSString).lastPathComponent.isEmpty ? providerName : (path as NSString).lastPathComponent
    }
    var symbol:String { target == nil ? "folder" : target?.kind == .s3 ? "cloud" : "server.rack" }
    var label:String { (target?.name ?? providerName)+" · "+address }
    var overviewName:String {
        let leaf = (path as NSString).lastPathComponent
        if !leaf.isEmpty && leaf != "." && leaf != "/" { return leaf }
        return bucket.isEmpty ? title : bucket
    }
    func overviewSubtitle(in locations:[ProjectFolder]) -> String {
        let source = target?.name ?? providerName
        if locations.contains(where:{ $0.id != id && $0.overviewName == overviewName &&
            ($0.target?.name ?? $0.providerName) == source }) { return address }
        return source.localizedCaseInsensitiveCompare(overviewName) == .orderedSame ? providerName : source
    }

    // Early previews keyed a location by pane. Keep reading that preference,
    // but use a persistent bookmark ID so a pane can open any number of locations.
    private enum CodingKeys:String,CodingKey { case id = "bookmarkID",side = "id",target,path,bucket }
    init(from decoder:Decoder) throws {
        let c = try decoder.container(keyedBy:CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self,forKey:.id) ?? UUID()
        side = try c.decode(Side.self,forKey:.side)
        target = try c.decodeIfPresent(ProjectLink.self,forKey:.target)
        path = try c.decode(String.self,forKey:.path)
        bucket = try c.decode(String.self,forKey:.bucket)
    }
    func sameLocation(as other:Self) -> Bool {
        guard path == other.path,bucket == other.bucket else { return false }
        guard let target else { return other.target == nil }
        return other.target?.matches(target) == true
    }
    mutating func setBucket(_ value:String) {
        // Only change the prefix for a complete pasted URI. A bucket rename keeps it.
        if target?.kind == .s3,value.hasPrefix("s3://"),let parsed = try? Location.s3(value) {
            bucket = parsed.bucket
            path = parsed.path
        } else { bucket = value }
    }
    // A remote location without a saved connection must never become a local path.
    init?(side:Side,location:Location,target:ProjectLink?) {
        switch (location.provider,target?.kind) {
        case (.local,nil),(.s3,.s3),(.sftp,.ssh),(.sftp,.sftp): break
        default: return nil
        }
        self.side = side
        self.target = target
        path = location.path
        bucket = location.bucket
    }
    func resolved(in catalog:ProjectCatalog) -> SavedConnection? {
        guard let target,var entry = catalog.file(target) else { return nil }
        entry.location.path = path
        entry.location.bucket = bucket
        entry.localFolder = nil
        return entry
    }
}

struct Project:Identifiable,Codable,Equatable {
    struct Split:Codable,Equatable { var first:Int; var second:Int }
    var id = UUID()
    var name:String
    var pinned = false
    var terminals = [ProjectTerminal]()
    var splits = [Split]()
    var stacked = false
    var selected:Int?
    var focused:Int?
    var folders = [ProjectFolder]()
    var tunnels = [ProjectLink]()

    var valid:Bool {
        var seen = Set<Int>()
        for split in splits {
            for index in [split.first,split.second] {
                if !terminals.indices.contains(index) || !seen.insert(index).inserted { return false }
            }
        }
        if let selected,!terminals.indices.contains(selected) { return false }
        if let focused,focused != selected,
           !splits.contains(where:{ ($0.first == selected && $0.second == focused) || ($0.second == selected && $0.first == focused) }) { return false }
        return Set(folders.map(\.id)).count == folders.count && Set(tunnels.map(\.id)).count == tunnels.count
            && tunnels.allSatisfy { $0.kind == .tunnel } && (!terminals.isEmpty || !folders.isEmpty || !tunnels.isEmpty)
    }
    var summary:String {
        [terminals.isEmpty ? nil : "\(terminals.count) "+(terminals.count == 1 ? "tab" : "tabs"),
         splits.isEmpty ? nil : (stacked ? "Stacked split" : "Side by side"),
         folders.isEmpty ? nil : "\(folders.count) "+(folders.count == 1 ? "folder" : "folders"),
         tunnels.isEmpty ? nil : "\(tunnels.count) "+(tunnels.count == 1 ? "tunnel" : "tunnels")]
            .compactMap { $0 }.joined(separator:"  ·  ")
    }
}

// Recovery is a list of explicitly saved projects. Never journal terminal content
// or silently resume work. Track windows separately when one project is open twice.
@MainActor @Observable final class ProjectStore {
    static let shared = ProjectStore()
    nonisolated static let key = "projects.v1"
    private let defaults:UserDefaults
    private let recoveryKey = "projects.open.v1"
    private(set) var projects:[Project] = []
    private(set) var recovery = Set<UUID>()
    private var windows:[UUID:UUID] = [:]
    private(set) var unreadable = false
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey:Self.key) {
            guard let saved = try? JSONDecoder().decode([Project].self,from:data),
                  saved.allSatisfy(\.valid),Set(saved.map(\.id)).count == saved.count else {
                unreadable = true
                return
            }
            projects = saved
        }
        let prior = defaults.stringArray(forKey:recoveryKey) ?? []
        recovery = Set(prior.compactMap(UUID.init(uuidString:))).intersection(projects.map(\.id))
    }
    var ordered:[Project] {
        projects.sorted {
            if $0.pinned != $1.pinned { return $0.pinned }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    func find(_ id:UUID?) -> Project? { projects.first { $0.id == id } }
    private func commit(_ next:[Project]) throws {
        guard !unreadable else { throw Failure("The saved projects could not be read. No changes were made.") }
        defaults.set(try JSONEncoder().encode(next),forKey:Self.key)
        projects = next
    }
    func importLayouts(_ incoming:[Project]) throws -> Int {
        guard !unreadable else { throw Failure("Couldn’t read the project library.") }
        var next = projects
        for project in incoming {
            guard project.valid else { throw Failure("Invalid layout in this backup.") }
            if !next.contains(where:{ $0.name.localizedCaseInsensitiveCompare(project.name) == .orderedSame }) {
                next.append(project)
            }
        }
        let added = next.count-projects.count
        if added > 0 { try commit(next) }
        return added
    }
    func save(_ draft:Project) throws {
        var item = draft
        item.name = item.name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !item.name.isEmpty,item.valid else { throw Failure("Name the project and include a tab, folder or tunnel.") }
        guard !projects.contains(where:{ $0.id != item.id && $0.name.localizedCaseInsensitiveCompare(item.name) == .orderedSame })
            else { throw Failure("Choose another project name.") }
        try commit(projects.filter { $0.id != item.id } + [item])
    }
    func duplicate(_ item:Project) throws {
        var copy = item
        copy.id = UUID()
        copy.pinned = false
        copy.name = item.name+" copy"
        var n = 2
        while projects.contains(where:{ $0.name.localizedCaseInsensitiveCompare(copy.name) == .orderedSame }) {
            copy.name = item.name+" copy \(n)"
            n += 1
        }
        try save(copy)
    }
    func isOpen(_ id:UUID) -> Bool { windows.values.contains(id) }
    nonisolated static func draftKey(_ id:UUID)->String { "project.drafts.v1."+id.uuidString }
    func delete(_ id:UUID) throws {
        guard !isOpen(id) else { throw Failure("Close this project in all windows before deleting its saved layout.") }
        #if OLONGHON_WORKSPACE
        if ServerWatches.shared.has(id) { throw Failure("Remove Always On and external availability checks in Security first. Deleting a project cannot stop a scheduled check on another server.") }
        if SecurityBackground.shared.hasWatch(id) { throw Failure("Stop the project’s security watches in the menu bar before deleting it.") }
        if !unreadable {
            do { try SecurityChannels.shared.deleteProject(id); try WatchStore.shared.remove(id) }
            catch { throw Failure("Couldn’t remove watch history or notification settings. Check storage and Keychain access.") }
        }
        #endif
        try commit(projects.filter { $0.id != id })
        defaults.removeObject(forKey:Self.draftKey(id))
        dismissRecovery(id)
    }
    private func checkpoint() {
        defaults.set(recovery.union(windows.values).map(\.uuidString),forKey:recoveryKey)
    }
    func opened(_ id:UUID,in window:UUID) {
        guard find(id) != nil else { return }
        windows[window] = id
        dismissRecovery(id)
    }
    func dismissRecovery(_ id:UUID) { recovery.remove(id); checkpoint() }
    func closed(_ window:UUID) { windows[window] = nil; checkpoint() }
    func quit() { windows.removeAll(); checkpoint() }
}

// Keep row IDs stable while editing. Remap saved indices in one place.
struct ProjectLayout {
    struct Tab:Identifiable {
        let id = UUID()
        var pane:ProjectTerminal
    }
    var project:Project
    private(set) var tabs:[Tab]
    private var pairs = [UUID:UUID]()
    private(set) var lead:UUID?
    private(set) var focus:UUID?
    init(_ source:Project) {
        project = source
        tabs = source.terminals.map { Tab(pane:$0) }
        for split in source.splits {
            let a = tabs[split.first].id, b = tabs[split.second].id
            pairs[a] = b
            pairs[b] = a
        }
        lead = tabs.isEmpty ? nil : tabs[source.selected ?? 0].id
        focus = tabs.isEmpty ? nil : tabs[source.focused ?? source.selected ?? 0].id
    }
    var result:Project {
        var copy = project
        copy.terminals = tabs.map(\.pane)
        let indices = Dictionary(uniqueKeysWithValues:tabs.enumerated().map { ($0.element.id,$0.offset) })
        copy.selected = lead.flatMap { indices[$0] }
        copy.focused = focus.flatMap { indices[$0] }
        copy.splits = tabs.enumerated().compactMap { i,tab in
            guard let sibling = pairs[tab.id],let j = indices[sibling],i < j else { return nil }
            return .init(first:i,second:j)
        }
        return copy
    }
    var preview:[Tab] {
        guard let first = tabs.first(where:{ $0.id == lead }) else { return [] }
        if let sibling = partner(first.id) { return [first,sibling] }
        return [first]
    }
    func partner(_ id:UUID) -> Tab? { tabs.first { $0.id == pairs[id] } }
    mutating func select(_ id:UUID) {
        if lead == nil || pairs[id] != lead { lead = id }
        focus = id
    }
    mutating func add(_ pane:ProjectTerminal) {
        let tab = Tab(pane:pane)
        tabs.append(tab)
        if lead == nil { select(tab.id) }
    }
    mutating func replace(_ id:UUID,with pane:ProjectTerminal) {
        guard let i = tabs.firstIndex(where:{ $0.id == id }) else { return }
        tabs[i].pane = pane
    }
    mutating func separate(_ id:UUID) {
        guard let other = pairs.removeValue(forKey:id) else { return }
        pairs[other] = nil
        if lead == id || lead == other { lead = focus }
    }
    mutating func split(_ id:UUID,with other:UUID) {
        guard id != other,pairs[id] == nil,pairs[other] == nil else { return }
        pairs[id] = other
        pairs[other] = id
    }
    mutating func remove(_ id:UUID) {
        let sibling = pairs[id]
        separate(id)
        tabs.removeAll { $0.id == id }
        if focus == id { focus = sibling ?? tabs.first?.id; lead = focus }
    }
    mutating func move(_ id:UUID,to target:UUID) {
        guard let i = tabs.firstIndex(where:{ $0.id == id }),let j = tabs.firstIndex(where:{ $0.id == target }) else { return }
        tabs.insert(tabs.remove(at:i),at:j)
    }
}

extension ProjectFolder {
    var problem:String? {
        guard path.rangeOfCharacter(from:.controlCharacters) == nil else { return "Remove control characters from the path." }
        if target?.kind == .s3 {
            if bucket.isEmpty { return path.isEmpty ? nil : "Enter a bucket for this prefix." }
            if bucket.contains("/") || bucket.rangeOfCharacter(from:.whitespacesAndNewlines) != nil ||
               bucket.rangeOfCharacter(from:.controlCharacters) != nil { return "Enter only the bucket name." }
        } else if !path.hasPrefix("/") && !(target != nil && (path == "." || path.hasPrefix("./"))) {
            return target == nil ? "Use an absolute folder path." : "Use /path or . for home."
        }
        return nil
    }
}

extension Project {
    func needsReview(in catalog:ProjectCatalog) -> Bool {
        return links.contains { !catalog.available($0) }
    }
    var links:[ProjectLink] {
        let ssh = terminals.compactMap { pane -> ProjectLink? in
            if case .ssh(let target) = pane { return target }
            return nil
        }
        return ssh + folders.compactMap(\.target) + tunnels
    }
}

#if OLONGHON_WORKSPACE
// Saving a correction updates only the reviewed host and its terminal slots in this
// project. No connection is started and no agent permissions are written here.
extension ProjectStore {
    func repairAgentSSH(_ problem:AgentSSHProblem, project:Project, updated:Host) throws -> Project {
        guard let original = problem.host, original.id == problem.id, updated.id == original.id,
              find(project.id) == project, project.terminals.contains(.ssh(problem.link)),
              let data = defaults.data(forKey:"savedHosts.v1"),
              var hosts = try? JSONDecoder().decode([Host].self,from:data),
              hosts.filter({ $0.id == original.id }) == [original],
              let index = hosts.firstIndex(where:{ $0.id == original.id }) else {
            throw Failure("The project or host changed. Reopen the connection to review the latest settings.")
        }
        hosts[index] = updated
        var next = project
        next.terminals = project.terminals.map {
            if case .ssh(let link) = $0, link.id == updated.id { return .ssh(.ssh(updated)) }
            return $0
        }
        let catalog = ResourceCatalog.resolve(next,.init(hosts:hosts,files:[],tunnels:[]),defaults:defaults)
        guard catalog.hosts.contains(where:{ $0.id == updated.id }) else {
            throw Failure(catalog.issues.first(where:{ $0.id == updated.id })?.reason ?? "Check the SSH connection.")
        }
        let encoded = try JSONEncoder().encode(hosts)
        try save(next)
        defaults.set(encoded,forKey:"savedHosts.v1")
        return next
    }
}
#endif
