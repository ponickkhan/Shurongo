import SwiftUI

// One owner per native window. Only the active workspace mounts a view, but
// the window retains every workspace's PTYs, web views and file operations.
@MainActor final class ProjectSwitcher:ObservableObject {
    @Published private(set) var active:Tabs
    @Published private(set) var work:[Tabs]
    @Published var closing:Tabs?
    var windowWarnings:[String] {
        work.compactMap { tabs in
            let warnings = tabs.closingWarnings(windowClosed:true)
            return warnings.isEmpty ? nil : ([tabs.workspaceTitle] + warnings).joined(separator:"\n")
        }
    }
    private var history:[UUID] = []
    private var mounted = false
    private let store:ProjectStore

    init(store:ProjectStore? = nil) {
        let library = store ?? .shared
        self.store = library
        let home = Tabs(store:library)
        active = home
        work = [home]
        home.switcher = self
    }

    func mount(initial:UUID?) {
        guard !mounted else { return }
        mounted = true
        for tabs in work { register(tabs) }
        if let initial {
            if store.find(initial) != nil { open(initial) }
            else { active.selected = "Projects" }
        } else if !store.recovery.isEmpty { active.selected = "Projects" }
    }
    private func register(_ tabs:Tabs) {
        AppDelegate.workspaces.setObject(tabs.transfers,forKey:tabs)
    }
    private func create() -> Tabs {
        let tabs = Tabs(store:store)
        tabs.switcher = self
        work.append(tabs)
        if mounted { register(tabs) }
        return tabs
    }
    func find(_ project:UUID) -> Tabs? { work.first { $0.projectID == project } }
    func open(_ id:UUID) {
        guard let project = store.find(id) else { return }
        if let existing = find(id) {
            activate(existing)
        } else {
            let tabs = create()
            tabs.restoreProject(project)
            tabs.selected = "Project details"
            activate(tabs)
        }
    }
    func home() { activate(work.first { $0.projectID == nil } ?? create()) }

    func activate(_ next:Tabs) {
        guard work.contains(where:{ $0 === next }) else { return }
        if next !== active {
            let old = active
            #if OLONGHON_WORKSPACE
            WorkspaceInvestigation.shared.revoke(old.workspaceID)
            #endif
            history.removeAll { $0 == next.workspaceID || $0 == old.workspaceID }
            history.append(old.workspaceID)
            old.search.leaveWorkspace()
            old.searching = false
            next.railVisible = old.railVisible
            old.isForeground = false
            next.isForeground = true
            active = next
        }
        // The library is a way to switch, not a replacement for the pane
        // or Files view the user was working in before opening the library.
        if next.selected == "Projects",let previous = next.beforeLibrary {
            if let id = UUID(uuidString:previous) {
                if next.sessions.contains(where:{ $0.id == id }) { next.selected = previous }
                else if let first = next.sessions.first { next.selected = first.id.uuidString }
            } else { next.selected = previous }
        }
    }

    func requestClose(_ tabs:Tabs) {
        guard tabs.projectID != nil,work.contains(where:{ $0 === tabs }) else { return }
        if tabs.closeWarnings.isEmpty { close(tabs) }
        else { closing = tabs }
    }
    func close(_ tabs:Tabs) {
        guard tabs.projectID != nil,work.contains(where:{ $0 === tabs }) else { return }
        closing = nil
        if active === tabs {
            let inLibrary = tabs.selected == "Projects" || tabs.selected == "Project details"
            if let previous = history.reversed().compactMap({ id in work.first { $0.workspaceID == id } }).first {
                activate(previous)
            } else { home() }
            if inLibrary { active.selected = "Projects" }
        }
        history.removeAll { $0 == tabs.workspaceID }
        work.removeAll { $0 === tabs }
        finish(tabs)
    }

    private func finish(_ tabs:Tabs,windowClosed:Bool=false) {
        #if OLONGHON_WORKSPACE
        WorkspaceInvestigation.shared.revoke(tabs.workspaceID)
        if let project=tabs.projectID { SecurityBackground.shared.detach(project,owner:tabs.workspaceID,windowClosed:windowClosed) }
        #endif
        tabs.isForeground = false
        tabs.switcher = nil
        AppDelegate.workspaces.removeObject(forKey:tabs)
        store.closed(tabs.workspaceID)
        tabs.search.close(restore:false)
        tabs.sharing.stop()
        tabs.transfers.removeQueued()
        if tabs.transfers.busy { tabs.transfers.halt() }
        tabs.filePanes.forEach { $0.endWorkspace() }
        tabs.sessions.forEach { $0.stop() }
        TunnelManager.shared.close(tabs.workspaceID)
    }
    func shutdown() {
        guard mounted else { return }
        mounted = false
        for tabs in work { finish(tabs,windowClosed:true) }
    }
}

extension Tabs {
    var workspaceTitle:String {
        guard let projectID else { return "General" }
        return projectStore.find(projectID)?.name ?? "Unsaved project"
    }
    var closeWarnings:[String] { closingWarnings(windowClosed:false) }
    func closingWarnings(windowClosed:Bool)->[String] {
        var reasons:[String] = []
        #if OLONGHON_WORKSPACE
        if !windowClosed,security.watching,let projectID,SecurityBackground.shared.isLast(projectID) { reasons.append("Security watches will stop.") }
        #endif
        let terminals = sessions.filter { !$0.closed && $0.block == nil }.count
        if terminals > 0 {
            reasons.append("Closing \(terminals) active terminal\(terminals == 1 ? "" : "s") may interrupt running commands.")
        }
        if transfers.busy || transfers.current != nil || !transfers.queue.isEmpty {
            reasons.append("Transfers will stop. Open Transfers in Files to review and resume unfinished work.")
        }
        if sharing.active { reasons.append("File sharing will stop.") }
        if filePanes.contains(where:{ $0.location.fileLink?.run.phase.active == true }) {
            reasons.append("SFTP panes will disconnect. Open editors keep their own file access.")
        }
        let owned = TunnelManager.shared.runs.values.filter { $0.owner == workspaceID && $0.active }
        if owned.contains(where:{ $0.tunnel.keepRunning != true }) {
            reasons.append("Tunnels started here will stop unless Keep running is enabled.")
        }
        if owned.contains(where:{ $0.tunnel.keepRunning == true }) {
            reasons.append("Connected tunnels with Keep running enabled stay in the menu bar.")
        }
        return reasons
    }
}


struct WorkspacePicker:View {
    @ObservedObject var projects:ProjectSwitcher
    @EnvironmentObject private var tabs:Tabs
    @State private var showing = false

    var body:some View {
        Button { showing.toggle() } label: {
            HStack(spacing:8) {
                Image(systemName:tabs.projectID == nil ? "house" : "square.stack.3d.up")
                    .font(.system(size:15,weight:.medium)).foregroundStyle(Ink.mint)
                ViewThatFits(in:.horizontal) {
                    Text(tabs.workspaceTitle).font(.system(size:14,weight:.semibold)).fixedSize()
                    if let split = tabs.workspaceTitle.range(of:" · ") {
                        VStack(alignment:.leading,spacing:0) {
                            Text(String(tabs.workspaceTitle[..<split.lowerBound])).font(.system(size:13,weight:.semibold))
                            Text(String(tabs.workspaceTitle[split.upperBound...])).font(.system(size:11)).foregroundStyle(Ink.quiet)
                        }.lineLimit(1)
                    } else {
                        Text(tabs.workspaceTitle).font(.system(size:12,weight:.medium))
                            .lineLimit(2).multilineTextAlignment(.leading).truncationMode(.middle)
                    }
                }
                Spacer(minLength:0)
                Image(systemName:"chevron.up.chevron.down").font(.system(size:11,weight:.medium)).foregroundStyle(Ink.quiet)
            }.foregroundStyle(Ink.white)
                .contentShape(Rectangle())
        }.buttonStyle(WorkspacePickerStyle(open:showing)).help("Switch workspace · "+tabs.workspaceTitle)
            .accessibilityLabel("Switch workspace, "+tabs.workspaceTitle)
            .popover(isPresented:$showing,arrowEdge:.bottom) {
                WorkspaceList(projects:projects) { showing = false }
            }
    }
}

struct WorkspaceList:View {
    @ObservedObject var projects:ProjectSwitcher
    let dismiss:()->Void
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""
    private var tabs:Tabs { projects.active }
    private func matches(_ name:String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }
    private func choose(_ item:Project?) {
        let separate = NSApp.currentEvent?.modifierFlags.contains(.command) == true
        dismiss()
        guard let item else { projects.home(); return }
        if separate { openWindow(id:"project",value:ProjectWindow(id:item.id)) }
        else { projects.open(item.id) }
    }
    var body:some View {
        let open = projects.work.filter { $0.projectID != nil && matches($0.workspaceTitle) }
        let saved = tabs.projectStore.ordered.filter { projects.find($0.id) == nil && matches($0.name) }
        let groups = (open.isEmpty ? 0 : 1) + (saved.isEmpty ? 0 : 1)
        let rows = open.count + saved.count + (matches("General") ? 1 : 0)
        VStack(alignment:.leading,spacing:8) {
            WorkspaceFilter(hint:"Find or create a project",text:$query) {
                    if query.isEmpty { return }
                    if matches("General") { choose(nil) }
                    else if let first = projects.work.first(where:{ $0.projectID != nil && matches($0.workspaceTitle) }), let item = tabs.projectStore.find(first.projectID) { choose(item) }
                    else if let first = tabs.projectStore.ordered.first(where:{ matches($0.name) }) { choose(first) }
                    else { createProject() }
                }
            ScrollView {
                VStack(alignment:.leading,spacing:2) {
                    if matches("General") { row(nil) }
                    if !open.isEmpty {
                        group("Open")
                        ForEach(open,id:\.workspaceID) { workspace in
                            if let item = tabs.projectStore.find(workspace.projectID) { row(item) }
                        }
                    }
                    if !saved.isEmpty {
                        group("Saved")
                        ForEach(saved) { item in row(item) }
                    }
                    if !matches("General") && open.isEmpty && saved.isEmpty { Text("No matching projects").foregroundStyle(Ink.quiet).padding(10) }
                }
            }.scrollBounceBehavior(.basedOnSize).frame(height:CGFloat(min(280,max(40,rows*32+groups*25))))
            Divider()
            Button { dismiss(); tabs.newLocalTab() } label: { action("New local session","plus.rectangle") }
            Button {
                dismiss()
                tabs.hostSearch = ""
                tabs.hostGroup = nil
                tabs.favoritesOnly = false
                tabs.hostService = "SSH"
                tabs.addingSSH = true
                tabs.selected = "Connections"
            } label: { action("Add SSH host…","network") }
            Divider()
            Button { dismiss(); tabs.selected = "Projects" } label: { action("All projects","rectangle.stack") }
            Button(action:createProject) {
                action(query.isEmpty ? "New project…" : "Create “"+query+"”…","plus")
            }
            if let item = tabs.projectStore.find(tabs.projectID) {
                Button { dismiss(); tabs.editingProject = item } label: { action("Edit project…","pencil") }
                Button { dismiss(); projects.requestClose(tabs) } label: { action("Close project","xmark") }
            }
        }.buttonStyle(SidebarStyle()).padding(10).frame(width:304).formSurface()
    }
    private func createProject() {
        dismiss()
        tabs.editingProject = Project(name:query.trimmingCharacters(in:.whitespacesAndNewlines))
    }
    private func group(_ name:String) -> some View {
        Text(name).font(.caption.weight(.medium)).foregroundStyle(Ink.quiet).padding(.leading,10).padding(.top,6)
    }
    private func action(_ title:String,_ symbol:String) -> some View {
        HStack(spacing:9) {
            Image(systemName:symbol).frame(width:17).foregroundStyle(Ink.quiet)
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength:2)
        }.padding(.horizontal,10).frame(height:30).contentShape(Rectangle())
    }
    private func row(_ item:Project?) -> some View {
        let active = item?.id == tabs.projectID
        return Button { choose(item) } label: {
            HStack(spacing:2) {
                action(item?.name ?? "General",item == nil ? "house" : item?.pinned == true ? "pin" : "square.stack.3d.up")
                if active { Image(systemName:"checkmark").foregroundStyle(Ink.mint).padding(.trailing,10) }
            }.background(active ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                .contentShape(Rectangle())
        }.help(item.map { $0.name+" · ⌘-click for a new window" } ?? "General workspace")
    }
}
