import SwiftUI

struct CommandPalette:View {
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.dismiss) private var dismiss
    @AppStorage("savedHosts.v1") private var hosts = Data()
    @AppStorage("vault.connections.v1") private var files = Data()
    @AppStorage(Tunnel.storage) private var tunnels = Data()
    @FocusState private var focus:Bool
    @State private var query = ""
    @State private var index = 0

    private struct Command {
        let icon:String
        let title:String
        let detail:String
        let action:()->Void
        init(_ icon:String,_ title:String,_ detail:String,_ action:@escaping ()->Void) {
            self.icon = icon; self.title = title; self.detail = detail; self.action = action
        }
    }
    private var matches:[Command] {
        let servers = (try? JSONDecoder().decode([Host].self,from:hosts)) ?? []
        let storage = (try? JSONDecoder().decode([SavedConnection].self,from:files)) ?? []
        let directory = HostDirectory(hosts:servers,files:storage,query:"",service:"All",group:nil,favorites:false,order:ConnectionArrangement.order,arrangement:.current)
        var commands = [Command("terminal","New local shell","⌘T") { tabs.open() },
                        Command("terminal.fill","New Studio shell","⌥⌘T") { tabs.open(studio:true) }]
        if !tabs.sessions.isEmpty {
            commands.append(Command("rectangle.on.rectangle","Find across sessions","⇧⌘F") { tabs.search.open() })
        }
        for item in directory.results {
            let group = item.group.isEmpty ? "" : item.group+" · "
            switch item {
            case .ssh(let h):
                let address = group+(h.port.isEmpty ? h.address : h.endpointID)
                commands.append(Command("terminal",h.title,"SSH · "+address) { tabs.connect(h) })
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
            commands.append(Command("macwindow",session.title,"Switch to terminal tab") { tabs.selected = session.id.uuidString })
        }
        for (index,page) in ["Connections","Keychain","Port forwarding","Files","Activity log","Share","Account"].enumerated() {
            commands.append(Command("sidebar.left",page,"⌘"+String(index+1)) { tabs.selected = page })
        }
        let tokens = query.split(whereSeparator:\.isWhitespace).map(String.init)
        return commands.filter { command in
            let text = command.title+" "+command.detail
            return tokens.allSatisfy { text.localizedCaseInsensitiveContains($0) }
        }
    }
    private func perform(_ command:Command) {
        dismiss()
        DispatchQueue.main.async { command.action() }
    }
    var body:some View {
        let results = matches
        VStack(spacing:0) {
            HStack(spacing:12) {
                Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
                TextField("Search connections, tunnels and commands",text:$query)
                    .textFieldStyle(.plain).font(.system(size:17)).focused($focus)
                    .onSubmit { if results.indices.contains(index) { perform(results[index]) } }
                    .onChange(of:query) { _,_ in index = 0 }
                    .onKeyPress(.downArrow) { index = min(index+1,max(0,results.count-1)); return .handled }
                    .onKeyPress(.upArrow) { index = max(index-1,0); return .handled }
                Button("Esc") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(.plain).foregroundStyle(Ink.quiet)
            }.padding(20)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing:2) {
                        ForEach(Array(results.enumerated()),id:\.offset) { offset,command in
                            Button { perform(command) } label: {
                                HStack(spacing:12) {
                                    Image(systemName:command.icon).frame(width:24).foregroundStyle(Ink.symbol)
                                    Text(command.title).font(.system(size:14,weight:.medium)).layoutPriority(1)
                                    Spacer(minLength:6)
                                    Text(command.detail).font(.callout).foregroundStyle(Ink.quiet).truncationMode(.middle)
                                    if index == offset { Image(systemName:"return").foregroundStyle(Ink.mint) }
                                }.lineLimit(1).padding(.horizontal,12).frame(height:42).contentShape(Rectangle())
                            }.buttonStyle(SidebarStyle()).id(offset)
                                .background(index == offset ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                }.padding(8).frame(height:366)
                    .overlay { if results.isEmpty { Text("No matches. Try a group, address or port.").foregroundStyle(Ink.quiet) } }
                    .onChange(of:index) { _,value in proxy.scrollTo(value) }
                    .onChange(of:query) { _,_ in proxy.scrollTo(0,anchor:.top) }
            }
        }.frame(width:590).background(Ink.bar).foregroundStyle(Ink.white).onAppear { focus = true }
    }
}
