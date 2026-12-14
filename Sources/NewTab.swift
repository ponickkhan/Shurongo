import SwiftUI

struct NewTabButton:View {
    var labeled = false
    @EnvironmentObject private var tabs:Tabs
    @State private var presented = false
    var body:some View {
        Button { presented.toggle() } label: {
            if labeled {
                HStack(spacing:10) {
                    Image(systemName:"terminal").font(.system(size:15)).frame(width:20)
                    Text("Terminals").font(.system(size:14)).foregroundStyle(Ink.white.opacity(0.87))
                    Spacer()
                    Image(systemName:"plus")
                }.padding(.horizontal,11).frame(height:35).contentShape(Rectangle())
            } else {
                Image(systemName:"plus").font(.system(size:16)).frame(width:30,height:30).contentShape(Rectangle())
            }
        }.buttonStyle(SidebarStyle()).foregroundStyle(Ink.quiet)
            .help("New tab · Local shell or saved SSH host").accessibilityLabel("New terminal tab")
            .popover(isPresented:$presented) {
                TabPicker { host,studio in
                    presented = false
                    DispatchQueue.main.async { tabs.open(host,studio:studio) }
                } manage: {
                    presented = false
                    tabs.hostSearch = ""
                    tabs.hostGroup = nil
                    tabs.favoritesOnly = false
                    tabs.hostService = "SSH"
                    tabs.selected = "Connections"
                }
            }
    }
}

struct TabPicker:View {
    @AppStorage("savedHosts.v1") private var stored = Data()
    @AppStorage("studioShell") private var studioDefault = false
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused:Bool
    let select:(Host?,Bool)->Void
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
            Divider()
            TextField("Search SSH hosts or groups",text:$query)
                .focused($focused)
                .onSubmit { if items.indices.contains(index) { select(items[index],false) } }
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
                                }.buttonStyle(SidebarStyle()).id(offset)
                                    .background(index == offset ? Ink.highlight.opacity(0.65) : .clear,in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                    }.frame(height:min(260,CGFloat(items.count*52)))
                        .onChange(of:index) { _,value in proxy.scrollTo(value) }
                        .onChange(of:query) { _,_ in proxy.scrollTo(0,anchor:.top) }
                }
            }
        }.padding(16).frame(width:360).formSurface().onAppear { focused = true }
    }
}
