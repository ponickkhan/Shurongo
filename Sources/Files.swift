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
    @AppStorage("files.left.cards") private var leftCards = false
    @AppStorage("files.right.cards") private var rightCards = false
    private var cards:Bool { left ? leftCards : rightCards }
    @AppStorage("files.showDates") private var showDates = true
    @State private var properties:FileDetails?
    private func inspect(_ entry:Entry) { properties = FileDetails(entry,in:here) }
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
            if let run = here.fileLink?.run,run.phase == .running,!run.passwordIssue.isEmpty {
                HStack {
                    Text(run.passwordIssue).font(.callout).foregroundStyle(Ink.warning)
                    Button { run.dismissPasswordIssue() } label: { Image(systemName:"xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Dismiss")
                }.padding(.horizontal,14).padding(.bottom,8)
            }
            HStack(spacing:8) {
                pathBar
                if here.provider != .local {
                    RowAction("Disconnect "+here.label+" and return to this Mac","eject",size:32,action:disconnect)
                        .foregroundStyle(Ink.quiet)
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
        .sheet(item:$properties) { details in FileProperties(details:details) }
        .sheet(isPresented:$pane.newFolder) { FolderSheet(pane:pane) }
        .onAppear { if !pane.visited && !pane.loading && pane.rows.isEmpty && pane.error.isEmpty { pane.load(here) } }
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
                    else {
                        let host = here.fileLink?.host ?? Host(address:here.account,port:here.sftpPort.map(String.init) ?? "",identityID:here.identityID)
                        tabs.open(host,fromFile:here.path)
                    }
                } label: { Image(systemName:"terminal").frame(width:22,height:28) }.help(here.provider == .local ? "Open terminal here" : "Open a new SSH shell here · requires shell access and a separate login")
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
            DirectoryLayout(cards:left ? $leftCards : $rightCards)
            Menu {
                Toggle("Show dates",isOn:$showDates)
                if here.provider == .local {
                    Toggle("Show hidden files",isOn:$pane.showHidden).disabled(pane.loading)
                }
                Divider()
                Picker("Sort by",selection:$pane.ordering) {
                    ForEach(FileOrder.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                }
            } label: { Label(pane.ordering.rawValue,systemImage:"arrow.up.arrow.down") }.menuStyle(.borderlessButton).tint(Ink.quiet).fixedSize()
        }.font(.callout).foregroundStyle(Ink.quiet).padding(.horizontal,16).frame(height:40)
        .onChange(of:pane.showHidden) { _,_ in pane.load(here,reset:false) }
        .onChange(of:pane.filter) { _,_ in pane.selection.removeAll() }
    }
    private var contents:some View {
        FileTable(cards:cards,pane:pane,other:other,entries:pane.shown,selected:pane.selection,reveal:pane.reveal,
                  left:left,canTransfer:canTransfer,canDrop:canCreate,canCreate:canCreate,review:review,drop:drop,finderDrop:finderDrop,showDates:showDates,inspect:inspect,shareFiles:{ urls in
                      tabs.sharing.choose(urls)
                      tabs.selected = "Share"
                  }).id(cards)
            .overlay {
                if let link = here.fileLink,link.run.phase == .starting {
                    ScrollView {
                        VStack(alignment:.leading,spacing:14) {
                            Label("Connecting to "+link.host.address,systemImage:"server.rack").font(.headline)
                            SSHStatus(run:link.run).id(link.run.id)
                        }.padding(18).frame(maxWidth:450).surface().padding(12)
                    }
                } else if pane.loading { ProgressView("Loading…").controlSize(.small) }
                else if !pane.error.isEmpty {
                    VStack(spacing:10) {
                        Image(systemName:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                        Text(pane.error).multilineTextAlignment(.center).textSelection(.enabled)
                        if let link = here.fileLink {
                            Button("Reconnect") {
                                do { try pane.browse(link.host,folder:here.path,auth:link.auth) }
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
            if pane.selection.count == 1 {
                Button { if let entry = pane.chosen.first { inspect(entry) } } label: {
                    Image(systemName:"info.circle").font(.system(size:14)).frame(width:24,height:24)
                }.buttonStyle(.plain).help("Properties (⌘I)").accessibilityLabel("Properties")
            }
            if !pane.selection.isEmpty {
                RowAction("Clear selection","xmark",size:26) { pane.selection.removeAll() }
                Divider().frame(height:12)
            }
            RowAction("Select all visible files · ⌘A","checklist",size:26) { pane.selectFiles() }
                .disabled(!pane.shown.contains { !$0.folder })
        }.font(.caption).foregroundStyle(Ink.quiet).padding(.horizontal,16).frame(height:36)
    }
}


// Both the pane toolbar and the Files header use the same destinations.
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
        if !tabs.projectFolders.isEmpty {
            Section(tabs.workspaceTitle) {
                ForEach(tabs.projectFolders) { folder in
                    Button { tabs.openProjectFolder(folder,in:pane === tabs.left ? .left : .right) } label: {
                        Label(folder.label,systemImage:folder.symbol)
                    }
                }
            }
        }
        Section("Amazon S3") {
            ForEach(saved.filter { $0.location.provider == .s3 }) { item in
                Button(item.name+" · "+(item.location.bucket.isEmpty ? "All buckets" : item.location.bucket)) {
                    tabs.openFiles(item,in:pane)
                }
            }
            Button("One-time S3 connection…") { pane.initialDraft = Location(provider:.s3,path:""); pane.configure = true }
        }
        Section("SFTP") {
            ForEach(saved.filter { $0.location.provider == .sftp }) { item in
                Button(item.name+" · "+item.location.account) { tabs.openFiles(item,in:pane) }
            }
            Button("One-time SFTP connection…") { pane.initialDraft = Location(provider:.sftp,path:"."); pane.configure = true }
        }
        if !servers.isEmpty {
            Section("Browse SSH hosts via SFTP") {
                ForEach(servers) { host in
                    Button(host.name.isEmpty ? host.address : host.title+" · "+host.address) {
                        tabs.browse(host,in:pane)
                    }
                }
            }
        }
        Divider()
        Button("Manage connections…") { tabs.hostSearch = ""; tabs.selected = "Connections" }
    }
}


private struct FileProperties:View {
    let details:FileDetails
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    private var entry:Entry { details.entry }
    private func row(_ label:String,_ value:String) -> some View {
        GridRow(alignment:.firstTextBaseline) {
            Text(label).foregroundStyle(Ink.quiet)
            Text(verbatim:value).textSelection(.enabled).lineLimit(4).truncationMode(.middle)
                .frame(maxWidth:.infinity,alignment:.leading)
        }
    }
    private func date(_ value:Date) -> String {
        value.formatted(date:.long,time:.standard) + " " + (TimeZone.current.abbreviation(for:value) ?? "")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Image(systemName:entry.artwork.0).font(.system(size:24)).foregroundStyle(Ink.mint)
                    .frame(width:48,height:48).surface(12,color:Ink.highlight)
                VStack(alignment:.leading,spacing:4) {
                    Text("Properties").overline()
                    Text(verbatim:entry.name).font(.title3.bold()).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
            }
            Grid(alignment:.leading,horizontalSpacing:20,verticalSpacing:11) {
                row("Kind",details.kind)
                row("Location",details.origin)
                row("Path",details.path)
                if let size = entry.size { row("Size",formattedBytes(size)+"  ("+size.formatted()+" bytes)") }
                Divider()
                row("Modified",entry.metadata.modified.map(date) ?? "Unavailable")
                if let created = entry.metadata.created { row("Created",date(created)) }
                if let value = entry.metadata.permissions { row("Permissions",String(format:"%04o",value)) }
                if let uid = entry.metadata.userID,let gid = entry.metadata.groupID { row("Owner / group","UID "+String(uid)+"   ·   GID "+String(gid)) }
                if let value = entry.metadata.storageClass { row("Storage class",value) }
                if let tag = entry.tag { row("ETag",tag) }
            }.font(.system(size:13)).padding(16).surface()
            HStack {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(details.path,forType:.string)
                } label: {
                    Label(copied ? "Copied" : "Copy path",systemImage:copied ? "checkmark" : "doc.on.doc")
                }.buttonStyle(ActionStyle(primary:false))
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:490).formSurface().onExitCommand { dismiss() }
    }
}
