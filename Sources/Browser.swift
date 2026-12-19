import Foundation
import Combine

enum FileOrder:String,CaseIterable { case name = "Name A–Z", reverse = "Name Z–A", largest = "Largest first", newest = "Newest first", oldest = "Oldest first" }

@MainActor final class Browser: ObservableObject {
    private var idle:SFTPIdleChannel? { didSet { oldValue?.close() } }
    @Published var location: Location {
        didSet {
            if oldValue.fileLink !== location.fileLink { idle = nil }
        }
    }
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
    // Only the last successful listing of this exact SFTP pane is retained.
    // A timestamp also represents a successfully listed empty directory.
    @Published private(set) var lastListing:Date?
    @Published private(set) var sessionDetail = ""
    var showingSnapshot:Bool { lastListing != nil && (loading || !error.isEmpty) }
    var canBrowse:Bool { ready || (showingSnapshot && !loading) }
    @Published var refreshNote:String?
    @Published var error = ""
    @Published var loading = false
    var initialDraft: Location?
    @Published var configure = false
    var ready: Bool { !loading && error.isEmpty && (location.fileLink?.run.phase == .running || location.fileLink == nil) }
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
    func selectItems() {
        selection = Set(shown.map(\.id))
    }
    func openFolder(_ entry:Entry) {
        guard entry.folder,canBrowse else { return }
        if showingSnapshot {
            // Resolve the name against a new listing before entering it. A cached
            // directory might have disappeared or been replaced by a file or link.
            restore { pane in
                guard let current = pane.rows.first(where:{ $0.id == entry.id && $0.folder }) else {
                    pane.refreshNote = "That folder is no longer in this location."
                    return
                }
                pane.navigate(pane.location.entering(current.name))
            }
        } else { navigate(location.entering(entry.name)) }
    }
    func navigate(_ destination:Location) {
        guard !loading, location != destination else { return }
        if showingSnapshot {
            guard destination.fileLink === location.fileLink else { return }
            let path = destination.path
            restore { pane in
                var target = pane.location
                target.path = path
                pane.navigate(target)
            }
            return
        }
        previous = Array((previous + [location]).suffix(40))
        nextLocations.removeAll()
        load(destination,reset:false)
    }
    func history(back:Bool) {
        guard !loading else { return }
        if showingSnapshot {
            restore { $0.history(back:back) }
            return
        }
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
        try connect(host,path:folder ?? Host.startingFolder(host.filesFolder) ?? ".",auth:auth,password:password,usageID:usageID,afterRefresh:nil)
    }
    func refresh() {
        if showingSnapshot { restore { _ in } }
        else { load(location,reset:false) }
    }
    private func restore(_ then:@escaping (Browser)->Void) {
        do { try reconnect(then:then) }
        catch { refreshNote = error.localizedDescription }
    }
    func reconnect(then:@escaping (Browser)->Void = { _ in }) throws {
        guard !loading,let link = location.fileLink else { return }
        try connect(link.host,path:location.path,auth:link.auth,password:"",usageID:nil,afterRefresh:showingSnapshot ? then : nil)
    }
    private func connect(_ host:Host,path:String,auth:SFTPAuth,password:String,usageID:UUID?,afterRefresh:((Browser)->Void)?) throws {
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
        if afterRefresh != nil {
            func rebound(_ old:Location) -> Location? {
                guard old.fileLink === location.fileLink else { return nil }
                var fresh = next
                fresh.path = old.path
                return fresh
            }
            previous = previous.compactMap(rebound)
            nextLocations = nextLocations.compactMap(rebound)
        } else {
            previous = []
            nextLocations = []
        }
        location = next
        initialDraft = nil
        selection = []
        if afterRefresh == nil { clearListing() }
        sessionDetail = ""
        error = ""
        reveal = nil
        loading = true
        ActivityLog.shared.record(.files,"Connecting to file server",next.logTarget)
        link.run.changed = { [weak self,weak link] phase in
            guard let self,let link,self.location.fileLink === link else { return }
            switch phase {
            case .running:
                self.idle = SFTPIdleChannel()
                link.idle = self.idle
                self.loading = false
                self.load(self.location,reset:afterRefresh == nil,usageID:usageID,afterRefresh:afterRefresh)
            case .failed,.stopped:
                self.sessionDetail = self.idle?.diagnostics ?? ""
                self.idle = nil
                ActivityLog.shared.record(.files,"File session closed",self.location.logTarget,phase == .failed ? .failed : .stopped)
                self.listing?.cancel()
                self.listing = nil
                self.loading = false
                let message = link.run.message
                if message.split(whereSeparator: \.isNewline).contains(where: {
                    $0.hasPrefix("Received disconnect from ") && $0.trimmingCharacters(in:.whitespaces).hasSuffix(":11:")
                }) {
                    self.error = "The server ended this SFTP session."
                } else {
                    self.error = message.isEmpty ? "The file connection closed." : message
                }
                if afterRefresh != nil && self.lastListing != nil && self.sessionDetail.isEmpty {
                    self.refreshNote = self.error
                }
            default: break
            }
        }
    }
    private func clearListing() {
        lastListing = nil
        sessionDetail = ""
        rows = []
        filter = ""
    }
    private func display(_ entries:[Entry]) {
        rows = entries
        lastListing = location.fileLink == nil ? nil : Date()
        sessionDetail = ""
    }
    func endWorkspace() {
        listing?.cancel()
        listing = nil
        loading = false
        previous.removeAll()
        nextLocations.removeAll()
        // Release this pane's link without tearing it out from under an
        // independent editor. FileLink stops its SSH process on last release.
        selection.removeAll()
        clearListing()
        error = ""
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
        guard ready,location == destination else { return }
        let control = beginListing()
        let hidden = showHidden
        Task {
            guard let entries = try? await Task.detached(operation:{ try destination.list(control:control,hidden:hidden) }).value,
                  listing === control, !loading, location == destination else { return }
            listing = nil
            display(entries)
            selection.formIntersection(entries.map(\.id))
            if selection.isEmpty && filter.isEmpty { reveal = highlight }
        }
    }
    func load(_ next: Location,reset:Bool = true, highlighting:Data? = nil,usageID:UUID? = nil,afterRefresh:((Browser)->Void)? = nil) {
        guard !loading else { return }
        if let link = next.fileLink,link.run.phase != .running { return }
        let retainListing = lastListing != nil && next == location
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
        if !retainListing { clearListing() }
        error = ""
        loading = true
        Task {
            let result = await Task.detached { try next.list(control:control,hidden:hidden) }.result
            guard listing === control else { return }
            listing = nil
            do {
                display(try result.get())
                if let usageID { ConnectionArrangement.record(usageID) }
                if next.provider != .local {
                    ActivityLog.shared.record(.files,reset ? "Opened file location" : "Loaded folder",next.logTarget,.success)
                }
            } catch {
                self.error = error.localizedDescription
                if retainListing { refreshNote = self.error }
                ActivityLog.shared.record(.files,"Folder listing failed",next.logTarget,.failed)
            }
            loading = false
            if let highlighting, rows.contains(where:{ $0.id == highlighting }) {
                reveal = highlighting
            }
            if ready { afterRefresh?(self) }
        }
    }

}
