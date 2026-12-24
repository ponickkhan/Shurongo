import SwiftUI

struct NewTabButton:View {
    var labeled = false
    @EnvironmentObject private var tabs:Tabs
    @State private var presented = false
    @AppStorage("studioShell") private var studioDefault = false
    var body:some View {
        HStack(spacing:0) {
            Button { tabs.newLocalTab() } label: {
                if labeled {
                    HStack(spacing:10) {
                        Image(systemName:"terminal").font(.system(size:15)).frame(width:20)
                        Text("Terminals").font(.system(size:14)).foregroundStyle(Ink.white.opacity(0.87))
                        Spacer()
                        Image(systemName:"plus")
                    }.padding(.leading,11).padding(.trailing,6).frame(height:35).contentShape(Rectangle())
                } else {
                    Image(systemName:"plus").font(.system(size:15,weight:.medium))
                        .frame(width:29,height:30).contentShape(Rectangle())
                }
            }.accessibilityLabel(studioDefault ? "New Studio tab" : "New local terminal tab")
                .help((studioDefault ? "New Studio tab" : "New local tab")+" · ⌘T")
            Button { presented.toggle() } label: {
                Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))
                    .frame(width:22,height:30).contentShape(Rectangle())
            }
            .help("Choose a local profile or SSH host").accessibilityLabel("More terminal options")
            .popover(isPresented:$presented) {
                TabPicker { host,studio in
                    presented = false
                    DispatchQueue.main.async {
                        if let host { tabs.open(host) }
                        else { tabs.newLocalTab(studio:studio) }
                    }
                } persistent: { pane in
                    presented = false
                    DispatchQueue.main.async {
                        if let pane { tabs.attachShell(pane) }
                        else { tabs.persistentShell() }
                    }
                } manage: {
                    presented = false
                    tabs.hostSearch = ""
                    tabs.hostGroup = nil
                    tabs.favoritesOnly = false
                    tabs.hostService = "SSH"
                    tabs.selected = "Connections"
                }
            }
        }.buttonStyle(SidebarStyle()).foregroundStyle(Ink.quiet)
    }
}

struct TabPicker:View {
    @AppStorage("savedHosts.v1") private var stored = Data()
    @AppStorage("studioShell") private var studioDefault = false
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused:Bool
    let select:(Host?,Bool)->Void
    let persistent:(TerminalBlock?)->Void
    let manage:()->Void
    private var matches:[Host] {
        let hosts = (try? JSONDecoder().decode([Host].self,from:stored)) ?? []
        return HostDirectory(hosts:hosts,files:[],query:query,service:"SSH",group:nil,favorites:false,order:ConnectionArrangement.order,arrangement:.current)
            .results.compactMap { if case .ssh(let host) = $0 { return host }; return nil }
    }
    private func local(_ studio:Bool) -> some View {
        Button { select(nil,studio) } label: {
            HStack(spacing:9) {
                Image(systemName:studio ? "terminal.fill" : "terminal").foregroundStyle(Ink.mint)
                Text(studio ? "Studio" : "Local zsh").font(.system(size:14,weight:.medium))
                Spacer(minLength:0)
                if studioDefault == studio { Text("⌘T").font(.caption).foregroundStyle(Ink.quiet) }
            }.padding(.horizontal,10).frame(height:38).surface(9,color:Ink.field)
        }.buttonStyle(SidebarStyle())
    }
    var body:some View {
        let items = matches
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("New tab").font(.system(size:17,weight:.semibold))
                Spacer()
                Button("Manage connections",action:manage).buttonStyle(.plain).foregroundStyle(Ink.mint)
            }
            HStack(spacing:9) { local(false); local(true) }
            PersistentPicker(open:persistent)
            Divider()
            TextField("Search SSH hosts or groups",text:$query)
                .focused($focused)
                .onSubmit { let results = matches; if results.indices.contains(index) { select(results[index],false) } }
                .onChange(of:query) { _,_ in index = 0 }
                .onKeyPress(.downArrow) { index = min(index+1,max(0,items.count-1)); return .handled }
                .onKeyPress(.upArrow) { index = max(0,index-1); return .handled }
            if items.isEmpty {
                Text(query.isEmpty ? "Add an SSH host in Connections to open it here." : "No matching SSH hosts.")
                    .foregroundStyle(Ink.quiet).padding(.vertical,10)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing:2) {
                            ForEach(Array(items.enumerated()),id:\.element.id) { offset,host in
                                Button { select(host,false) } label: {
                                    HStack(spacing:10) {
                                        SystemBadge(system:host.system).foregroundStyle(Ink.quiet)
                                        VStack(alignment:.leading,spacing:3) {
                                            Text(host.title).font(.system(size:14,weight:.medium))
                                            Text([host.group,host.port.isEmpty ? host.address : host.endpointID].filter { !$0.isEmpty }.joined(separator:" · "))
                                                .font(.system(size:12)).foregroundStyle(Ink.quiet).truncationMode(.middle)
                                        }.lineLimit(1)
                                        Spacer(minLength:4)
                                        if host.favorite { Image(systemName:"star.fill").font(.caption).foregroundStyle(Ink.symbol) }
                                        if offset == index { Image(systemName:"return").foregroundStyle(Ink.quiet) }
                                    }.padding(.horizontal,10).frame(height:50).contentShape(Rectangle())
                                }.buttonStyle(SidebarStyle())
                                    .background(index == offset ? Ink.highlight.opacity(0.65) : .clear,in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                    }.frame(height:min(260,CGFloat(items.count*52)))
                        .onChange(of:index) { _,value in if items.indices.contains(value) { proxy.scrollTo(items[value].id) } }
                        .onChange(of:query) { _,_ in if let first = items.first { proxy.scrollTo(first.id,anchor:.top) } }
                }
            }
        }.padding(16).frame(width:360).formSurface().onAppear { focused = true }
    }
}
