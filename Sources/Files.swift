import SwiftUI

extension Location {
    var caption:String {
        if provider == .s3 { return path.isEmpty ? (bucket.isEmpty ? "Buckets" : bucket) : String(path.dropLast().split(separator:"/").last ?? "Folder") }
        if path == "/" { return "Root" }
        if path == "." { return account }
        if path == fm.homeDirectoryForCurrentUser.path { return "Home" }
        return (path as NSString).lastPathComponent
    }
    var symbol:String { provider == .local ? "desktopcomputer" : provider == .sftp ? "server.rack" : "cloud.fill" }
    var color:Color { Ink.mint }
    var providerTitle:String { provider == .local ? "This Mac" : provider == .s3 && (endpoint ?? "").isEmpty ? "Amazon S3" : provider.rawValue }
    var crumbs:[Location] {
        var result = [self]
        var node = self
        while result.count < 60 {
            if node.provider == .s3 && node.bucket.isEmpty { break }
            if node.provider != .s3 && (node.path == "/" || node.path == "." || node.path.hasSuffix("/..")) { break }
            if node.provider == .local && node.path == fm.homeDirectoryForCurrentUser.path { break }
            let parent = node.parent()
            if parent == node { break }
            result.insert(parent,at:0)
            node = parent
        }
        return result
    }
}

func formattedBytes(_ size:Int64) -> String { ByteCountFormatter.string(fromByteCount:size,countStyle:.file) }

extension Entry {
    var artwork:(String,Color) {
        if folder { return ("folder.fill",Ink.mint) }
        switch (name as NSString).pathExtension.lowercased() {
        case "csv","xlsx","xls","tsv": return ("tablecells",Ink.quiet)
        case "pdf": return ("doc.richtext",Ink.quiet)
        case "jpg","jpeg","gif","webp","heic","png","svg": return ("photo",Ink.quiet)
        case "tar","gz","zip","7z","rar": return ("archivebox",Ink.quiet)
        case "swift","js","html","py","json","php","sql","ts": return ("chevron.left.forwardslash.chevron.right",Ink.quiet)
        case "mp4","mov","mkv": return ("film",Ink.quiet)
        default: return ("doc.text",Ink.quiet)
        }
    }
}


struct FolderSheet:View {
    @ObservedObject var pane:Browser
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus:Bool
    @State private var name = ""
    @AppStorage("files.enterNewFolder") private var enter = true
    @State private var issue = ""
    @State private var saving = false
    var validation:String? {
        do { try pane.location.validateFolder(name) } catch { return error.localizedDescription }
        return pane.rows.contains { $0.name == name } ? "This name is already in use." : nil
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Label("New folder",systemImage:"folder.badge.plus").font(.title2.bold()).foregroundStyle(Ink.mint)
            RouteRow(location:pane.location,role:"CREATE IN")
            TextField("Folder name",text:$name).focused($focus).controlSize(.large).onChange(of:name) { _,_ in issue = "" }
            if let message = validation, !name.isEmpty { Text(message).foregroundStyle(Ink.warning) }
            if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning) }
            Toggle("Open after creating",isOn:$enter)
            HStack {
                if saving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button("Create folder",action:create).buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).disabled(validation != nil)
            }.controlSize(.large)
        }.padding(24).frame(width:450).formSurface().onAppear { focus = true }
        .disabled(saving).interactiveDismissDisabled(saving)
    }
    func create() {
        guard validation == nil && !saving else { return }
        let location = pane.location, folder = name
        saving = true
        Task {
            do {
                try await Task.detached { try location.makeFolder(folder) }.value
                ActivityLog.shared.record(.files,"Created folder",location.logTarget,.success)
                if enter { pane.navigate(location.entering(folder)) }
                else { pane.load(location,reset:false,highlighting:Entry(folder,true).id) }
                dismiss()
            } catch {
                ActivityLog.shared.record(.files,"Folder creation failed",location.logTarget,.failed)
                issue = error.localizedDescription; saving = false
            }
        }
    }
}

struct Pane:View {
    @ObservedObject var pane:Browser
    @ObservedObject var other:Browser
    let left:Bool
    let busy:Bool
    let review:([Entry])->Void
    let drop:()->Void
    let finderDrop:([URL])->Void
    @EnvironmentObject private var tabs:Tabs
    @EnvironmentObject private var transfers:Transfers
    @State private var confirmDisconnect = false
    private func disconnect() {
        if transfers.busy { confirmDisconnect = true }
        else { pane.disconnect() }
    }
    private var here:Location { pane.location }
    private var canCreate:Bool { pane.ready && here.acceptsFiles && !busy }
    private var canTransfer:Bool { !busy && other.ready && other.location.acceptsFiles && pane.ready }
    private var action:String { transferVerb(here,other.location) }
    var body:some View {
        VStack(spacing:0) {
            toolbar
            HStack(spacing:8) {
                pathBar
                if here.provider != .local {
                    Button(action:disconnect) {
                        Label("Disconnect",systemImage:"eject").font(.system(size:12,weight:.medium))
                            .padding(.horizontal,9).frame(height:34).surface(8,color:Ink.subtle)
                    }.buttonStyle(.plain).fixedSize().help("Close this location and return to your Mac")
                }
            }.padding(.horizontal,13).padding(.bottom,12)
            Divider()
            filters
            Divider()
            contents.background(Ink.field)
            Divider()
            footer
        }.frame(minWidth:335,maxWidth:.infinity,maxHeight:.infinity)
        .background(Ink.bar).clipShape(RoundedRectangle(cornerRadius:14))
        .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(Ink.line).allowsHitTesting(false))
        .alert("Disconnect this file pane?",isPresented:$confirmDisconnect) {
            Button("Keep browsing",role:.cancel) {}
            Button("Disconnect") { pane.disconnect() }
        } message: {
            Text("Active and queued transfers will continue. To stop them, use the transfer manager.")
        }
        .sheet(isPresented:$pane.configure) { Connect(pane:pane,draft:pane.initialDraft ?? here) }
        .sheet(isPresented:$pane.newFolder) { FolderSheet(pane:pane) }
        .onAppear { if !pane.loading && pane.rows.isEmpty && pane.error.isEmpty { pane.load(here) } }
    }
    private var toolbar:some View {
        HStack(spacing:10) {
            Menu {
                Button("Open location…") { pane.initialDraft = nil; pane.configure = true }
                ForEach(["Home","Desktop","Documents","Downloads"],id:\.self) { name in
                    Button(name) { pane.load(name == "Home" ? Location() : Location().entering(name)) }
                }
                Divider()
                SavedHostMenu(pane:pane)
                Button("SFTP server…") { pane.initialDraft = Location(provider:.sftp,path:"."); pane.configure = true }
                Button("Amazon S3…") { pane.initialDraft = Location(provider:.s3,path:""); pane.configure = true }
                Divider()
                if here.provider != .local { Button("Disconnect",action:disconnect) }
                Button("Copy folder path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(here.label,forType:.string)
                }
            } label: {
                HStack(spacing:8) {
                    Image(systemName:here.symbol).foregroundStyle(here.color).frame(width:30,height:30).surface(8,color:here.color.opacity(0.1))
                    Text(here.fileLink?.host.title ?? here.providerTitle).font(.headline).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth:here.fileLink == nil ? nil : 108)
                }
            }.menuStyle(.borderlessButton).tint(here.color).fixedSize().help("Change location")
            if here.provider == .s3 && !here.bucket.isEmpty {
                Text(here.bucket).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(Ink.quiet).help(here.bucket)
            }
            Spacer(minLength:2)
            if here.provider != .s3 {
                Button {
                    if here.provider == .local { tabs.open(path:here.path) }
                    else if let link = here.fileLink { tabs.connect(link.host) }
                    else { tabs.open(Host(address:here.account,port:here.sftpPort.map(String.init) ?? "",identityID:here.identityID)) }
                } label: { Image(systemName:"terminal").frame(width:22,height:28) }.help("Open terminal tab")
            }
            Button { pane.load(here,reset:false) } label: { Image(systemName:"arrow.clockwise").frame(width:22,height:28) }.help("Refresh folder")
            if pane.chosen.count == 1, let file = pane.chosen.first, !file.folder, here.provider != .s3 {
                Button { DraftEditor.open(pane,file) } label: {
                    Image(systemName:"square.and.pencil").frame(width:22,height:28)
                }.help("Edit as text")
            }
            Menu {
                Button { DraftEditor.open(pane) } label: { Label("New file…",systemImage:"doc.badge.plus") }
                Button { pane.newFolder = true } label: { Label("New folder…",systemImage:"folder.badge.plus") }
            } label: {
                Label("New",systemImage:"plus").font(.system(size:12,weight:.semibold))
                    .padding(.horizontal,9).frame(height:30).surface(8,color:Ink.mint.opacity(0.09)).foregroundStyle(Ink.mint)
            }.menuStyle(.borderlessButton).fixedSize().disabled(!canCreate).help("New file or folder")
        }.buttonStyle(.plain).padding(.horizontal,14).frame(height:56).disabled(pane.loading)
    }
    private var pathBar:some View {
        let trail = here.crumbs
        return HStack(spacing:7) {
            Button { pane.history(back:true) } label: { Image(systemName:"chevron.left").frame(width:16,height:24) }.disabled(pane.previous.isEmpty).help("Back")
            Button { pane.history(back:false) } label: { Image(systemName:"chevron.right").frame(width:16,height:24) }.disabled(pane.nextLocations.isEmpty).help("Forward")
            Button { pane.navigate(here.parent()) } label: { Image(systemName:"arrow.up").frame(width:20,height:24) }.disabled(here == here.parent()).help("Parent folder")
            Divider().frame(height:14)
            if trail.count > 2 {
                Menu {
                    ForEach(0..<(trail.count-2),id:\.self) { i in Button(trail[i].caption) { pane.navigate(trail[i]) } }
                } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).tint(Ink.quiet).fixedSize()
            }
            if trail.count > 1 {
                Button(trail[trail.count-2].caption) { pane.navigate(trail[trail.count-2]) }.foregroundStyle(Ink.quiet)
                Image(systemName:"chevron.right").font(.caption2).foregroundStyle(.tertiary)
            }
            Text(here.caption).fontWeight(.semibold).layoutPriority(1).help(here.label)
            Spacer(minLength:0)
        }.font(.callout).buttonStyle(.plain).lineLimit(1).truncationMode(.middle)
        .padding(.horizontal,8).frame(height:34).surface(8,color:Ink.field)
        .disabled(pane.loading)
    }
    private var filters:some View {
        HStack(spacing:7) {
            Image(systemName:"magnifyingglass")
            TextField("Filter files",text:$pane.filter).textFieldStyle(.plain)
            if !pane.filter.isEmpty {
                Button { pane.filter = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain)
            }
            Menu {
                if here.provider == .local {
                    Toggle("Show hidden files",isOn:$pane.showHidden).disabled(pane.loading)
                    Divider()
                }
                Picker("Sort by",selection:$pane.ordering) {
                    ForEach(FileOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            } label: { Label(pane.ordering.rawValue,systemImage:"arrow.up.arrow.down") }.menuStyle(.borderlessButton).tint(Ink.quiet).fixedSize()
        }.font(.callout).foregroundStyle(Ink.quiet).padding(.horizontal,16).frame(height:40)
        .onChange(of:pane.showHidden) { _,_ in pane.load(here,reset:false) }
        .onChange(of:pane.filter) { _,_ in pane.selection.removeAll() }
    }
    private var contents:some View {
        FileTable(pane:pane,other:other,entries:pane.shown,selected:pane.selection,reveal:pane.reveal,
                  left:left,canTransfer:canTransfer,canDrop:canCreate,canCreate:canCreate,review:review,drop:drop,finderDrop:finderDrop,shareFiles:{ urls in
                      tabs.sharing.choose(urls)
                      tabs.selected = "Share"
                  })
            .overlay {
                if let link = here.fileLink,link.run.phase == .starting {
                    ScrollView {
                        VStack(alignment:.leading,spacing:14) {
                            Label("Connecting to "+link.host.address,systemImage:"server.rack").font(.headline)
                            SSHStatus(run:link.run)
                        }.padding(18).frame(maxWidth:450).surface().padding(12)
                    }
                } else if pane.loading { ProgressView("Loading…").controlSize(.small) }
                else if !pane.error.isEmpty {
                    VStack(spacing:10) {
                        Image(systemName:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                        Text(pane.error).multilineTextAlignment(.center).textSelection(.enabled)
                        if let link = here.fileLink {
                            Button("Reconnect") {
                                do { try pane.browse(link.host,folder:here.path) }
                                catch { tabs.issue = error.localizedDescription }
                            }
                            if here.path != "." && link.run.phase == .running {
                                Button("Open home folder") { var home = here; home.path = "."; pane.load(home) }
                            }
                        } else { Button("Try again") { pane.load(here,reset:false) } }
                    }.padding(14).centeredPlaceholder()
                } else if pane.shown.isEmpty {
                    VStack(spacing:9) {
                        Image(systemName:pane.filter.isEmpty ? "folder" : "magnifyingglass").font(.title).foregroundStyle(Ink.quiet)
                        Text(!pane.filter.isEmpty ? "No matches" : here.acceptsFiles ? "This folder is empty" : "No buckets found").fontWeight(.medium)
                        if canCreate && pane.filter.isEmpty { Button("Create a folder") { pane.newFolder = true } }
                    }.centeredPlaceholder()
                }
            }
        }
        private var footer:some View {
        HStack {
            Text(pane.selection.isEmpty ? "\(pane.shown.count) items" : "\(pane.selection.count) selected")
            Spacer()
            if !pane.selection.isEmpty {
                Button("Clear") { pane.selection.removeAll() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                Divider().frame(height:12)
            }
            Button("Select all files") { pane.selectFiles() }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                .disabled(!pane.shown.contains { !$0.folder }).help("Select all visible files (⌘A)")
        }.font(.caption).foregroundStyle(Ink.quiet).padding(.horizontal,16).frame(height:36)
    }
}


// The workspace button targets the right pane. Each location menu targets its own pane.
struct SavedHostMenu:View {
    let pane:Browser
    @EnvironmentObject private var tabs:Tabs
    @AppStorage("savedHosts.v1") private var savedHosts = Data()
    private var servers:[Host] {
        let items = (try? JSONDecoder().decode([Host].self,from:savedHosts)) ?? []
        return items.sorted { $0.favorite != $1.favorite ? $0.favorite : $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    @AppStorage("vault.connections.v1") private var data = Data()
    private var saved:[SavedConnection] {
        let items = (try? JSONDecoder().decode([SavedConnection].self,from:data)) ?? []
        return items.sorted { $0.favorite != $1.favorite ? $0.favorite : $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    var body:some View {
        Menu {
            if !servers.isEmpty {
                Section("SSH hosts · Browse via SFTP") {
                    ForEach(servers) { host in
                        Button(host.name.isEmpty ? host.address : host.title+" · "+host.address) {
                            tabs.browse(host,in:pane)
                        }
                    }
                }
            }
            if !saved.isEmpty {
                Section("File connections") {
                    ForEach(saved) { item in
                        Button(item.name+" · "+item.location.provider.rawValue) {
                            tabs.openFiles(item,in:pane)
                        }
                    }
                }
            }
            Divider()
            Button("Manage hosts…") { tabs.hostSearch = ""; tabs.selected = "Hosts" }
        } label: { Label("Saved hosts",systemImage:"server.rack") }
    }
}
