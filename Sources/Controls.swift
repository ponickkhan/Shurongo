import SwiftUI

struct ConnectionOptions: View {
    @Binding var host:Host
    @AppStorage("savedHosts.v1") private var stored = Data()
    private var keys:[String] {
        Array(Set(((try? JSONDecoder().decode([Host].self,from:stored)) ?? []).compactMap(\.keyPath))).sorted()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            if host.identityID == nil {
            HStack {
                Label("Direct key file",systemImage:"key")
                Spacer()
                Menu {
                    Button("SSH configuration") { host.keyPath = nil }
                    ForEach(keys,id:\.self) { path in
                        Button(path) { host.keyPath = path }
                    }
                    Divider()
                    Button("Choose key file…") {
                        let picker = NSOpenPanel()
                        picker.showsHiddenFiles = true
                        picker.directoryURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
                        if picker.runModal() == .OK { host.keyPath = picker.url?.path }
                    }
                } label: {
                    Text(host.keyPath.map { ($0 as NSString).lastPathComponent } ?? "SSH configuration")
                }.frame(width:214).help(host.keyPath ?? "Use the SSH agent and configuration")
            }
            Toggle("Use macOS Keychain for key passphrases",isOn:Binding(get:{host.keychain == true},set:{host.keychain = $0}))
            }
            Toggle("Detect operating system after SSH login",isOn:Binding(get:{host.detectOS != false},set:{host.detectOS = $0}))
            if let system = host.system {
                HStack {
                    Text(system.rawValue).foregroundStyle(Ink.quiet)
                    Button("Detect again on next login") { host.system = nil; host.detectOS = true }
                }
            }
        }.controlSize(.regular)
    }
}

struct ForwardEditor: View {
    @Binding var rule:Forward
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            ChoiceStrip("Forwarding mode",$rule.kind,Forward.Kind.allCases) { $0.rawValue }
            HStack(alignment:.bottom,spacing:10) {
                VStack(alignment:.leading,spacing:6) {
                    Text(rule.kind == .remote ? "Server port" : "Mac port")
                    TextField(rule.kind == .dynamic ? "1080" : "8080",text:$rule.listen)
                }.frame(width:102)
                Image(systemName:"arrow.right").foregroundStyle(Ink.mint).frame(height:34)
                if rule.kind == .dynamic {
                    Label("SOCKS proxy via SSH",systemImage:"network").frame(height:34)
                } else {
                    VStack(alignment:.leading,spacing:6) {
                        Text(rule.kind == .remote ? "Host from this Mac" : "Host from server")
                        TextField("localhost",text:$rule.destination)
                    }
                    VStack(alignment:.leading,spacing:6) {
                        Text("Target port")
                        TextField("443",text:$rule.port)
                    }.frame(width:110)
                }
            }.font(.system(size:13,weight:.medium))
            Text(rule.kind == .remote ? "Requests a loopback listener on the server. Server settings control exposure." : rule.kind == .dynamic ? "Set your app’s SOCKS proxy to 127.0.0.1 on this port." : "Connect to 127.0.0.1 on this Mac to reach the destination through SSH.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct ConnectionBar:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var moving = false
    var body:some View {
        Capsule().fill(Ink.subtle).frame(height:4)
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    Capsule().fill(LinearGradient(colors:[Ink.accent.opacity(0.35),Ink.mint,Ink.accent.opacity(0.35)],startPoint:.leading,endPoint:.trailing))
                        .frame(width:width*0.42)
                        .offset(x:reduceMotion ? width*0.29 : moving ? width*0.58 : 0)
                        .animation(reduceMotion ? nil : .easeInOut(duration:1.25).repeatForever(autoreverses:true),value:moving)
                }
            }.onAppear { moving = true }.accessibilityLabel("Connecting")
    }
}

struct LoginProgress:View {
    let host:Host
    @State private var start = Date()
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:14) {
                SystemBadge(system:host.system).font(.title2).foregroundStyle(Ink.mint)
                    .frame(width:48,height:48).surface(14,color:Ink.highlight)
                VStack(alignment:.leading,spacing:5) {
                    Text(host.title).font(.system(size:19,weight:.semibold)).lineLimit(1)
                    Text(host.port.isEmpty ? host.address : host.endpointID)
                        .font(.system(size:13,design:.monospaced)).foregroundStyle(Ink.quiet).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength:0)
            }
            VStack(spacing:10) {
                ConnectionBar()
                HStack {
                    Label("Connecting via SSH",systemImage:"lock").foregroundStyle(Ink.quiet)
                    Spacer()
                    Text(start,style:.timer).monospacedDigit().foregroundStyle(Ink.quiet)
                }.font(.system(size:13))
            }
        }.padding(24).frame(maxWidth:390).surface(18)
            .padding(20).frame(maxWidth:.infinity,maxHeight:.infinity).background(Ink.canvas)
    }
}

struct TerminalActions:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var primary:Session
    @Environment(\.openWindow) private var openWindow
    var body:some View {
        let active = tabs.search.active(primary)
        HStack(spacing:3) {
            RowAction("Find in this pane · ⌘F","magnifyingglass") {
                if tabs.searching {
                    tabs.searching = false
                    tabs.search.focus(active)
                } else {
                    tabs.search.close(restore:false)
                    tabs.searching = true
                }
            }.keyboardShortcut("f").disabled(active.dormant != nil || tabs.draftTarget != nil)
                .foregroundStyle(tabs.searching ? Ink.mint : Ink.quiet)
            RowAction("Find across sessions · ⇧⌘F","rectangle.on.rectangle") {
                if tabs.search.visible { tabs.search.close() } else { tabs.search.open() }
            }.foregroundStyle(tabs.search.visible ? Ink.mint : Ink.quiet)
                .disabled(tabs.search.sources.isEmpty && !tabs.search.visible)
            Divider().frame(height:16).padding(.horizontal,4)
            if tabs.partner(primary) != nil {
                RowAction(tabs.expandedPane ? "Restore split · ⇧⌘Return" : "Maximize pane · ⇧⌘Return",
                          tabs.expandedPane ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") {
                    tabs.toggleExpandedPane()
                }
            }
            Menu {
                if let other = tabs.partner(active) {
                    Button("Focus "+other.title) { tabs.selectTerminal(other) }
                    Button(tabs.stacked ? "Arrange side by side" : "Stack vertically") {
                        if tabs.expandedPane { tabs.toggleExpandedPane() }
                        tabs.stacked.toggle()
                    }
                    if !tabs.expandedPane {
                        Button("Swap panes") { tabs.placePane(active,over:other,tab:false,expecting:.swap) }
                    }
                    Button("Separate into tabs") {
                        tabs.separate(primary)
                        tabs.selectTerminal(active)
                    }
                } else {
                    if active.host == nil, let folder = active.shellFolder, active.phase == .connected {
                        Button("Split in this folder") { tabs.open(path:folder,beside:primary,studio:active.studio) }
                    }
                    Button("Split with new local shell") { tabs.open(beside:primary) }
                    Button("Split with new Studio shell") { tabs.open(beside:primary,studio:true) }
                    ForEach(tabs.sessions) { other in
                        if other !== primary {
                            Button("Split with "+tabs.search.label(other.id)) { tabs.pair(primary,other) }
                        }
                    }
                }
            } label: {
                Image(systemName:tabs.stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                    .font(.system(size:15)).frame(width:26,height:30)
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Split and arrange panes").accessibilityLabel("Split and arrange panes")
            RowAction("Terminal settings · ⌘,","slider.horizontal.3") { openWindow(id:"terminal-settings") }
        }.foregroundStyle(Ink.quiet)
    }
}

struct TerminalArea:View {
    @AppStorage("terminalTheme") private var theme = "Workspace"
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var primary:Session
    @State private var query = ""
    @State private var sensitive = false
    @State private var missing = false
    @FocusState private var focused:Bool

    private func find(_ backwards:Bool) {
        let pane = tabs.search.active(primary)
        guard pane.started,!query.isEmpty,query.utf16.count <= 512 else { return }
        let request = query, matchCase = sensitive

        #if canImport(SwiftTerm)
        if let native=pane.native { missing = !native.find(request,backward:backwards,sensitive:matchCase);return }
        #endif
        pane.web.callAsyncJavaScript("return window.findText(query, backwards, sensitive)",
            arguments:["query":query,"backwards":backwards,"sensitive":sensitive],in:nil,in:.page) { result in
            guard tabs.searching,query == request,sensitive == matchCase,tabs.search.active(primary) === pane else { return }
            missing = (try? result.get() as? Bool) != true
        }
    }
    private var findBar:some View {
        HStack(spacing:6) {
            Image(systemName:"magnifyingglass")
            TextField("Find in "+tabs.search.active(primary).title,text:$query)
                .textFieldStyle(.plain).foregroundStyle(Ink.white).focused($focused)
                .onSubmit { find(false) }
                .onChange(of:query) { _,_ in missing = false }
                .task { await Task.yield(); focused = true }
            if query.utf16.count > 512 { Text("512 characters maximum").foregroundStyle(Ink.warning) }
            else if missing { Text("No match").foregroundStyle(Ink.quiet) }
            RowAction("Match case","textformat") { sensitive.toggle(); missing = false }
                .foregroundStyle(sensitive ? Ink.mint : Ink.quiet)
                .background(sensitive ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                .accessibilityAddTraits(sensitive ? .isSelected : [])
            RowAction("Previous match","chevron.up") { find(true) }
                .disabled(query.isEmpty || query.utf16.count > 512)
            RowAction("Next match","chevron.down") { find(false) }
                .disabled(query.isEmpty || query.utf16.count > 512)
            RowAction("Close Find · Esc","xmark") {
                tabs.searching = false
                tabs.search.focus(tabs.search.active(primary))
            }.keyboardShortcut(.cancelAction)
        }.font(.callout).foregroundStyle(Ink.quiet).padding(.leading,14).padding(.trailing,8)
            .frame(height:40).background(Ink.bar)
    }

    var body:some View {
        VStack(spacing:0) {
            if tabs.searching { findBar }
            if let second = tabs.partner(primary) {
                if tabs.expandedPane {
                    Console(session:tabs.search.active(primary)).id(tabs.search.active(primary).id)
                } else if tabs.stacked {
                    VSplitView { Console(session:primary); Console(session:second) }
                } else {
                    HSplitView { Console(session:primary); Console(session:second) }
                }
            } else { Console(session:primary) }
        }.background(theme == "Slate" ? SlateTerminal.strip : Ink.canvas)
    }
}

// A pane is one surface, even when the terminal theme overrides the workspace.
private struct PaneColors {
    let background:Color
    let foreground:Color
    let muted:Color
    let edge:Color
    let active:Color
    let light:Bool
    init(_ preference:String) {
        let name=preference == "Workspace" ? Appearance.shared.theme.rawValue : preference
        let palette=["Carbon":0x101216,"Porcelain":0xffffff,"Clean":0xffffff,"Paper":0xfaf8f2,
                     "Slate":0x10141a,"Midnight":0x10131b,"Graphite":0x111313,"Lagoon":0x0b171c,
                     "Forest":0x0d1c19,"Ember":0x1d1816,"Ink":0x08090b]
        light=["Porcelain","Clean","Paper"].contains(name)
        background=Color(rgb:palette[name] ?? 0x111313)
        foreground=Color(rgb:light ? 0x20252b : 0xe5eaf0)
        muted=foreground.opacity(light ? 0.67 : 0.65)
        edge=foreground.opacity(light ? 0.16 : 0.17)
        active=Color(rgb:light ? 0x3153ae : 0x8fbaff)
    }
}

struct Console: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("terminalTheme") private var theme = "Workspace"
    @ObservedObject var session:Session
    @EnvironmentObject var tabs:Tabs
    var body:some View {
        let split = tabs.partner(session) != nil && !tabs.expandedPane
        let focused = tabs.search.selectedPane === session
        let colors=PaneColors(theme)
        Group {
            if let pane = session.dormant {
                ProjectConsole(session:session,pane:pane)
            } else {
                VStack(spacing:0) {
                    TerminalStatus(session:session)
                        .environment(\.colorScheme,colors.light ? .light : .dark)
                    TerminalView(session:session).id(session.id)
                        // Keep the hosted WebKit surface clear of the pane outline
                        // while AppKit and SwiftUI resize their layers independently.
                        .padding(.horizontal,1)
                        .padding(.bottom,6)
                        .overlay {
                            if let host = session.host,session.phase == .connecting,!session.hasOutput {
                                LoginProgress(host:host).allowsHitTesting(false).clipped()
                            }
                        }
                        .overlay(alignment:.bottomTrailing) {
                            if session.readingHistory && !session.closed {
                                Button {
                                    tabs.selectTerminal(session)
                                    session.showLatest()
                                } label: {
                                    Label("Latest",systemImage:"arrow.down").font(.callout.weight(.medium))
                                        .padding(.horizontal,12).frame(height:30).surface(15)
                                }.buttonStyle(.plain).foregroundStyle(Ink.mint).padding(12)
                                    .help("Return to live output").accessibilityLabel("Return to live output")
                            }
                        }
                }.frame(minWidth:310,minHeight:135,maxHeight:.infinity)
                    .background(colors.background)
                    .clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius:12,style:.continuous)
                            .strokeBorder(split && focused ? colors.active.opacity(0.65) : colors.edge,lineWidth:1)
                            .animation(reduceMotion ? nil : .easeOut(duration:0.14),value:focused)
                            .allowsHitTesting(false)
                    }
                    .padding(5)
            }
        }.modifier(PaneDrop(session:session,tab:false))
    }
}

struct TerminalStatus:View {
    @AppStorage("terminalTheme") private var theme = "Workspace"
    private var slate:Bool { theme == "Slate" }
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject var session:Session
    @AppStorage("terminalSize") private var baseSize = 16
    private var colors:PaneColors { PaneColors(theme) }

    @State private var narrow = false
    private var location:String {
        if let host = session.host {
            let address = host.projectAddress.safeDisplay
            if let folder = session.displayFolder { return address+"  "+folder }
            return address
        }
        return session.displayFolder ?? session.title
    }
    private var zoomMenu:some View {
        Menu {
            Button("Larger text    ⌘=") { session.zoomText(1) }.disabled(session.fontSize >= 32)
            Button("Smaller text    ⌘−") { session.zoomText(-1) }.disabled(session.fontSize <= 10)
            Divider()
            Button("Reset to \(baseSize) pt    ⌘0") { session.zoomText(0) }
        } label: {
            if session.zoom == 0 {
                Image(systemName:"textformat.size").frame(width:23,height:26).foregroundStyle(colors.muted)
            } else {
                Text("\(session.fontSize) pt").font(.system(size:12).monospacedDigit()).foregroundStyle(colors.active)
            }
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Text size for this pane").accessibilityLabel("Terminal text size, \(session.fontSize) points")
    }
    var body:some View {
        HStack(spacing:6) {
            if session.layout.environment == .production { EnvironmentMark(value:.production) }
            if session.phase == .connected {
                PaneHandle(session:session,location:location,text:colors.foreground,muted:colors.muted).id(session.id)
                if let branch = session.shellBranch, tabs.search.selectedPane === session {
                    Label { Text(verbatim:branch) } icon: { Image(systemName:"arrow.triangle.branch") }
                        .font(.system(size:12,weight:.medium))
                        .foregroundStyle(colors.light ? Color(rgb:0x28654b) : Color(rgb:0x86cfb1))
                        .lineLimit(1).truncationMode(.middle).layoutPriority(-1)
                }
            } else {
                Circle().fill(session.phase.color).frame(width:7,height:7).help(session.label)
                Text(verbatim:session.processLabel).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(session.label).layoutPriority(1)
            }
            Spacer(minLength:0)
            if session.fileStart == nil,let rule = session.host?.forwarding {
                Image(systemName:"arrow.left.arrow.right").help("\(rule.kind.rawValue) · \(rule.listen)")
            }
            if session.canFollow && !session.closed {
                RowAction("Follow selection across sessions · ⇧⌘L","waveform.path",size:25) {
                    tabs.search.followSelection(session)
                }.foregroundStyle(slate ? SlateTerminal.accent : Ink.mint)
            }
            if session.phase == .connected {
                Button { tabs.compose(session) } label: {
                    Image(systemName:"square.and.pencil").frame(width:23,height:26)
                }.buttonStyle(.plain).accessibilityLabel("Compose a command")
                    .help("Compose locally with completion and recent commands · ⌘J")
            }
            zoomMenu
            if let host = session.host,session.phase == .connected {
                Menu {
                    if let path = session.reportedFolder {
                        Button("Browse reported folder · "+path.safeDisplay) { tabs.browse(host,folder:path) }
                    }
                    Button("Browse SFTP · "+(host.filesFolder ?? "Home")) { tabs.browse(host,folder:host.filesFolder ?? ".") }
                } label: { Image(systemName:"folder").frame(width:23,height:26) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Browse files over SFTP").accessibilityLabel("Browse files over SFTP")
            }
            if !session.closed && session.phase != .disconnecting {
                RowAction("Insert a snippet","text.badge.plus",size:25) {
                    tabs.selectTerminal(session)
                    tabs.showSnippets = true
                    tabs.palette = true
                }
            }
            if session.closed {
                ReconnectControl(session:session)
            } else if session.canEndSSH { EndSSHButton(session:session) }
            if !session.closed {
                Divider().frame(height:14)
                PaneTools(session:session,narrow:narrow)
            }
        }.onGeometryChange(for:Bool.self) { $0.size.width < 522 } action: { narrow = $0 }
        .font(.system(size:13)).foregroundStyle(colors.muted)
            .padding(.leading,7).padding(.trailing,10)
            .frame(height:34)
            .background(colors.background)
    }
}

struct HistoryMenu: View {
    @EnvironmentObject var tabs:Tabs
    var body:some View {
        Menu {
            ForEach(tabs.recent) { item in
                Button("\(item.host?.title ?? "Local") · \(item.date.formatted(date:.omitted,time:.standard))") {
                    tabs.open(item.host,path:item.path)
                }
            }
            Divider()
            Button("Clear history") { tabs.recent = [] }
        } label: { Label("Recent",systemImage:"clock") }.menuStyle(.borderlessButton).foregroundStyle(Ink.quiet).fixedSize().disabled(tabs.recent.isEmpty)
    }
}
