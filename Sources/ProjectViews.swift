import SwiftUI

struct ProjectWindow:Hashable,Codable {
    let id:UUID
    // Opening the same project twice must not reuse a window with live sessions.
    var instance = UUID()
}

struct ClosedProjectTab {
    let pane:ProjectTerminal
    let index:Int
    let partner:UUID?
    let stacked:Bool
    var slot:UUID?
}

extension Tabs {
    func projectDraft(catalog:ProjectCatalog = .current()) -> Project {
        var draft = projectStore.find(projectID) ?? Project(name:"")
        draft.terminals = sessions.map(\.layout)
        draft.stacked = stacked
        draft.selected = sessions.firstIndex { $0.id == lastTerminal }
        draft.focused = draft.selected.flatMap { index in
            let pane = search.active(sessions[index])
            return sessions.firstIndex { $0 === pane }
        }
        draft.splits = []
        for (i,session) in sessions.enumerated() {
            guard let other = partner(session),let j = sessions.firstIndex(where:{ $0 === other }),i < j else { continue }
            draft.splits.append(.init(first:i,second:j))
        }
        draft.folders = projectFolders
        for tab in fileTabs {
            for side in [ProjectFolder.Side.left,.right] {
                let pane = tab.pane(side)
                guard pane.visited,let folder = ProjectFolder(side:side,location:pane.location,target:pane.projectTarget),
                      !draft.folders.contains(where:{ $0.sameLocation(as:folder) }) else { continue }
                // Files opens the companion pane locally by default.
                if folder.target == nil && draft.folders.contains(where:{ $0.side == side }) { continue }
                draft.folders.append(folder)
            }
        }
        draft.tunnels = projectTunnels
        for item in catalog.tunnels where TunnelManager.shared.runs[item.id]?.owner == workspaceID &&
            !draft.tunnels.contains(where:{ $0.id == item.id }) {
            draft.tunnels.append(.tunnel(item,hosts:catalog.hosts))
        }
        return draft
    }

    func associate(_ project:Project) {
        #if OLONGHON_WORKSPACE
        if projectID != project.id {
            if let old=projectID { SecurityBackground.shared.detach(old,owner:workspaceID,windowClosed:false) }
            security=SecurityBackground.shared.attach(project.id,owner:workspaceID)
        }
        #endif
        projectID = project.id
        projectStore.opened(project.id,in:workspaceID)
        applyOpeningLayout(project)
    }

    func restoreProject(_ project:Project) {
        guard project.valid,sessions.isEmpty else { return }
        associate(project)
        if let lastTerminal { selected = lastTerminal.uuidString }
        else { selected = "Project details" }
    }

    // Match each occurrence once. Two tabs can legitimately use the same host.
    // Editing the saved layout never terminates a live session.
    func applyOpeningLayout(_ project:Project) {
        guard project.id == projectID,project.valid else { return }
        let current = selected
        let priorFocus = search.selectedPane
        var remaining = sessions
        let saved = project.terminals.map { pane -> Session in
            let session:Session
            if let index = remaining.firstIndex(where:{ ($0.projectPane ?? $0.layout) == pane }) {
                session = remaining.remove(at:index)
            } else { session = Session(restoring:pane) }
            session.owner = self
            session.projectPane = pane
            return session
        }
        let extra = remaining.filter { $0.projectPane == nil || $0.dormant == nil }
        extra.forEach { $0.projectPane = nil }
        sessions.forEach { separate($0) }
        sessions = saved + extra
        stacked = project.stacked
        for split in project.splits { pair(saved[split.first],saved[split.second]) }
        if let i = project.selected ?? saved.indices.first {
            lastTerminal = saved[i].id
            search.restorePane(saved[project.focused ?? i])
        } else { lastTerminal = extra.first?.id }
        if UUID(uuidString:current) != nil {
            if let priorFocus,sessions.contains(where:{ $0 === priorFocus }) { showProjectTab(priorFocus) }
            else { selected = "Project details" }
        }
    }

    func reopenTab() {
        guard !closedTabs.isEmpty else { return }
        let tab = closedTabs.removeFirst()
        if let id = tab.slot {
            if let current = sessions.first(where:{ $0.id == id }) { showProjectTab(current) }
            return
        }
        let placeholder = Session(restoring:tab.pane)
        placeholder.owner = self
        sessions.insert(placeholder,at:min(tab.index,sessions.count))
        if let partner = sessions.first(where:{ $0.id == tab.partner }),pairs[partner.id] == nil {
            if pairs.isEmpty { stacked = tab.stacked }
            pair(placeholder,partner)
        }
        selected = placeholder.id.uuidString
        search.restorePane(placeholder)
    }

    // Replacing a process must not reorder a split or steal focus from a different pane.
    func install(_ new:Session,in old:Session,focus:Bool) {
        guard let index = sessions.firstIndex(where:{ $0 === old }) else { return }
        let sibling = partner(old)
        let primary = sibling.flatMap { isSplitLead($0) ? $0 : nil }
        let wasExpanded = expandedPane && (search.selectedPane === old || search.selectedPane === sibling)
        let wasSelected = selected == old.id.uuidString
        let pane = search.selectedPane
        let lead = lastTerminal
        separate(old)
        closedTabs.removeAll { $0.slot == old.id }
        new.owner = self
        new.projectPane = old.projectPane
        if new.layout == old.layout { new.returnTab = old.returnTab }
        sessions[index] = new
        if let primary { pair(primary,new) }
        else if let sibling { pair(new,sibling) }
        if lead == old.id { lastTerminal = new.id }
        if focus || wasSelected { selected = (primary ?? new).id.uuidString }
        if focus || pane === old { search.restorePane(new) }
        if wasExpanded && !expandedPane && sibling != nil { toggleExpandedPane() }
    }
    func repairPane(_ old:Session,host:Host) {
        guard old.closed else { return }
        let next = ProjectTerminal.ssh(.ssh(host))
        if old.projectPane != nil { old.projectPane = next }
        install(Session(restoring:next),in:old,focus:true)
    }
    func startPane(_ old:Session,catalog:ProjectCatalog,focus:Bool,resumeFolder:String? = nil) throws -> Session {
        guard old.closed,let pane = old.projectPane ?? old.dormant,sessions.contains(where:{ $0 === old }) else {
            throw Failure("The tab changed. Review it before connecting.")
        }
        let new:Session
        switch pane {
        case .local(let path,let studio):
            try ProjectLaunch.validateDirectory(path)
            new = try Session(host:nil,path:path,studio:studio)
        case .ssh(let link):
            guard let host = catalog.host(link) else {
                throw Failure("This SSH host is missing or changed. Choose a saved host before connecting.")
            }
            new = try Session(host:host,fromFile:link.fileStart,resumeFolder:resumeFolder)
            ActivityLog.shared.record(.ssh,"Connecting",host.logTarget)
        }
        install(new,in:old,focus:focus)
        record(new)
        return new
    }
    func activateProjectPane(_ old:Session) {
        do { _ = try startPane(old,catalog:.current(),focus:true) }
        catch { issue = error.localizedDescription }
    }
    func showProjectTab(_ session:Session) {
        guard sessions.contains(where:{ $0 === session }) else { return }
        reveal(session)
        search.restorePane(session)
    }

    func fileTab(showing folder:ProjectFolder) -> FileTab? {
        fileTabs.first { $0.left.showing(folder) || $0.right.showing(folder) }
    }

    // From Overview, preserve a different remote session. From a pane menu,
    // the user explicitly chose which pane to change.
    func openProjectFolder(_ folder:ProjectFolder,in side:ProjectFolder.Side? = nil) {
        guard projectFolders.contains(folder) else { issue = "This shortcut changed. Choose the folder again."; return }
        let catalog = ProjectCatalog.current()
        if let target = folder.target,!catalog.available(target) {
            issue = "This file connection changed. Choose a replacement in Edit locations."
            return
        }
        if side == nil,let tab = fileTab(showing:folder) { selectFileTab(tab); return }
        let original = currentFileTab.pane(side ?? folder.side)
        if original.showing(folder) { selected = "Files"; return }
        // Publish a new tab only after login setup succeeds. Cancelling an S3
        // prompt must leave the current tab, selection and destination intact.
        let pending = side == nil && (original.loading || original.location.provider != .local) ? FileTab() : nil
        let browser = pending?.pane(folder.side) ?? original
        guard !browser.loading else { issue = "Wait for the current folder to load."; return }
        if let target = folder.target {
            if let host = catalog.host(target) {
                do { try browser.browse(host,folder:folder.path,usageID:host.id); showFiles(opening:pending) }
                catch { issue = error.localizedDescription }
            } else if let entry = folder.resolved(in:catalog) {
                openFiles(entry,in:browser,opening:pending,source:target)
            } else { issue = "Choose a saved file connection before browsing." }
        } else {
            browser.load(Location(path:folder.path))
            showFiles(opening:pending)
        }
    }
}

extension Browser {
    func showing(_ folder:ProjectFolder) -> Bool {
        guard visited,(loading || ready),location.path == folder.path else { return false }
        guard let target = folder.target else { return location.provider == .local }
        return projectTarget?.matches(target) == true && location.bucket == folder.bucket
    }
}

struct ProjectConsole:View {
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject var session:Session
    let pane:ProjectTerminal
    @AppStorage("savedHosts.v1") private var hosts = Data()
    private var servers:[Host] { (try? JSONDecoder().decode([Host].self,from:hosts)) ?? [] }
    var body:some View {
        VStack(spacing:10) {
            let focused = tabs.search.selectedPane === session
            let catalog = ProjectCatalog(hosts:servers,files:[],tunnels:[])
            switch pane {
            case .local(let path,_):
                heading(pane.title,path,focused)
                start("Open shell")
            case .ssh(let target):
                if let host = catalog.host(target) {
                    heading(host.title,host.port.isEmpty ? host.address : host.endpointID,focused)
                    if let path = target.fileStart {
                        Label(path,systemImage:"folder").lineLimit(1).truncationMode(.middle).help(path)
                    } else if let rule = host.forwarding {
                        Text("SSH also forwards "+rule.listen+" → "+rule.destination+":"+rule.port)
                            .font(.callout).foregroundStyle(Ink.warning).lineLimit(1).help(rule.destination)
                    }
                    start("Connect")
                } else {
                    heading(target.name,"Missing or changed SSH host",focused)
                    Menu("Choose saved host") {
                        ForEach(servers) { host in
                            Button(host.title+" · "+host.projectAddress) { tabs.repairPane(session,host:host) }
                        }
                        Divider()
                        Button("Manage connections…") { tabs.selected = "Connections" }
                    }.fixedSize()
                    Text("Save the project to keep a replacement.").font(.caption).foregroundStyle(Ink.quiet)
                }
            }
        }.padding(12).frame(minWidth:310,maxWidth:.infinity,minHeight:135,maxHeight:.infinity)
            .contentShape(Rectangle()).onTapGesture { tabs.selectTerminal(session) }
    }
    private func heading(_ title:String,_ detail:String,_ focused:Bool) -> some View {
        VStack(spacing:5) {
            HStack(spacing:8) {
                Image(systemName:"terminal").foregroundStyle(focused ? Ink.mint : Ink.quiet)
                Text(title).font(.system(size:17,weight:.semibold)).foregroundStyle(Ink.white).help(title)
                EnvironmentMark(value:pane.environment)
            }.accessibilityValue("Disconnected")
            Text(detail).font(.system(size:13,design:.monospaced)).foregroundStyle(Ink.quiet).help(detail)
        }.lineLimit(1).truncationMode(.middle)
    }
    private func start(_ label:String) -> some View {
        Button(label) { tabs.activateProjectPane(session) }.buttonStyle(ActionStyle(primary:tabs.search.selectedPane === session))
    }
}

struct ProjectsView:View {
    @ObservedObject var projects:ProjectSwitcher
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.openWindow) private var openWindow
    @AppStorage("projects.cards") private var cards = true
    @AppStorage("savedHosts.v1") private var hosts = Data()
    @AppStorage("vault.connections.v1") private var files = Data()
    @AppStorage(Tunnel.storage) private var tunnels = Data()
    @State private var rename:Project?
    @State private var name = ""
    @State private var deleting:Project?
    @State private var launch:ProjectLaunch?
    @State private var query = ""
    private var store:ProjectStore { tabs.projectStore }
    private var catalog:ProjectCatalog {
        ProjectCatalog(hosts:(try? JSONDecoder().decode([Host].self,from:hosts)) ?? [],
                       files:(try? JSONDecoder().decode([SavedConnection].self,from:files)) ?? [],
                       tunnels:Tunnel.decode(tunnels))
    }
    private func open(_ project:Project,separate:Bool = false) {
        if separate || NSApp.currentEvent?.modifierFlags.contains(.command) == true {
            openWindow(id:"project",value:ProjectWindow(id:project.id))
        } else {
            projects.open(project.id)
            projects.find(project.id)?.selected = "Project details"
        }
    }
    private func change(_ action:() throws -> Void) {
        do { try action() } catch { tabs.issue = error.localizedDescription }
    }
    var body:some View {
        let details = tabs.selected == "Project details" ? store.find(tabs.projectID) : nil
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                if let details {
                    ProjectHeading(item:details,catalog:catalog,actions:options(details)) { launch = $0 }
                } else {
                    PageHeading("Projects","square.stack.3d.up").fixedSize()
                    Spacer()
                    if !store.projects.isEmpty {
                        SearchBox(text:$query,hint:"Find project")
                        DirectoryLayout(cards:$cards)
                    }
                    if tabs.projectID == nil {
                        RowAction("Save layout…","square.and.arrow.down",size:33) { tabs.saveProject = true }
                    }
                    RowAction("New project","plus",size:33) { tabs.editingProject = Project(name:"") }
                }
            }
            if store.unreadable { Text("The project library couldn’t be read. Your saved layouts are unchanged.").foregroundStyle(Ink.warning) }
            if let details {
                ScrollView { ProjectOverview(item:details,catalog:catalog).padding(.top,4) }.scrollBounceBehavior(.basedOnSize)
            } else if store.projects.isEmpty {
                ProjectPlaceholder(title:"Create your first project",subtitle:"Group terminals, folders and tunnels with New project.\nUse Save layout to keep your current workspace.")
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:16) {
                        ForEach(store.ordered.filter { store.recovery.contains($0.id) }) { item in
                            HStack {
                                Label("Reopen "+item.name+" after interruption?",systemImage:"arrow.counterclockwise")
                                Spacer()
                                Button("Dismiss") { store.dismissRecovery(item.id) }
                                Button("Review") { open(item) }.buttonStyle(ActionStyle(primary:false))
                            }.padding(14).surface()
                        }
                        let list = store.ordered.filter { item in
                            query.isEmpty || item.name.localizedCaseInsensitiveContains(query) ||
                            item.links.contains { $0.name.localizedCaseInsensitiveContains(query) }
                        }
                        if list.isEmpty { EmptyResults(title:"No matching projects") { query = "" } }
                        group("Open in this window",list.filter { projects.find($0.id) != nil })
                        group("Saved projects",list.filter { projects.find($0.id) == nil })
                    }
                }
            }
        }.pageInsets().background(Ink.canvas)
        .sheet(item:$launch) { plan in ProjectLaunchSheet(tabs:tabs,plan:plan) }
        .alert("Rename project",isPresented:Binding(get:{ rename != nil },set:{ if !$0 { rename = nil } }),presenting:rename) { item in
            TextField("Project name",text:$name)
            Button("Cancel",role:.cancel) {}
            Button("Rename") { var next = item; next.name = name; change { try store.save(next) } }
        }
        .alert("Delete saved project?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),presenting:deleting) { item in
            Button("Cancel",role:.cancel) {}
            Button("Delete project",role:.destructive) {
                change { try store.delete(item.id) }
            }
        } message: { item in Text("Delete “"+item.name+"” from Projects? Its watch history, rules, baselines and notification destinations will be removed. Your files, connections, tunnel rules and SSH keys will stay in place.") }
    }

    @ViewBuilder private func group(_ title:String,_ items:[Project]) -> some View {
        if !items.isEmpty {
            Text(title).font(.headline).foregroundStyle(Ink.quiet)
            LazyVGrid(columns:directoryColumns(cards),spacing:10) {
                ForEach(items) { project in row(project) }
            }
        }
    }
    @ViewBuilder private func closeButton(_ item:Project) -> some View {
        if let workspace = projects.find(item.id) {
            Button("Close") { projects.requestClose(workspace) }
                .buttonStyle(.plain).foregroundStyle(Ink.quiet).fixedSize()
                .help("Close "+item.name+" in this window. The saved project stays in your library.")
        }
    }
    private func row(_ item:Project) -> some View {
        let review = item.needsReview(in:catalog)
        let action = projects.find(item.id) == nil ? "Open" : "Overview"
        return VStack(alignment:.leading,spacing:13) {
            HStack(spacing:10) {
                if !cards { ProjectGlyph(project:item) }
                Button { open(item) } label: {
                    HStack(spacing:6) {
                        Text(item.name).font(.system(size:15,weight:.semibold))
                        if item.pinned { Image(systemName:"pin.fill").font(.caption).foregroundStyle(Ink.quiet) }
                        Spacer(minLength:0)
                    }.lineLimit(1).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open "+item.name+" · ⌘-click for a new window")
                if !cards {
                    details(item,review)
                    Button(action) { open(item) }.buttonStyle(ActionStyle(primary:false))
                }
                if projects.find(item.id) != nil {
                    closeButton(item)
                } else {
                    Button { tabs.editingProject = item } label: {
                        Image(systemName:"pencil").frame(width:28,height:28).contentShape(Rectangle())
                    }.buttonStyle(SidebarStyle()).help("Edit project").accessibilityLabel("Edit "+item.name)
                }
                options(item)
            }
            if cards {
                Button { open(item) } label: {
                    ProjectThumbnail(item:item)
                }.buttonStyle(.plain).help("Open here · ⌘-click for a new window")
                HStack {
                    details(item,review)
                    Spacer(minLength:0)
                    Button { open(item) } label: {
                        Label(action,systemImage:"arrow.right").font(.callout.weight(.medium))
                    }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }
            }
        }.padding(16).directoryPanel()
            .contextMenu { projectActions(item) }
    }
    @ViewBuilder private func details(_ item:Project,_ review:Bool) -> some View {
        if review {
            Button { tabs.editingProject = item } label: {
                Label("Review connections",systemImage:"exclamationmark.circle")
            }.buttonStyle(.plain).foregroundStyle(Ink.warning)
        } else {
            HStack(spacing:14) {
                if !item.terminals.isEmpty { Label(String(item.terminals.count),systemImage:"terminal").help("Terminal tabs") }
                if !item.folders.isEmpty { Label(String(item.folders.count),systemImage:"folder").help("File locations") }
                if !item.tunnels.isEmpty { Label(String(item.tunnels.count),systemImage:"arrow.left.arrow.right").help("Tunnels") }
            }.font(.callout).foregroundStyle(Ink.quiet).accessibilityElement(children:.ignore).accessibilityLabel(item.summary)
        }
    }
    private func options(_ item:Project) -> some View {
        Menu { projectActions(item) } label: { Image(systemName:"ellipsis") }.rowOptions(item.name)
    }
    @ViewBuilder private func projectActions(_ item:Project) -> some View {
        let pin = item.pinned ? "Unpin" : "Pin"
        Group {
            Button("Open in New Window") { open(item,separate:true) }
            if tabs.projectID == item.id { Button("Save current layout…") { tabs.saveProject = true } }
            if let open = projects.find(item.id) {
                Button("Close project") { projects.requestClose(open) }
            }
            Divider()
            Button("Edit project…") { tabs.editingProject = item }
            Button(pin) { var next = item; next.pinned.toggle(); change { try store.save(next) } }
            Button("Rename…") { name = item.name; rename = item }
            Button("Duplicate") { change { try store.duplicate(item) } }
            Divider()
            if store.isOpen(item.id) {
                Button("Close in all windows to delete") {}.disabled(true)
            } else {
                Button("Delete saved project…",role:.destructive) { deleting = item }
            }
        }
    }
}

private struct ProjectHeading<Actions:View>:View {
    @EnvironmentObject private var tabs:Tabs
    let item:Project
    let catalog:ProjectCatalog
    let actions:Actions
    let review:(ProjectLaunch)->Void

    var body:some View {
        let running = tabs.sessions.filter { !$0.closed && $0.phase != .disconnecting }
        let active = item.tunnels.filter { TunnelManager.shared.active($0.id) }
        let connected = running.filter { $0.phase == .connected }.count
        let files = tabs.fileTabs.filter { $0.left.visited || $0.right.visited }.count
        let status = [
            connected > 0 ? "\(connected) " + (connected == 1 ? "terminal" : "terminals") : nil,
            running.count > connected ? "\(running.count - connected) connecting" : nil,
            active.isEmpty ? nil : "\(active.count) " + (active.count == 1 ? "tunnel" : "tunnels"),
            files > 0 ? "\(files) " + (files == 1 ? "file tab" : "file tabs") : nil
        ].compactMap { $0 }.joined(separator:" · ")
        let summary = [
            tabs.sessions.isEmpty ? nil : "\(tabs.sessions.count) " + (tabs.sessions.count == 1 ? "terminal" : "terminals"),
            item.folders.isEmpty ? nil : "\(item.folders.count) " + (item.folders.count == 1 ? "location" : "locations"),
            item.tunnels.isEmpty ? nil : "\(item.tunnels.count) " + (item.tunnels.count == 1 ? "tunnel" : "tunnels")
        ].compactMap { $0 }.joined(separator:"  ·  ")
        let canStart = tabs.sessions.contains { $0.closed && $0.projectPane != nil } || active.count < item.tunnels.count
        return HStack(spacing:14) {
            Button { tabs.selected = "Projects" } label: {
                Image(systemName:"square.stack.3d.up.fill")
                    .symbolRenderingMode(.hierarchical).font(.system(size:30,weight:.medium))
                    .foregroundStyle(Ink.mint).frame(width:54,height:54)
                    .background(Ink.highlight,in:RoundedRectangle(cornerRadius:15))
            }.buttonStyle(.plain).help("All projects").accessibilityLabel("All projects")
            VStack(alignment:.leading,spacing:5) {
                HStack(spacing:5) {
                    Text(item.name).font(.system(size:27,weight:.semibold)).tracking(-0.55).lineLimit(1).help(item.name)
                    actions
                }
                HStack(spacing:7) {
                    if connected > 0 || !active.isEmpty { Circle().fill(Ink.live).frame(width:6,height:6) }
                    Text(status.isEmpty ? summary : status)
                }.lineLimit(1).font(.system(size:13)).foregroundStyle(Ink.quiet)
            }
            Spacer(minLength:0)
            HStack(spacing:8) {
                if let first = running.first {
                    if canStart {
                        RowAction("Start additional terminals or tunnels…","plus.rectangle.on.rectangle",size:34) {
                            review(ProjectLaunch(project:item,tabs:tabs,catalog:catalog))
                        }.foregroundStyle(Ink.mint).surface(9)
                    }
                    Button {
                        let primary = tabs.sessions.first { $0.id == tabs.lastTerminal }
                        let last = primary.map { tabs.search.active($0) }
                        tabs.showProjectTab(last.flatMap { running.contains($0) ? $0 : nil } ?? first)
                    } label: { Image(systemName:"arrow.up.right").frame(width:34,height:34).contentShape(Rectangle()) }
                        .buttonStyle(SidebarStyle()).help("Return to the last active terminal").accessibilityLabel("Resume terminal")
                } else if canStart {
                    RowAction(active.isEmpty ? "Start workspace…" : "Start more…",active.isEmpty ? "power" : "plus.rectangle.on.rectangle",size:34) {
                        review(ProjectLaunch(project:item,tabs:tabs,catalog:catalog))
                    }.foregroundStyle(Ink.mint)
                } else if !item.folders.isEmpty {
                    RowAction("Open Files","folder",size:34) { tabs.selected = "Files" }
                }
            }.fixedSize()
        }.padding(.vertical,6)
    }
}

private struct ProjectOverview:View {
    @EnvironmentObject private var tabs:Tabs
    let item:Project
    let catalog:ProjectCatalog
    @State private var editor:ProjectEditor.Section?

    var body:some View {
        VStack(alignment:.leading,spacing:26) {
            #if OLONGHON_WORKSPACE
            AgentsShortcut(item:item)
            #endif
            if !tabs.sessions.isEmpty || !item.folders.isEmpty {
                HStack(alignment:.top,spacing:26) {
                    if !tabs.sessions.isEmpty { terminals }
                    if !item.folders.isEmpty { locations }
                }
            }
            if !item.tunnels.isEmpty {
                VStack(alignment:.leading,spacing:12) {
                    Text("Port forwarding").font(.headline)
                    VStack(spacing:0) {
                        ForEach(item.tunnels) { link in
                            if let tunnel = catalog.tunnel(link) {
                                TunnelRow(tunnel:tunnel,host:tunnel.server ?? catalog.hosts.first { $0.id == tunnel.hostID },
                                          edit:{ editor = .tunnels },context:.project(link))
                            } else {
                                HStack {
                                    Text(link.name).lineLimit(1)
                                    Spacer()
                                    Text("Missing or changed").foregroundStyle(Ink.warning)
                                    Button("Choose tunnel…") { editor = .tunnels }.buttonStyle(ActionStyle(primary:false))
                                }.padding(14)
                            }
                            if link.id != item.tunnels.last?.id { DirectoryDivider() }
                        }
                    }.directoryPanel()
                }
            }
        }.frame(maxWidth:.infinity,alignment:.topLeading)
        .sheet(item:$editor) { section in
            ProjectEditor(tabs:tabs,project:item,section:section)
        }
    }

    private var terminals:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Terminals").font(.headline)
                Spacer()
                if !tabs.search.sources.isEmpty {
                    Button { tabs.search.open() } label: {
                        Label("Search logs",systemImage:"magnifyingglass").font(.callout)
                    }.buttonStyle(.plain).foregroundStyle(Ink.mint).help("Find across sessions · ⇧⌘F")
                }
            }.frame(height:22)
            ForEach(tabs.sessions) { session in
                if let other = tabs.partner(session) {
                    if tabs.isSplitLead(session) {
                        split(session,other)
                    }
                } else {
                    ProjectSessionRow(session:session,catalog:catalog).directoryPanel()
                }
            }
        }.frame(maxWidth:.infinity,alignment:.topLeading)
    }

    private func split(_ first:Session,_ second:Session) -> some View {
        let stacked = tabs.stacked
        let layout = stacked ? AnyLayout(VStackLayout(spacing:1)) : AnyLayout(HStackLayout(spacing:1))
        return VStack(spacing:0) {
            HStack(spacing:7) {
                Image(systemName:stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                Text(stacked ? "Stacked split" : "Side by side")
                Spacer()
                RowAction("Show both panes without starting a connection","arrow.up.right",size:24) {
                    tabs.showProjectTab(tabs.search.active(first))
                }
            }.font(.system(size:12,weight:.medium)).foregroundStyle(Ink.quiet)
                .padding(.horizontal,15).frame(height:36).background(Ink.subtle.opacity(0.65))
            layout {
                ProjectSessionRow(session:first,catalog:catalog,vertical:!stacked)
                ProjectSessionRow(session:second,catalog:catalog,vertical:!stacked)
            }.background(Ink.line)
        }.directoryPanel()
    }

    private var locations:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("File locations").font(.headline).frame(height:22)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:150),spacing:4)],spacing:4) {
                ForEach(item.folders) { folder in
                    ProjectFileRow(folder:folder,locations:item.folders,catalog:catalog,edit:{ editor = .files })
                }
            }.padding(6).directoryPanel()
        }.frame(maxWidth:.infinity,alignment:.topLeading)
    }
}

private struct ProjectFileRow:View {
    @EnvironmentObject private var tabs:Tabs
    let folder:ProjectFolder
    let locations:[ProjectFolder]
    let catalog:ProjectCatalog
    let edit:()->Void

    var body:some View {
        let missing = folder.target.map { !catalog.available($0) } ?? false
        let current = tabs.fileTab(showing:folder) != nil
        let verb = missing ? "Repair" : current ? "Show" : "Open"
        let source = folder.overviewSubtitle(in:locations)
        let hint = verb+" "+folder.providerName+" · "+folder.label
        return Button {
            if missing { edit() } else { tabs.openProjectFolder(folder) }
        } label: {
            VStack(spacing:4) {
                Image(systemName:"folder.fill").font(.system(size:43))
                    .foregroundStyle(Ink.mint.gradient).frame(width:54,height:50)
                    .overlay {
                        Image(systemName:folder.target == nil ? "laptopcomputer" : folder.symbol)
                            .font(.system(size:16,weight:.semibold)).foregroundStyle(Ink.canvas.opacity(0.68))
                            .offset(y:3)
                    }
                    .overlay(alignment:.bottomTrailing) {
                        if missing || current {
                            Image(systemName:missing ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(missing ? Ink.warning : Ink.live).background(Ink.panel,in:Circle())
                        }
                    }
                Text(folder.overviewName).font(.system(size:14,weight:.medium)).foregroundStyle(Ink.white)
                Text(missing ? "Repair connection" : source).font(.callout).foregroundStyle(missing ? Ink.warning : Ink.quiet)
            }.lineLimit(1).truncationMode(.middle).padding(.horizontal,8)
                .frame(maxWidth:.infinity).frame(height:132).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help(hint).accessibilityLabel(hint)
        .contextMenu {
            if !missing {
                Button("Open in left pane") { tabs.openProjectFolder(folder,in:.left) }
                Button("Open in right pane") { tabs.openProjectFolder(folder,in:.right) }
            }
            Button("Edit locations…",action:edit)
        }
    }
}

private struct ProjectSessionRow:View {
    @ObservedObject var session:Session
    let catalog:ProjectCatalog
    @EnvironmentObject private var tabs:Tabs
    var vertical = false
    private var info:(detail:String,verb:String,symbol:String) {
        if session.dormant == nil && session.closed { return (session.label,"Reconnect","arrow.clockwise") }
        switch session.dormant {
        case .ssh(let target):
            guard let host = catalog.host(target) else { return ("Missing or changed host","Repair","exclamationmark.triangle") }
            return host.forwarding == nil ? (host.projectAddress,"Connect","power") : (host.projectAddress,"Review","eye")
        case .local(let path,_): return (path,"Open","terminal")
        case nil: return (session.label,"Show","arrow.up.right")
        }
    }
    var body:some View {
        let style = vertical ? AnyLayout(VStackLayout(alignment:.leading,spacing:9)) : AnyLayout(HStackLayout(spacing:12))
        let action = info
        let live = session.phase == .connected
        let local = session.layout.environment == .local
        let production = session.layout.environment == .production
        let open = Button {
            tabs.showProjectTab(session)
            switch session.dormant {
            case .local: tabs.activateProjectPane(session)
            case .ssh(let target):
                if let host = ProjectCatalog.current().host(target),host.forwarding == nil { tabs.activateProjectPane(session) }
            case nil:
                if session.closed { tabs.restart(session,focus:true) }
            }
        } label: {
            style {
                Image(systemName:local ? "chevron.left.forwardslash.chevron.right" : "terminal")
                    .font(.system(size:18,weight:.medium)).foregroundStyle(live ? Ink.live : Ink.mint)
                    .frame(width:36,height:36).background(Ink.field,in:RoundedRectangle(cornerRadius:10))
                VStack(alignment:.leading,spacing:5) {
                    let titleLayout = vertical ? AnyLayout(VStackLayout(alignment:.leading,spacing:4)) : AnyLayout(HStackLayout(spacing:7))
                    titleLayout {
                        Text(session.title).font(.system(size:15,weight:.semibold)).foregroundStyle(Ink.white)
                        if !local { EnvironmentMark(value:session.layout.environment) }
                    }.frame(height:vertical ? 43 : nil,alignment:.topLeading)
                    Text(action.detail).font(.system(size:12,design:.monospaced)).foregroundStyle(Ink.quiet)
                        .truncationMode(.middle)
                }.lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
                HStack(spacing:5) {
                    if live { Circle().fill(Ink.live).frame(width:6,height:6) }
                    Image(systemName:action.symbol).font(.system(size:13,weight:.medium))
                        .foregroundStyle(action.symbol == "exclamationmark.triangle" ? Ink.warning : Ink.mint)
                        .frame(width:28,height:28)
                }.fixedSize()
            }.frame(maxWidth:.infinity,alignment:.leading)
                .frame(height:vertical ? 155 : 77).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(action.verb+" "+session.title+" · "+action.detail)
            .accessibilityLabel(action.verb+" "+session.title+(production ? " Production " : " ")+action.detail)
        return HStack(spacing:4) {
            open
            if !vertical && session.canEndSSH { EndSSHButton(session:session) }
        }.padding(.horizontal,15)
            .overlay(alignment:.topTrailing) {
                if vertical && session.canEndSSH {
                    EndSSHButton(session:session).padding(10)
                }
            }.modifier(DirectoryHover()).background(Ink.panel)
            .contextMenu {
                Button("Show tab") { tabs.showProjectTab(session) }
                if session.projectPane != nil {
                    Button("Edit saved terminals…") { tabs.editingProject = tabs.projectStore.find(tabs.projectID) }
                }
            }
    }
}

private struct ProjectGlyph:View {
    let project:Project
    var body:some View {
        let axis = project.stacked ? AnyLayout(VStackLayout(spacing:3)) : AnyLayout(HStackLayout(spacing:3))
        let split = project.splits.first { $0.first == project.selected || $0.second == project.selected }
        return VStack(spacing:3) {
            HStack(spacing:2) {
                ForEach(0..<min(max(1,project.terminals.count),5),id:\.self) { i in
                    Capsule().fill(i == (project.selected ?? 0) ? Ink.mint : Ink.quiet.opacity(0.35)).frame(height:3)
                }
            }
            axis {
                RoundedRectangle(cornerRadius:3).fill(Ink.highlight)
                    .overlay(Image(systemName:project.terminals.isEmpty ? project.folders.isEmpty ? "arrow.left.arrow.right" : "folder" : "chevron.right").font(.system(size:9,weight:.bold)).foregroundStyle(Ink.mint))
                if split != nil { RoundedRectangle(cornerRadius:3).fill(Ink.subtle) }
            }
        }.padding(5).frame(width:50,height:40).surface(8,color:Ink.field).accessibilityHidden(true)
    }
}

private struct ProjectThumbnail:View {
    let item:Project
    var body:some View {
        let lead = item.selected ?? 0
        let split = item.splits.first { $0.first == lead || $0.second == lead }
        let visible = split.map { [lead,$0.first == lead ? $0.second : $0.first] } ?? [lead]
        let axis = item.stacked ? AnyLayout(VStackLayout(spacing:4)) : AnyLayout(HStackLayout(spacing:4))
        return VStack(alignment:.leading,spacing:6) {
            if !item.terminals.isEmpty {
                HStack(spacing:4) {
                    ForEach(item.terminals.indices.prefix(3),id:\.self) { index in
                        Text(item.terminals[index].title).font(.system(size:11,weight:.medium)).lineLimit(1)
                            .padding(.horizontal,8).frame(height:21)
                            .foregroundStyle(lead == index ? Ink.white : Ink.quiet)
                            .background(lead == index ? Ink.subtle : Color.clear,in:RoundedRectangle(cornerRadius:5))
                    }
                    if item.terminals.count > 3 { Text("+\(item.terminals.count-3)").font(.caption).foregroundStyle(Ink.quiet) }
                }
                axis {
                    ForEach(visible,id:\.self) { index in
                        pane(item.terminals[index].title,"chevron.right",index == (item.focused ?? lead))
                    }
                }
            } else if !item.folders.isEmpty {
                HStack(spacing:4) {
                    ForEach(item.folders.prefix(2)) { folder in
                        VStack(alignment:.leading,spacing:6) {
                            Label(folder.target?.name ?? "On this Mac",systemImage:folder.target?.kind == .s3 ? "cloud" : "folder")
                                .font(.system(size:12,weight:.medium))
                            Text(folder.address)
                                .font(.system(size:11,design:.monospaced)).foregroundStyle(Ink.quiet)
                        }.lineLimit(1).truncationMode(.middle).padding(.horizontal,10)
                            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
                            .background(Ink.panel,in:RoundedRectangle(cornerRadius:5))
                    }
                }
            } else {
                ForEach(item.tunnels.prefix(3)) { link in pane(link.name,"arrow.left.arrow.right",false) }
            }
        }.padding(8).frame(maxWidth:.infinity).frame(height:120).surface(9,color:Ink.field).contentShape(Rectangle())
    }
    private func pane(_ label:String,_ symbol:String,_ focused:Bool) -> some View {
        HStack(spacing:6) {
            Image(systemName:symbol).font(.system(size:11,weight:.semibold))
            Text(label).font(.system(size:12,weight:.medium,design:.monospaced)).lineLimit(1)
        }.padding(.horizontal,10).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
            .foregroundStyle(focused ? Ink.mint : Ink.quiet)
            .background(focused ? Ink.highlight : Ink.panel,in:RoundedRectangle(cornerRadius:5))
    }
}
