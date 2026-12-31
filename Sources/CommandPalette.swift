import SwiftUI

struct CommandPalette:View {
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @AppStorage("savedHosts.v1") private var hosts = Data()
    @AppStorage("vault.connections.v1") private var files = Data()
    @AppStorage(Tunnel.storage) private var tunnels = Data()
    @FocusState private var focus:Bool
    @State private var query = ""
    @State private var index = 0

    @AppStorage(Snippet.storageKey) private var stored = Data()
    @State private var scope: Scope
    @State private var review: Snippet?
    @State private var editing: Snippet?
    @State private var creating = false
    private enum Scope:String,CaseIterable { case all = "All", snippets = "Snippets", terminals = "Terminals" }

    init(snippets:Bool = false) {
        _scope = State(initialValue:snippets ? .snippets : .all)
    }

    private struct Command {
        let icon:String
        let title:String
        let detail:String
        var snippet:Snippet?
        var terminal = false
        var project = false
        let action:()->Void
        init(_ icon:String,_ title:String,_ detail:String,terminal:Bool=false,project:Bool=false,_ action:@escaping ()->Void) {
            self.terminal = terminal
            self.project = project
            self.icon = icon; self.title = title; self.detail = detail; self.action = action
        }
    }
    private var library: [Snippet]? { Snippet.library(stored) }
    private var matches:[Command] {
        let search = PaletteSearch(query)
        var rows = scope == .snippets ? [] : workspaceCommands
        if scope == .terminals { rows.removeAll { !$0.terminal } }
        if scope != .terminals {
            for snippet in library ?? [] {
                let detail = snippet.usesVariables == true ? "Snippet · Variables" : "Snippet"
                var row = Command("text.badge.plus",snippet.name,detail) {}
                row.snippet = snippet
                rows.append(row)
            }
        }
        return rows.compactMap { row -> (Int,Command)? in
            guard let rank = search.rank(row.title,detail:row.detail,keywords:row.snippet?.command ?? "",project:row.project) else { return nil }
            return (rank,row)
        }.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    private var workspaceCommands:[Command] {
        let servers = (try? JSONDecoder().decode([Host].self,from:hosts)) ?? []
        let storage = (try? JSONDecoder().decode([SavedConnection].self,from:files)) ?? []
        let directory = HostDirectory(hosts:servers,files:storage,query:"",service:"All",group:nil,favorites:false,order:ConnectionArrangement.order,arrangement:.current)
        var commands = [Command("terminal","New local shell","⌘T",terminal:true) { tabs.newLocalTab() },
                        Command("terminal.fill","New Studio shell","⌥⌘T",terminal:true) { tabs.newLocalTab(studio:true) }]
        if let pane = tabs.search.selectedPane, pane.phase == .connected, tabs.draftTarget == nil {
            commands.append(Command("square.and.pencil","Compose command","Complete and insert · ⌘J",terminal:true) {
                guard tabs.search.selectedPane === pane else { return }
                tabs.compose(pane)
            })
        }
        if !tabs.sessions.isEmpty {
            commands.append(Command("rectangle.on.rectangle","Find across sessions","Search terminal logs · ⇧⌘F") { tabs.search.open() })
        }
        commands.append(Command("rectangle.3.group","Projects","Manage saved layouts") { tabs.selected = "Projects" })
        commands.append(Command("plus.rectangle","New project…","Choose terminals, files and tunnels") { tabs.editingProject = Project(name:"") })
        commands.append(Command("rectangle.3.group","Save layout as project…","Capture this layout") { tabs.saveProject = true })
        if !tabs.closedTabs.isEmpty {
            commands.append(Command("arrow.uturn.backward","Reopen closed tab","⇧⌘T") { tabs.reopenTab() })
        }
        if tabs.projectID != nil {
            for folder in tabs.projectFolders {
                commands.append(Command(folder.symbol,"Open "+folder.title,folder.providerName+" · "+folder.address) {
                    tabs.openProjectFolder(folder)
                })
            }
            commands.append(Command("pencil","Edit project…",tabs.workspaceTitle) {
                tabs.editingProject = tabs.projectStore.find(tabs.projectID)
            })
            #if OLONGHON_WORKSPACE
            commands.append(Command("waveform.path.ecg","Monitor","Live CPU, RAM, disk, network and processes",project:true) {
                tabs.selected = "Monitor"
            })
            commands.append(Command("bell","Notification Settings","Telegram, ntfy and webhook alerts for Security Watch",project:true) {
                SecurityChannels.shared.project=tabs.projectID
                openWindow(id:"notification-settings")
            })
            commands.append(Command("checkmark.shield","Security","Check SSH sign-ins, accounts and keys or watch for changes",project:true) {
                tabs.selected = "Security"
            })
            commands.append(Command("cpu","Agents","Operations, Olonghon permissions and audit trail") {
                tabs.selected = "Agents"
            })
            commands.append(Command("slider.horizontal.3","MCP settings","Manage agents and project access") {
                tabs.showMCPSettings = true
            })
            #endif
            commands.append(Command("rectangle.grid.2x2","Project overview",tabs.workspaceTitle) { tabs.selected = "Project details" })
            commands.append(Command("house","General","Return to ungrouped sessions") { tabs.switcher?.home() })
            commands.append(Command("xmark","Close project",tabs.workspaceTitle) { tabs.switcher?.requestClose(tabs) })
        }
        for project in tabs.projectStore.ordered {
            commands.append(Command(project.pinned ? "pin.fill" : "rectangle.3.group",project.name,(tabs.switcher?.find(project.id) == nil ? "Open · " : "Resume · ")+project.summary) {
                tabs.switcher?.open(project.id)
            })
        }
        let linked = Set((tabs.projectStore.find(tabs.projectID)?.terminals ?? []).compactMap { terminal -> UUID? in
            if case .ssh(let link) = terminal { return link.id }
            return nil
        })
        for item in directory.results {
            let group = item.group.isEmpty ? "" : item.group+" · "
            switch item {
            case .ssh(let h):
                let address = group+(h.port.isEmpty ? h.address : h.endpointID)
                let ssh = ["SSH",h.environment?.rawValue,address].compactMap { $0 }.joined(separator:" · ")
                commands.append(Command("terminal",h.title,ssh,terminal:true,project:linked.contains(h.id)) { tabs.connect(h) })
                commands.append(Command("folder","Browse "+h.title,"SFTP · "+address) { tabs.browse(h) })
            case .file(let f):
                commands.append(Command("folder",item.title,group+item.service+" · "+f.location.label) {
                    tabs.openFiles(f,in:tabs.right)
                })
            }
        }
        for tunnel in Tunnel.decode(tunnels) {
            let active = TunnelManager.shared.active(tunnel.id)
            let linked = tunnel.server ?? servers.first { $0.id == tunnel.hostID }
            let start = !active && linked != nil
            let detail = [linked?.title,tunnel.rule.listen,tunnel.target].compactMap { $0 }.joined(separator:" · ")
            commands.append(Command("arrow.left.arrow.right",(start ? "Start tunnel · " : "View tunnel · ")+tunnel.title,detail) {
                tabs.showTunnel(tunnel.id)
                if start { tabs.startTunnel(tunnel) }
            })
        }
        for session in tabs.sessions where !session.closed {
            let detail = ["Open tab",session.host?.environment?.rawValue,session.host?.projectAddress ?? session.directory].compactMap { $0 }.joined(separator:" · ")
            commands.append(Command("macwindow",tabs.search.label(session.id),detail,terminal:true,project:true) { tabs.showProjectTab(session) })
        }
        if tabs.projectID == nil {
            #if OLONGHON_WORKSPACE
            commands.append(Command("rectangle.stack","Choose a project","Monitor, Security and Agents") { tabs.selected = "Projects" })
            #endif
        }
        #if SHURONGO_STUDIO
        commands.append(Command("curlybraces.square","Open Studio Workspace","Code, agents, Git and checks · ⌥⌘O"){tabs.selected="Studio"})
        #endif
        commands.append(Command("slider.horizontal.3","Terminal Settings","Theme, Slate preset and Studio · ⌘,",terminal:true) { openWindow(id:"terminal-settings") })
        commands.append(Command("sidebar.left",tabs.railVisible ? "Hide sidebar" : "Show sidebar","⌃⌘S") { tabs.railVisible.toggle() })
        commands.append(Command("book","Shurongo Guide","Help and keyboard shortcuts") { openWindow(id:"guide") })
        let icons = ["Connections":"rectangle.connected.to.line.below","Keychain":"key","Port forwarding":"arrow.left.arrow.right",
                     "Files":"folder","Activity log":"list.bullet.rectangle","Share":"square.and.arrow.up","Account":"person.crop.circle"]
        for (index,page) in Tabs.destinations.enumerated() {
            commands.append(Command(icons[page] ?? "sidebar.left",page == "Account" ? "Account & backup" : page,"⌘"+String(index+1)) { tabs.selected = page })
        }
        return commands
    }

    private func perform(_ command:Command) {
        if let snippet=command.snippet {
            focus=false
            review=snippet
            return
        }
        dismiss()
        DispatchQueue.main.async { command.action() }
    }

    private func back() {
        review=nil
        editing=nil
        creating=false
        focus=true
    }

    private func newSnippet() {
        focus=false
        creating=true
        editing=Snippet(name:"",command:"")
    }

    var body:some View {
        Group {
            if let editing {
                SnippetEditor(item:editing,creating:creating,stored:$stored,cancel:{
                    self.editing=nil
                    creating=false
                },finished:{ item in
                    back()
                    if let item { review=item }
                })
            } else if let review {
                SnippetReview(item:review,back:back,edit:{ editing=review },connect:{
                    back()
                    scope = .terminals
                    query = ""
                })
            } else {
                browser
            }
        }.frame(width:620,height:468).background(Ink.bar).foregroundStyle(Ink.white)
    }

    private var browser:some View {
        let results = matches
        return VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
                TextField(scope == .snippets ? "Find a snippet by name or command" : scope == .terminals ? "Find a host, address or environment" : "Search commands, snippets and connections",text:$query)
                    .textFieldStyle(.plain).font(.system(size:17)).focused($focus)
                    .onSubmit { if results.indices.contains(index) { perform(results[index]) } }
                    .onChange(of:query) { _,_ in index = 0 }
                    .onKeyPress(.downArrow) { index = min(index+1,max(0,results.count-1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(index-1,0); return .handled }
                Button("Esc") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(Ink.quiet)
            }.padding(.horizontal,20).frame(height:57)
            HStack {
                Picker("Show",selection:$scope) {
                    ForEach(Scope.allCases,id:\.self) { value in Text(value.rawValue).tag(value) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    .onChange(of:scope) { _,_ in index=0; focus=true }
                Spacer()
                Button(action:newSnippet) { Label("New snippet",systemImage:"plus") }
                    .keyboardShortcut("n",modifiers:[.command,.shift]).disabled(library == nil)
            }.padding(.horizontal,18).padding(.bottom,12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(Array(results.enumerated()),id:\.offset) { offset,command in
                            Button { perform(command) } label: {
                                HStack(spacing:12) {
                                    if command.icon == "key" {
                                        WorkspaceGlyph(name:"key",size:19).frame(width:24)
                                    } else {
                                        Image(systemName:command.icon).frame(width:24).foregroundStyle(Ink.symbol)
                                    }
                                    Text(command.title).font(.system(size:14,weight:.medium)).layoutPriority(1)
                                    Spacer(minLength:6)
                                    Text(command.detail).font(.callout).foregroundStyle(Ink.quiet).truncationMode(.middle)
                                    if index == offset { Image(systemName:"return").foregroundStyle(Ink.mint) }
                                }.lineLimit(1).padding(.horizontal,12).frame(height:42).contentShape(Rectangle())
                            }.buttonStyle(SidebarStyle()).id(offset)
                                .accessibilityAddTraits(index == offset ? .isSelected : [])
                                .background(index == offset ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                }.padding(8)
                    .onChange(of:scope) { _,_ in proxy.scrollTo(0,anchor:.top) }
                    .overlay {
                        if results.isEmpty {
                            VStack(spacing:10) {
                                Text(scope == .snippets && query.isEmpty ? "Save a command with New snippet." : "No matches. Try fewer words.").foregroundStyle(Ink.quiet)
                                if !query.isEmpty {
                                    Button("Clear search") { query = ""; index = 0; focus = true }.buttonStyle(.link)
                                }
                            }
                        }
                    }
                    .onChange(of:index) { _,value in proxy.scrollTo(value) }
                    .onChange(of:query) { _,_ in proxy.scrollTo(0,anchor:.top) }
            }
            Divider()
            HStack(spacing:15) {
                if library == nil {
                    Text("Couldn’t read saved snippets. No changes were made.").foregroundStyle(Ink.warning)
                } else {
                    Text("↑ ↓  Navigate")
                    if results.indices.contains(index) {
                        Text(results[index].snippet == nil ? "↩  Select" : "↩  Preview snippet")
                    }
                }
                Spacer()
                Text(tabs.workspaceTitle).lineLimit(1)
            }.font(.callout).foregroundStyle(Ink.quiet).padding(.horizontal,20).frame(height:36)
        }.onAppear { focus = true }
    }
}
