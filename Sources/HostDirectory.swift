import Foundation

struct SavedConnection: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var location = Location(provider:.s3,path:"")
    var hasKeys = false
    var favorite = false
    // Older S3 and SFTP records have no group field.
    var group:String?
}

enum DirectoryItem:Identifiable {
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

struct HostDirectory {
    let groups:[String]
    let results:[DirectoryItem]
    let counts:[String:Int]
    let favoriteCount:Int

    static func groupName(_ input:String,among groups:[String]) -> String {
        let name = input.trimmingCharacters(in:.whitespacesAndNewlines)
        return groups.first { $0.caseInsensitiveCompare(name) == .orderedSame } ?? name
    }

    init(hosts:[Host],files:[SavedConnection],query:String,service:String,group:String?,favorites:Bool) {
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
        results = scoped.filter { service == "All" || $0.service == service }.sorted {
            if $0.favorite != $1.favorite { return $0.favorite }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
        }
    }
}
