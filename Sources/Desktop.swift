import SwiftUI

struct Desktop: View {
    @StateObject private var transfers = Transfers()
    @StateObject private var tabs = Tabs()
    @State private var closing: Session?
    @State private var filesVisited = false
    var body: some View {
        HStack(spacing:0) {
            if tabs.railVisible { SiteRail(); Divider() }
            VStack(spacing:0) {
            if !tabs.sessions.isEmpty || !tabs.railVisible {
            HStack(spacing:12) {
                if !tabs.railVisible {
                    Button { tabs.railVisible = true } label: { Image(systemName:"sidebar.left") }.padding(.leading,80).help("Show sidebar")
                }
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) {
                        HStack(spacing:4) {
                            ForEach(tabs.sessions) { session in
                                tab(session.title,"terminal",session).id(session.id.uuidString)
                            }
                            Button { tabs.open() } label: { Image(systemName:"plus").font(.system(size:17)).frame(width:36,height:32) }
                                .help("New local terminal")
                        }
                    }.onChange(of:tabs.selected) { _, id in proxy.scrollTo(id) }
                }
                if let primary = tabs.sessions.first(where:{ $0.id.uuidString == tabs.selected }) {
                    TerminalActions(primary:primary).padding(.leading,10)
                }
            }.buttonStyle(.plain).padding(.horizontal,14).frame(height:54).background(Ink.bar)
            Divider()
            }
            ZStack {
                if tabs.selected == "Hosts" || tabs.selected == "Port forwarding" { HostsView().id(tabs.selected) }
                if filesVisited || tabs.selected == "Files" {
                    Workspace(right:tabs.right).opacity(tabs.selected == "Files" ? 1 : 0).allowsHitTesting(tabs.selected == "Files").accessibilityHidden(tabs.selected != "Files")
                }
                if tabs.selected == "Activity log" { ActivityView() }
                if tabs.selected == "Keychain" { KeychainView() }
                if let session = tabs.sessions.first(where: { $0.id.uuidString == tabs.selected }) {
                    TerminalArea(primary:session).id(session.id)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.ignoresSafeArea(.container,edges:.top).environmentObject(tabs).environmentObject(transfers).preferredColorScheme(Appearance.shared.theme == .clean ? .light : .dark).foregroundStyle(Ink.white).background(Ink.canvas)
        .tint(Ink.accent)
        .onChange(of:tabs.selected) { _,key in if key == "Files" { filesVisited = true } }
        .onChange(of:Appearance.shared.theme) { _,_ in tabs.sessions.forEach { $0.applyAppearance() } }
        .focusedSceneValue(\.shurongoWorkspace,tabs)
        .onAppear { AppDelegate.workspaces.setObject(transfers,forKey:tabs) }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in ActivityLog.shared.flush() }
        .onDisappear {
            tabs.sessions.forEach { $0.stop() }
            tabs.tunnels.values.forEach { $0.stop() }
        }
        .alert("Close terminal?",isPresented:Binding(get:{closing != nil},set:{if !$0 { closing = nil }})) {
            Button("Cancel",role:.cancel) {}
            Button("Disconnect",role:.destructive) { if let closing { tabs.close(closing) } }
        } message: { Text("This ends the session and can interrupt running commands.") }
        .sheet(item:$tabs.unlock) { request in
            S3UnlockSheet(request:request).environmentObject(tabs)
        }
        .alert("Cannot connect",isPresented:Binding(get:{tabs.issue != nil},set:{if !$0 { tabs.issue = nil }})) {
            Button("OK") {}
        } message: { Text(tabs.issue ?? "") }
    }
    func tab(_ title:String,_ icon:String,_ session:Session? = nil) -> some View {
        let key = session?.id.uuidString ?? title
        let active = tabs.selected == key
        return HStack(spacing:10) {
            Button {
                if key == "Files" { filesVisited = true }
                tabs.selected = key
            } label: {
                Label { Text(title).foregroundStyle(active ? Ink.white : Ink.quiet) } icon: { Image(systemName:icon).foregroundStyle(active ? Ink.mint : Ink.quiet) }.font(.system(size:15,weight:.medium)).lineLimit(1).frame(maxWidth:180,alignment:.leading).fixedSize(horizontal:true,vertical:false)
            }
            if let session {
                Button { if session.closed { tabs.close(session) } else { closing = session } } label: {
                    Image(systemName:"xmark").font(.caption)
                }.help("Close terminal")
            }
        }.padding(.horizontal,14).frame(height:37)
        .foregroundStyle(Ink.quiet)
        .background(active ? Ink.subtle : Color.clear,in:RoundedRectangle(cornerRadius:8))
    }
}

struct HostsView: View {
    @EnvironmentObject var tabs: Tabs
    @AppStorage("savedHosts.v1") var stored = Data()
    @State private var draft: Host?
    private var forwarding:Bool { tabs.selected == "Port forwarding" }
    private var query:String { forwarding ? "" : tabs.hostSearch }
    @State private var quick = ""
    @State private var group: String?
    @State private var favorites = false
    @State private var removing: Host?
    var hosts: [Host] {
        get { (try? JSONDecoder().decode([Host].self,from:stored)) ?? [] }
        nonmutating set { if let data = try? JSONEncoder().encode(newValue) { stored = data } }
    }
    var visible: [Host] {
        hosts.filter { host in
            (kind == "All" || kind == "SSH") && (!forwarding || host.forwarding != nil) && (!favorites || host.favorite) && (group == nil || group == host.group) &&
            (query.isEmpty || [host.name,host.address,host.group].contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    @AppStorage("vault.connections.v1") private var connectionsData = Data()
    @State private var editing:SavedConnection?
    @State private var deleting:SavedConnection?
    @State private var failure = ""
    @State private var kind = "All"
    private var saved:[SavedConnection] {
        get { (try? JSONDecoder().decode([SavedConnection].self,from:connectionsData)) ?? [] }
        nonmutating set { if let encoded = try? JSONEncoder().encode(newValue) { connectionsData = encoded } }
    }
    private var files:[SavedConnection] {
        guard !forwarding,group == nil else { return [] }
        return saved.filter { entry in
            (kind == "All" || kind == entry.location.provider.rawValue) && (!favorites || entry.favorite) &&
            (query.isEmpty || [entry.name,entry.location.label,entry.location.region,entry.location.providerTitle].contains { $0.localizedCaseInsensitiveContains(query) })
        }.sorted { $0.favorite != $1.favorite ? $0.favorite : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var fresh:Bool { !forwarding && hosts.isEmpty && saved.isEmpty && query.isEmpty }
    @AppStorage(Tunnel.storage) private var tunnelData = Data()
    @State private var editingTunnel:Tunnel?
    @State private var removingTunnel:Tunnel?
    private var tunnels:[Tunnel] { Tunnel.decode(tunnelData) }
    private func usedPorts(except id:UUID) -> Set<UInt16> {
        let rules = tunnels.filter { $0.id != id }.map(\.rule) + hosts.compactMap(\.forwarding)
        return Set(rules.filter { $0.kind != .remote }.compactMap { UInt16($0.listen) })
    }
    private func databaseTunnel(_ host:Host?) -> Tunnel {
        var item = Tunnel(hostID:host?.id ?? UUID())
        if host == nil { item.server = Host() }
        item.rule.listen = Tunnel.suggestedPort(for:item.rule.port,excluding:usedPorts(except:item.id))
        return item
    }
    private func newTunnel() {
        editingTunnel = databaseTunnel(hosts.first)
    }
    private func saveTunnel(_ tunnel:Tunnel,_ start:Bool) throws {
        _ = try tunnel.launch(using:hosts)
        if tabs.tunnels[tunnel.id]?.phase.active == true {
            throw Failure("Disconnect this tunnel before changing it.")
        }
        var updated = tunnels
        if let index = updated.firstIndex(where:{ $0.id == tunnel.id }) { updated[index] = tunnel }
        else { updated.append(tunnel) }
        let editing = tunnels.contains { $0.id == tunnel.id }
        tunnelData = try JSONEncoder().encode(updated)
        ActivityLog.shared.record(.tunnels,editing ? "Updated tunnel" : "Created tunnel",tunnel.logTarget,.success)
        tabs.tunnels[tunnel.id] = nil
        if start {
            DispatchQueue.main.async {
                tabs.selected = "Port forwarding"
                tabs.startTunnel(tunnel)
            }
        }
    }
    private func newSSH() {
        draft = Host(group:group ?? "",favorite:favorites)
    }
    private func newFileHost(_ provider:Provider) {
        editing = SavedConnection(location:Location(provider:provider,path:provider == .sftp ? "." : ""),favorite:favorites)
    }
    private func resetFilters() {
        group = nil; kind = "All"; favorites = false; tabs.hostSearch = ""; failure = ""
    }
    @State private var choosing = false
    private func service(_ name:String,_ icon:String,_ caption:String,action:@escaping ()->Void) -> some View {
        Button {
            choosing = false
            DispatchQueue.main.async { action() }
        } label: {
            HStack(spacing:12) {
                Image(systemName:icon).font(.system(size:18)).foregroundStyle(Ink.mint).frame(width:24)
                VStack(alignment:.leading,spacing:3) {
                    Text(name).font(.system(size:14,weight:.medium))
                    Text(caption).font(.system(size:12)).foregroundStyle(Ink.quiet)
                }
                Spacer()
            }.padding(10).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle())
    }
    private var header:some View {
        HStack(spacing:12) {
            Text(forwarding ? "Port forwarding" : "Hosts").pageTitle()
            Spacer()
            if forwarding {
                Button(action:newTunnel) {
                    Label("New tunnel",systemImage:"plus")
                }.buttonStyle(ActionStyle())
            } else {
                if !tabs.railVisible { SearchBox(text:$tabs.hostSearch,hint:"Search hosts") }
                Button { choosing.toggle() } label: {
                    Label("New host",systemImage:"plus")
                }.buttonStyle(ActionStyle()).keyboardShortcut("n",modifiers:[.command,.shift])
                .popover(isPresented:$choosing,arrowEdge:.bottom) {
                    VStack(spacing:3) {
                        service("SSH","terminal","Open a remote terminal",action:newSSH)
                        service("Amazon S3","cloud","Browse buckets and folders") { newFileHost(.s3) }
                        service("SFTP","folder","Transfer files over SSH") { newFileHost(.sftp) }
                    }.padding(8).frame(width:250).formSurface()
                }
            }
        }
    }
    private var quickConnect:some View {
        HStack(spacing:12) {
            Image(systemName:"terminal").font(.system(size:17)).foregroundStyle(Ink.mint)
            TextField("Quick connect · user@host:port or SSH alias",text:$quick)
                .textFieldStyle(.plain).font(.system(size:14)).onSubmit(connect)
            Button("Connect",action:connect).buttonStyle(ActionStyle(primary:false)).disabled(quick.isEmpty)
        }.padding(.leading,18).padding(.trailing,9).frame(height:54).surface()
    }
    private var filters:some View {
        HStack(spacing:12) {
            if !forwarding {
                ChoiceStrip("Service",$kind,["All","SSH","S3","SFTP"]) { $0 }.frame(width:270)
                .onChange(of:kind) { _,_ in group = nil }
            }
            if !hosts.isEmpty && (kind == "All" || kind == "SSH") {
                Menu(group ?? "All groups") {
                    Button("All groups") { group = nil }
                    ForEach(Set(hosts.map(\.group).filter { !$0.isEmpty }).sorted(),id:\.self) { name in Button(name) { group = name } }
                }.fixedSize()
            }
            Spacer()
            Button { favorites.toggle() } label: {
                Label("Favorites",systemImage:favorites ? "star.fill" : "star")
                    .foregroundStyle(favorites ? Ink.mint : Ink.quiet)
            }.buttonStyle(.plain)
        }
    }
    @ViewBuilder private var tunnelPage:some View {
        if tunnels.isEmpty && visible.isEmpty {
            VStack(spacing:16) {
                HStack(spacing:12) {
                    Image(systemName:"laptopcomputer")
                    Image(systemName:"arrow.right").font(.callout).foregroundStyle(Ink.quiet)
                    Image(systemName:"server.rack")
                    Image(systemName:"arrow.right").font(.callout).foregroundStyle(Ink.quiet)
                    Image(systemName:"cylinder.split.1x2")
                }.font(.system(size:24)).foregroundStyle(Ink.mint)
                Text("Connect to a private database").font(.system(size:21,weight:.semibold))
                Text("Enter an SSH server or choose a saved host. Your tunnel runs in the background while this window stays open.")
                    .foregroundStyle(Ink.quiet).lineSpacing(3).frame(maxWidth:390).fixedSize(horizontal:false,vertical:true)
                Button("Create database tunnel",action:newTunnel).buttonStyle(ActionStyle())
                Button("Set up another type of tunnel") {
                    var item = databaseTunnel(hosts.first)
                    item.database = false
                    item.rule = Forward()
                    editingTunnel = item
                }.buttonStyle(.plain).foregroundStyle(Ink.mint)
            }.centeredPlaceholder()
        } else {
            ScrollView {
                LazyVStack(alignment:.leading,spacing:14) {
                    ForEach(tunnels) { tunnel in
                        TunnelRow(tunnel:tunnel,host:tunnel.server ?? hosts.first(where:{ $0.id == tunnel.hostID }),
                                  edit:{ editingTunnel = tunnel },remove:{ removingTunnel = tunnel })
                    }
                    if !visible.isEmpty {
                        Text("STARTS WITH HOST LOGIN").overline().padding(.top,6)
                        ForEach(visible) { host in card(host) }
                    }
                }
            }
        }
    }
    private var browser:some View {
        VStack(alignment:.leading,spacing:20) {
            header
            if forwarding { tunnelPage }
            else {
                quickConnect
                if !failure.isEmpty { Text(failure).foregroundStyle(Ink.warning) }
                if fresh {
                    Text("Add your first connection").font(.system(size:19,weight:.semibold)).padding(.top,10)
                    HStack(spacing:14) {
                        choice("SSH","Terminal access","terminal",Ink.mint,action:newSSH)
                        choice("Amazon S3","Buckets and folders","cloud",Ink.mint) { newFileHost(.s3) }
                        choice("SFTP","Remote files","folder",Ink.mint) { newFileHost(.sftp) }
                    }
                    Spacer()
                } else {
                    filters
                    if visible.isEmpty && files.isEmpty {
                        ContentUnavailableView {
                            Label("No matching hosts",systemImage:"magnifyingglass")
                        } description: {
                            Text("Choose another filter or add a host.")
                        } actions: {
                            if !query.isEmpty || favorites || group != nil { Button("Clear filters",action:resetFilters) }
                            else if kind == "S3" || kind == "SFTP" {
                                Button(kind == "S3" ? "Add Amazon S3" : "Add SFTP") { newFileHost(kind == "S3" ? .s3 : .sftp) }
                            }
                        }.centeredPlaceholder()
                    } else {
                        ScrollView {
                            LazyVGrid(columns:[GridItem(.adaptive(minimum:300),spacing:14)],spacing:14) {
                                ForEach(visible) { host in card(host) }
                                ForEach(files) { entry in fileCard(entry) }
                            }
                        }
                    }
                }
            }
        }.padding(32)
        .sheet(item:$editingTunnel) { item in
            TunnelEditor(draft:item,hosts:hosts,usedPorts:usedPorts(except:item.id),existing:tunnels.contains { $0.id == item.id },save:saveTunnel)
        }
        .alert("Remove tunnel?",isPresented:Binding(get:{removingTunnel != nil},set:{ if !$0 { removingTunnel = nil } }),presenting:removingTunnel) { item in
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                tabs.tunnels[item.id] = nil
                if let data = try? JSONEncoder().encode(tunnels.filter { $0.id != item.id }) {
                    tunnelData = data
                    ActivityLog.shared.record(.tunnels,"Removed tunnel",item.logTarget,.success)
                }
            }
        } message: { _ in Text("The saved SSH host will stay in Hosts.") }
    }
    func choice(_ name:String,_ subtitle:String,_ icon:String,_ color:Color,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:8) {
                HStack {
                    Image(systemName:icon).foregroundStyle(color).font(.system(size:21))
                    Spacer()
                    Image(systemName:"plus").foregroundStyle(Ink.quiet)
                }.padding(.bottom,10)
                Text(name).font(.system(size:16,weight:.medium))
                Text(subtitle).foregroundStyle(Ink.quiet).font(.system(size:13))
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading).surface()
        }.buttonStyle(SidebarStyle())
    }
    var body: some View {
        browser.sheet(item:$editing) { entry in
            ConnectionEditor(item:entry,existing:saved.contains { $0.id == entry.id }) { updated in
                let editing = saved.contains { $0.id == updated.id }
                saved = saved.filter { $0.id != updated.id } + [updated]
                ActivityLog.shared.record(.hosts,editing ? "Updated file connection" : "Added file connection",updated.location.logTarget,.success)
                resetFilters()
            }
        }.alert("Remove file host?",isPresented:Binding(get:{deleting != nil},set:{ if !$0 { deleting = nil } })) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                guard let entry = deleting else { return }
                do {
                    if entry.hasKeys { try VaultKeychain.remove(entry.id) }
                    saved = saved.filter { $0.id != entry.id }
                    ActivityLog.shared.record(.hosts,"Removed file connection",entry.location.logTarget,.success)
                } catch { failure = error.localizedDescription }
            }
        } message: { Text("Removes the saved connection and its AWS keys from this Mac. Remote files and open sessions stay unchanged.") }.sheet(item:$draft) { host in
            HostEditor(draft:host,existing:hosts.contains { $0.id == host.id }) { updated in
                let editing = hosts.contains { $0.id == updated.id }
                hosts = hosts.filter { $0.id != updated.id } + [updated]
                ActivityLog.shared.record(.hosts,editing ? "Updated SSH host" : "Added SSH host",updated.logTarget,.success)
                resetFilters()
            }
        }.alert("Remove saved host?",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }})) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                guard let removing else { return }
                hosts = hosts.filter { $0.id != removing.id }
                ActivityLog.shared.record(.hosts,"Removed SSH host",removing.logTarget,.success)
                group = nil
            }
        } message: {
            if tunnels.contains(where:{ $0.hostID == removing?.id }) {
                Text("Tunnels using this host will need a new SSH host before they can start again.")
            } else { Text(removing?.title ?? "") }
        }
    }
    func connect() {
        do {
            var server = Host()
            try server.setEndpoint(quick,username:"",port:"")
            tabs.open(server)
        } catch { tabs.issue = error.localizedDescription }
    }
    func tile(_ title:String,_ address:String,_ service:String,_ icon:String,_ favorite:Bool,system:HostOS? = nil,open:@escaping ()->Void) -> some View {
        Button(action:open) {
            HStack(spacing:14) {
                Group {
                    if icon == "terminal" { SystemBadge(system:system) }
                    else { Image(systemName:icon) }
                }.foregroundStyle(Ink.white.opacity(0.85)).font(.system(size:20))
                    .frame(width:44,height:44).surface(12,color:Ink.subtle.opacity(0.6))
                VStack(alignment:.leading,spacing:5) {
                    HStack(spacing:6) {
                        Text(title).font(.system(size:15,weight:.medium))
                        if favorite { Image(systemName:"star.fill").font(.caption).foregroundStyle(Ink.mint) }
                    }
                    Text(address).foregroundStyle(Ink.quiet).font(.system(size:13)).truncationMode(.middle)
                    Text(service).foregroundStyle(Ink.quiet).font(.system(size:12,weight:.medium))
                }.lineLimit(1)
                Spacer(minLength:0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(address)
    }
    func card(_ host:Host) -> some View {
        let linked = tabs.sessions.filter { $0.host?.id == host.id }
        let session = linked.last(where:{ !$0.closed }) ?? linked.last
        return VStack(spacing:14) {
        HStack {
            tile(host.title,host.address + (host.port.isEmpty ? "" : ":" + host.port),[host.system?.rawValue ?? "SSH",host.group].filter { !$0.isEmpty }.joined(separator:"  ·  "),"terminal",host.favorite,system:host.system) { tabs.connect(host) }
            Menu {
                Button("Edit") { draft = host }
                Button("Create database tunnel…") { editingTunnel = databaseTunnel(host) }
                Button("Open in new tab") { tabs.open(host) }
                Button(host.favorite ? "Unfavorite" : "Favorite") {
                    hosts = hosts.map { var h = $0; if h.id == host.id { h.favorite.toggle() }; return h }
                }
                Button("Remove",role:.destructive) { removing = host }
            } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Ink.quiet).frame(width:28)
        }
        if forwarding,let rule = host.forwarding {
            Button { draft = host } label: {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(rule.kind.rawValue+" tunnel").font(.headline).foregroundStyle(Ink.mint)
                        Spacer()
                        Image(systemName:"slider.horizontal.3")
                    }
                    HStack {
                        Text((rule.kind == .remote ? "Server" : "Mac")+":"+rule.listen)
                        Image(systemName:"arrow.right").foregroundStyle(Ink.quiet)
                        Text(rule.kind == .dynamic ? "SOCKS proxy" : rule.destination+":"+rule.port).truncationMode(.middle)
                    }.font(.system(size:12,design:.monospaced)).lineLimit(1)
                }.padding(12).surface(9,color:Ink.field)
            }.buttonStyle(.plain).help("Edit forwarding")
        }
        Divider()
        HStack(spacing:12) {
            if !forwarding {
                Button { tabs.browse(host) } label: {
                    Label("Browse files",systemImage:"folder").foregroundStyle(Ink.white.opacity(0.9))
                }.help("Browse this server using SFTP")
            }
            Spacer(minLength:0)
            if let session {
                Button { tabs.selected = session.id.uuidString } label: {
                    Label("Terminal",systemImage:"terminal")
                }
            } else {
                Button { tabs.connect(host) } label: {
                    Label(forwarding ? "Connect" : "Open terminal",systemImage:"terminal")
                }
            }
        }.buttonStyle(.plain).font(.system(size:13,weight:.medium)).frame(height:24)
        if let session { SessionControls(session:session).frame(height:24) }
        }.padding(18).surface()
    }
    func fileCard(_ entry:SavedConnection) -> some View {
        let location = entry.location
        return VStack(spacing:14) {
        HStack {
            tile(entry.name,location.label,location.providerTitle,location.provider == .s3 ? "cloud" : "folder",entry.favorite) { open(entry) }
            Menu {
                Button("Edit") { editing = entry }
                Button(entry.favorite ? "Unfavorite" : "Favorite") {
                    saved = saved.map { var copy = $0; if copy.id == entry.id { copy.favorite.toggle() }; return copy }
                }
                Button("Remove",role:.destructive) { deleting = entry }
            } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Ink.quiet).frame(width:28)
        }
        Divider()
        HStack {
            Text(location.provider == .s3 ? (location.region.isEmpty ? "Auto region" : location.region) : "SSH file transfer").foregroundStyle(Ink.quiet)
            Spacer()
            Button { open(entry) } label: { Label("Browse files",systemImage:"folder").foregroundStyle(Ink.white.opacity(0.9)) }.buttonStyle(.plain)
        }.font(.system(size:13,weight:.medium)).frame(height:24)
        }.padding(18).surface()
    }
    func open(_ entry:SavedConnection) {
        failure = ""
        tabs.openFiles(entry,in:tabs.right)
    }
}
