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
    @AppStorage("terminalTheme") private var theme = "Workspace"
    @AppStorage("terminalSize") private var size = 16
    @State private var options = false
    var body:some View {
        HStack(spacing:18) {
            Button { tabs.searching.toggle() } label: { Image(systemName:"magnifyingglass") }.help("Find in terminal").keyboardShortcut("f")
            if tabs.partner(primary) != nil {
                Button { tabs.separate(primary) } label: { Image(systemName:"rectangle") }.help("Unsplit")
                Button { tabs.stacked.toggle() } label: { Image(systemName:"arrow.triangle.2.circlepath") }.help("Rotate split")
            } else {
                Menu {
                    Button("New local shell") { tabs.open(beside:primary) }
                    ForEach(Array(tabs.sessions.enumerated()),id:\.element.id) { index, other in
                        if other.id != primary.id {
                            Button("\(index+1)  ·  \(other.title)") { tabs.pair(primary,other) }
                        }
                    }
                } label: { Image(systemName:"rectangle.split.2x1") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Split terminal")
            }
            Button { options.toggle() } label: { Image(systemName:"ellipsis").frame(height:24) }.help("Terminal appearance")
                .popover(isPresented:$options) {
                    VStack(alignment:.leading,spacing:15) {
                        Picker("Theme",selection:$theme) {
                            ForEach(["Workspace","Clean","Graphite","Midnight","Forest","Paper"],id:\.self) { Text($0) }
                        }
                        Stepper("\(size) pt",value:$size,in:10...26)
                    }.padding(18).frame(width:218)
                }
        }.font(.system(size:17)).foregroundStyle(Ink.quiet).buttonStyle(.plain)
        .onChange(of:theme) { _,_ in update() }
        .onChange(of:size) { _,_ in update() }
    }
    func update() { tabs.sessions.forEach { $0.applyAppearance() } }
}

struct TerminalArea:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var primary:Session
    @State private var query = ""
    @State private var missing = false
    @FocusState private var focused:Bool
    func find(_ backwards:Bool) {
        primary.web.callAsyncJavaScript("return window.findText(query, backwards)",arguments:["query":query,"backwards":backwards],in:nil,in:.page) { result in
            missing = (try? result.get() as? Bool) != true
        }
    }
    var body:some View {
        VStack(spacing:0) {
            if tabs.searching {
                HStack {
                    TextField("Find in terminal",text:$query).focused($focused).onSubmit { find(false) }
                        .task {
                            await Task.yield()
                            focused = true
                        }
                    if missing { Text("No match").foregroundStyle(Ink.quiet) }
                    Button { find(true) } label: { Image(systemName:"chevron.up") }
                    Button { find(false) } label: { Image(systemName:"chevron.down") }
                    Button("Done") { tabs.searching = false; primary.web.window?.makeFirstResponder(primary.web) }.keyboardShortcut(.cancelAction)
                }.padding(9).background(Ink.bar)
            }
            if let second = tabs.partner(primary) {
                if tabs.stacked {
                    VSplitView { Console(session:primary); Console(session:second) }
                } else {
                    HSplitView { Console(session:primary); Console(session:second) }
                }
            } else { Console(session:primary) }
        }.background(Ink.canvas)
    }
}

struct Console: View {
    @ObservedObject var session: Session
    @EnvironmentObject var tabs:Tabs
    @State private var snippets = false
    var body:some View {
        VStack(spacing:0) {
            TerminalView(session:session).id(session.id)
                .overlay {
                    if let host = session.host,session.phase == .connecting,!session.hasOutput {
                        LoginProgress(host:host).allowsHitTesting(false).clipped()
                    }
                }
            Divider()
            HStack(spacing:12) {
                SessionControls(session:session).frame(maxWidth:225)
                Text(session.host?.address ?? session.directory).lineLimit(1).truncationMode(.middle)
                if let rule = session.host?.forwarding { Text("\(rule.kind.rawValue) · \(rule.listen)") }
                Spacer()
                if !session.closed && session.phase != .disconnecting {
                    Button { snippets = true } label: { Label("Snippets",systemImage:"text.badge.plus") }.buttonStyle(.plain)
                        .popover(isPresented:$snippets) { Snippets(session:session) }
                }
                if tabs.partner(session) == nil { Text("UTF-8").fixedSize() }
            }.padding(.horizontal,20).frame(height:38).foregroundStyle(Ink.quiet).font(.system(size:13))
        }.frame(minWidth:310,minHeight:135,maxHeight:.infinity)
    }
}

struct Snippets: View {
    let session: Session
    @Environment(\.dismiss) var dismiss
    @AppStorage("snippets.v1") private var stored = Data()
    @State private var query = ""
    @State private var name = ""
    @State private var command = ""
    @FocusState private var searching:Bool
    private var items:[Snippet] {
        get { (try? JSONDecoder().decode([Snippet].self,from:stored)) ?? [] }
        nonmutating set { if let data = try? JSONEncoder().encode(newValue) { stored = data } }
    }
    private var matches:[Snippet] {
        items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.command.localizedCaseInsensitiveContains(query) }
    }
    func insert(_ snippet:Snippet) {
        dismiss()
        DispatchQueue.main.async { session.insert(snippet.command) }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Snippets").font(.title2.bold())
            TextField("Find a command",text:$query).focused($searching)
                .onSubmit { if let first = matches.first { insert(first) } }
            if !matches.isEmpty {
                ScrollView {
                    ForEach(matches) { snippet in
                        HStack {
                            Button { insert(snippet) } label: {
                                VStack(alignment:.leading) {
                                    Text(snippet.name).bold()
                                    Text(snippet.command).font(.system(.callout,design:.monospaced)).foregroundStyle(Ink.quiet)
                                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { items.removeAll { $0.id == snippet.id } } label: { Image(systemName:"trash") }
                        }.padding(6)
                    }
                }.frame(height:140)
            }
            Divider()
            TextField("Snippet name",text:$name)
            TextField("Single-line command",text:$command)
            Text("Saved locally as plain text. Keep secrets out. Select a match to insert it without pressing Return.").font(.caption).foregroundStyle(Ink.quiet)
            Button("Save snippet") {
                items.append(Snippet(name:name,command:command))
                query = ""; name = ""; command = ""; searching = true
            }.disabled(name.isEmpty || !Snippet.allowed(command))
        }.padding(20).frame(width:370).onAppear { searching = true }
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
        } label: { Label("Recent",systemImage:"clock") }.fixedSize().disabled(tabs.recent.isEmpty)
    }
}
