import Foundation
import Combine

enum FileOrder:String,CaseIterable { case name = "Name A–Z", reverse = "Name Z–A", largest = "Largest first", newest = "Newest first", oldest = "Oldest first" }

@MainActor final class Browser: ObservableObject {
    @Published var location: Location
    private(set) var projectTarget:ProjectLink?
    private(set) var visited = false
    @Published var rows: [Entry] = []
    @Published var selection = Set<Data>()
    @Published var showHidden = false
    @Published var newFolder = false
    @Published var ordering = FileOrder.name
    @Published var reveal:Data?
    @Published var previous:[Location] = []
    @Published var nextLocations:[Location] = []
    let dragID = UUID().uuidString
    @Published var filter = ""
    @Published var error = ""
    @Published var loading = false
    var initialDraft: Location?
    @Published var configure = false
    var ready: Bool { !loading && error.isEmpty }
    var shown:[Entry] {
        let entries = filter.isEmpty ? rows : rows.filter { $0.name.localizedCaseInsensitiveContains(filter) }
        if ordering == .name { return entries }
        return entries.sorted {
            if $0.folder != $1.folder { return $0.folder }
            if ordering == .newest || ordering == .oldest {
                let a = $0.metadata.modified, b = $1.metadata.modified
                if let a, let b, a != b { return ordering == .newest ? a > b : a < b }
                if (a == nil) != (b == nil) { return a != nil }
                return $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
            if ordering == .largest { return ($0.size ?? 0) > ($1.size ?? 0) }
            return $0.name.localizedStandardCompare($1.name) == .orderedDescending
        }
    }
    var chosen:[Entry] { shown.filter { selection.contains($0.id) } }
    func selectFiles() {
        selection = Set(shown.filter { !$0.folder }.map(\.id))
    }
    func navigate(_ destination:Location) {
        guard !loading, location != destination else { return }
        previous = Array((previous + [location]).suffix(40))
        nextLocations.removeAll()
        load(destination,reset:false)
    }
    func history(back:Bool) {
        guard !loading else { return }
        if back, let target = previous.popLast() {
            nextLocations.append(location)
            load(target,reset:false)
        } else if !back, let target = nextLocations.popLast() {
            previous.append(location)
            load(target,reset:false)
        }
    }
    init(_ path: String) { location = Location(path:path); localPath = path }
    private var localPath:String
    private var listing:ListingControl?
    func browseSFTP(_ location:Location,name:String = "",savedID:UUID? = nil,password:String = "",usageID:UUID? = nil) throws {
        let host = Host(name:name,address:location.account,port:location.sftpPort.map(String.init) ?? "",identityID:location.identityID)
        try browse(host,folder:location.path,auth:location.passwordLogin == true ? .password(savedID) : .ssh,password:password,usageID:usageID)
    }
    func browse(_ host:Host,folder:String? = nil,auth:SFTPAuth = .ssh,password:String = "",usageID:UUID? = nil) throws {
        let path = try folder ?? Host.startingFolder(host.filesFolder) ?? "."
        let link = try FileLink(host,auth:auth,password:password)
        if let usageID {
            projectTarget = usageID == host.id ? .ssh(host) : ProjectCatalog.current().files.first { $0.id == usageID }.map(ProjectLink.file)
        } else if location.fileLink?.host != host { projectTarget = nil }
        visited = true
        let next = Location(provider:.sftp,account:host.address,path:path,sftpPort:UInt16(host.port),
                            identityID:host.identityID,passwordLogin:auth.usesPassword ? true : nil,fileLink:link)
        if location.provider == .local && error.isEmpty { localPath = location.path }
        listing?.cancel()
        listing = nil
        previous = []
        nextLocations = []
        location = next
        initialDraft = nil
        selection = []
        rows = []
        filter = ""
        error = ""
        reveal = nil
        loading = true
        ActivityLog.shared.record(.files,"Connecting to file server",next.logTarget)
        link.run.changed = { [weak self,weak link] phase in
            guard let self,let link,self.location.fileLink === link else { return }
            switch phase {
            case .running:
                self.loading = false
                self.load(self.location,usageID:usageID)
            case .failed,.stopped:
                ActivityLog.shared.record(.files,"File session closed",self.location.logTarget,phase == .failed ? .failed : .stopped)
                self.listing?.cancel()
                self.listing = nil
                self.loading = false
                self.selection = []
                self.rows = []
                self.error = link.run.message.isEmpty ? "The file connection closed." : link.run.message
            default: break
            }
        }
    }
    func endWorkspace() {
        listing?.cancel()
        listing = nil
        loading = false
        previous.removeAll()
        nextLocations.removeAll()
        // Release this pane's link without tearing it out from under an
        // independent editor. FileLink stops its SSH process on last release.
        location = Location(path:localPath)
    }
    func disconnect() {
        guard location.provider != .local else { return }
        ActivityLog.shared.record(.files,"Disconnected file pane",location.logTarget,.stopped)
        loading = false
        load(Location(path:localPath))
    }
    private func beginListing() -> ListingControl {
        listing?.cancel()
        let control = ListingControl()
        listing = control
        return control
    }
    func refreshAfterTransfer(_ destination:Location,highlight:Data?) {
        guard !loading,location == destination else { return }
        let control = beginListing()
        let hidden = showHidden
        Task {
            guard let entries = try? await Task.detached(operation:{ try destination.list(control:control,hidden:hidden) }).value,
                  listing === control, !loading, location == destination else { return }
            listing = nil
            rows = entries
            selection.formIntersection(entries.map(\.id))
            if selection.isEmpty && filter.isEmpty { reveal = highlight }
        }
    }
    func load(_ next: Location,reset:Bool = true, highlighting:Data? = nil,usageID:UUID? = nil) {
        guard !loading else { return }
        let control = beginListing()
        let hidden = showHidden
        if location.provider == .local && error.isEmpty { localPath = location.path }
        if reset { previous.removeAll(); nextLocations.removeAll() }
        visited = true
        if next.provider == .local { projectTarget = nil }
        else if next.provider == .s3,let usageID {
            projectTarget = ProjectCatalog.current().files.first { $0.id == usageID }.map(ProjectLink.file)
        } else if next.provider != location.provider || next.account != location.account ||
                    next.endpoint != location.endpoint || next.region != location.region ||
                    next.identityID != location.identityID || next.sftpPort != location.sftpPort {
            projectTarget = nil
        }
        location = next
        initialDraft = nil
        selection.removeAll()
        reveal = nil
        rows = []
        filter = ""
        error = ""
        loading = true
        Task {
            let result = await Task.detached { try next.list(control:control,hidden:hidden) }.result
            guard listing === control else { return }
            listing = nil
            do {
                rows = try result.get()
                if let usageID { ConnectionArrangement.record(usageID) }
                if next.provider != .local {
                    ActivityLog.shared.record(.files,reset ? "Opened file location" : "Loaded folder",next.logTarget,.success)
                }
            } catch {
                self.error = error.localizedDescription
                ActivityLog.shared.record(.files,"Folder listing failed",next.logTarget,.failed)
            }
            loading = false
            if let highlighting, rows.contains(where:{ $0.id == highlighting }) {
                reveal = highlighting
            }
        }
    }

}
