import SwiftUI

struct EnvironmentMark:View {
    let value:SessionEnvironment?
    var body:some View {
        if let value {
            Text(value.rawValue).font(.system(size:11,weight:.medium))
                .foregroundStyle(value == .production ? Ink.warning : Ink.quiet)
                .padding(.horizontal,7).frame(height:20)
                .background((value == .production ? Ink.warning : Ink.quiet).opacity(0.10),in:RoundedRectangle(cornerRadius:5))
                .fixedSize()
        }
    }
}

struct ProjectEditor:View {
    enum Section:String,CaseIterable,Identifiable {
        case terminals = "Terminals", files = "Files", tunnels = "Port forwarding"
        var id:Self { self }
    }
    @ObservedObject var tabs:Tabs
    @State private var layout:ProjectLayout
    @State private var section:Section = .terminals
    @State private var query = ""
    @State private var error = ""
    @State private var saveCopy = false
    @State private var selectedFolder:UUID?
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focus:Bool
    private let catalog:ProjectCatalog
    private let capture:Bool
    private let original:Project?
    private var draft:Project { layout.result }

    init(tabs:Tabs,project:Project? = nil,section:Section = .terminals) {
        _section = State(initialValue:section)
        self.tabs = tabs
        let source = project ?? tabs.projectDraft()
        capture = project == nil
        original = tabs.projectStore.find(source.id)
        _layout = State(initialValue:ProjectLayout(source))
        catalog = .current()
    }

    private func save() {
        var next = draft
        if saveCopy { next.id = UUID() }
        for i in next.folders.indices where next.folders[i].target?.kind == .s3 {
            if !next.folders[i].path.isEmpty && !next.folders[i].path.hasSuffix("/") { next.folders[i].path += "/" }
        }
        guard saveCopy || original == tabs.projectStore.find(next.id) else {
            error = "This project changed in another window. Reopen it to edit the latest version."
            return
        }
        do {
            try tabs.projectStore.save(next)
            if capture { tabs.associate(next) }
            else if let original,original.terminals != next.terminals || original.splits != next.splits ||
                original.stacked != next.stacked || original.selected != next.selected || original.focused != next.focused {
                tabs.switcher?.find(next.id)?.applyOpeningLayout(next)
            }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
    private func title(_ page:Section) -> String {
        switch page {
        case .terminals: return "Terminals  \(layout.tabs.count)"
        case .files: return "Files  \(layout.project.folders.count)"
        case .tunnels: return "Port forwarding  \(layout.project.tunnels.count)"
        }
    }
    var body:some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:16) {
                HStack(spacing:14) {
                    Text(capture ? "Save layout" : original == nil ? "New project" : "Edit project")
                        .font(.system(size:20,weight:.semibold)).tracking(-0.4)
                    TextField("Project name",text:$layout.project.name).focused($focus)
                    Button { layout.project.pinned.toggle() } label: {
                        Image(systemName:layout.project.pinned ? "pin.fill" : "pin")
                            .foregroundStyle(layout.project.pinned ? Ink.mint : Ink.quiet)
                            .frame(width:34,height:34).surface(8,color:Ink.field)
                    }.buttonStyle(.plain).help("Pin project").accessibilityLabel("Pin project")
                }
                ChoiceStrip("Project contents",$section,Section.allCases,label:title)
            }.padding(20)
            Divider()
            Group {
                switch section {
                case .terminals: terminals
                case .files: files
                case .tunnels: tunnels
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).background(Ink.canvas)
            Divider()
            HStack(spacing:12) {
                if capture,let original {
                    Toggle("Save a copy",isOn:$saveCopy).onChange(of:saveCopy) { _,copy in
                        if copy && layout.project.name == original.name { layout.project.name += " copy" }
                        else if !copy && layout.project.name == original.name+" copy" { layout.project.name = original.name }
                    }
                }
                if !error.isEmpty { Text(error).foregroundStyle(Ink.warning) }
                else if let problem = draft.folders.compactMap(\.problem).first { Text("Files · "+problem).foregroundStyle(Ink.warning) }
                else if !draft.valid { Text("Add at least one terminal, file location or tunnel.").foregroundStyle(Ink.quiet) }
                else {
                    Text(original != nil && !capture ? "Changes update this workspace. Running terminals stay open." : "Saving a project starts no connections.")
                        .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button(original == nil || saveCopy ? "Save project" : "Save changes",action:save)
                    .buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                    .disabled(!draft.valid || draft.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                              draft.folders.contains { $0.problem != nil })
            }.font(.callout).padding(.horizontal,20).frame(height:68)
        }.frame(width:780,height:574).formSurface()
            .onAppear { focus = layout.project.name.isEmpty }
            .onChange(of:layout.project.name) { error = "" }
            .onChange(of:section) { query = "" }
    }

    private var terminals:some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:12) {
                SearchBox(text:$query,hint:"Find a terminal")
                ScrollView {
                    VStack(alignment:.leading,spacing:3) {
                        if query.isEmpty || "local studio shell".localizedCaseInsensitiveContains(query) {
                            Text("ON THIS MAC").overline().padding(.vertical,5)
                            source(.local(path:Location().path,studio:false),"Login shell")
                            source(.local(path:Location().path,studio:true),"Studio shell")
                        }
                        Text("SAVED SSH").overline().padding(.top,14).padding(.bottom,5)
                        let hosts = catalog.hosts.filter { matches($0.title+" "+$0.endpointID+" "+$0.group) }
                        if hosts.isEmpty {
                            Text(query.isEmpty ? "Save an SSH host in Connections to add it here." : "No matching hosts.")
                                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                        }
                        ForEach(hosts) { host in source(.ssh(.ssh(host)),host.projectAddress) }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }.scrollBounceBehavior(.basedOnSize)
            }.padding(16).frame(width:246).background(Ink.rail)
            Divider()
            VStack(alignment:.leading,spacing:12) {
                HStack {
                    Text("Opening layout").font(.headline)
                    Spacer()
                    if !draft.splits.isEmpty {
                        ChoiceStrip("Split orientation",$layout.project.stacked,[false,true]) { $0 ? "Stacked" : "Side by side" }.frame(width:208)
                    }
                }.frame(height:34)
                if layout.tabs.isEmpty {
                    ProjectPlaceholder(title:"Add your first terminal",subtitle:"Choose a shell or SSH host on the left.\nAdd a second tab to create a split.")
                } else {
                    ScrollView {
                        VStack(alignment:.leading,spacing:12) {
                            preview
                            DirectoryItems(items:layout.tabs,cards:false,move:{ layout.move($0,to:$1) }) { tab in row(tab) }
                        }
                    }.scrollBounceBehavior(.basedOnSize)
                    Text("Select the pane to focus on open. Drag tabs to reorder.").font(.callout).foregroundStyle(Ink.quiet)
                }
            }.padding(18).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
        }
    }
    private func matches(_ value:String) -> Bool { query.isEmpty || value.localizedCaseInsensitiveContains(query) }
    private func source(_ pane:ProjectTerminal,_ detail:String) -> some View {
        Button { layout.add(pane) } label: {
            HStack(spacing:10) {
                Image(systemName:pane.environment == .local ? "terminal" : "server.rack").foregroundStyle(Ink.symbol)
                VStack(alignment:.leading,spacing:3) {
                    Text(pane.title == "SSH host" ? detail : pane.title).fontWeight(.medium)
                    Text(pane.environment == .production ? "Production · "+detail : detail).font(.caption)
                        .foregroundStyle(pane.environment == .production ? Ink.warning : Ink.quiet).truncationMode(.middle)
                }.lineLimit(1)
                Spacer(minLength:0)
                Image(systemName:"plus").foregroundStyle(Ink.mint)
            }.padding(.horizontal,8).frame(height:46).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help("Add "+pane.title+" · "+detail)
    }
    private var preview:some View {
        let axis = layout.project.stacked ? AnyLayout(VStackLayout(spacing:5)) : AnyLayout(HStackLayout(spacing:5))
        return axis {
            ForEach(layout.preview) { tab in
                let selected = tab.id == layout.focus
                Button { layout.select(tab.id) } label: {
                    HStack(spacing:8) {
                        Image(systemName:"terminal")
                        Text(tab.pane.title).lineLimit(1).font(.system(size:13,weight:.medium,design:.monospaced))
                        Spacer(minLength:0)
                        if selected { Image(systemName:"scope").help("Focused on open") }
                    }.padding(.horizontal,12).frame(maxWidth:.infinity,maxHeight:.infinity)
                        .foregroundStyle(selected ? Ink.mint : Ink.quiet)
                        .background(selected ? Ink.highlight : Ink.panel,in:RoundedRectangle(cornerRadius:6))
                        .overlay(RoundedRectangle(cornerRadius:6).strokeBorder(selected ? Ink.accent : Ink.line))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.padding(6).frame(height:82).surface(10,color:Ink.field)
    }
    private func row(_ tab:ProjectLayout.Tab) -> some View {
        let index = layout.tabs.firstIndex { $0.id == tab.id } ?? 0
        let previous = index > 0 ? layout.tabs[index-1].id : nil
        let next = index+1 < layout.tabs.count ? layout.tabs[index+1].id : nil
        let sibling = layout.partner(tab.id)
        let available = layout.tabs.filter { $0.id != tab.id && layout.partner($0.id) == nil }
        return HStack(spacing:10) {
            Button { layout.select(tab.id) } label: {
                HStack(spacing:10) {
                    Text("\(index+1)").monospacedDigit().frame(width:24,height:24)
                        .foregroundStyle(layout.focus == tab.id ? Ink.mint : Ink.quiet)
                        .background(layout.focus == tab.id ? Ink.highlight : Ink.field,in:RoundedRectangle(cornerRadius:6))
                    VStack(alignment:.leading,spacing:3) {
                        Text(tab.pane.title).fontWeight(.medium)
                        switch tab.pane {
                        case .local(let path,_): Text(path).font(.caption).foregroundStyle(Ink.quiet)
                        case .ssh(let link):
                            if let host = catalog.host(link) {
                                Text(host.projectAddress).font(.caption).foregroundStyle(Ink.quiet)
                            } else { Text("Choose a replacement host").font(.caption).foregroundStyle(Ink.warning) }
                        }
                    }.lineLimit(1).truncationMode(.middle)
                    Spacer(minLength:0)
                    EnvironmentMark(value:tab.pane.environment)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).help("Focus this pane on open")
            if case .ssh(let link) = tab.pane,!catalog.available(link) {
                Menu("Replace") {
                    ForEach(catalog.hosts) { host in
                        Button(host.title+" · "+host.projectAddress) { layout.replace(tab.id,with:.ssh(.ssh(host))) }
                    }
                }.menuStyle(.borderlessButton).fixedSize().disabled(catalog.hosts.isEmpty)
            } else if let sibling {
                Button { layout.separate(tab.id) } label: {
                    Label("Tab \((layout.tabs.firstIndex { $0.id == sibling.id } ?? 0)+1)",systemImage:layout.project.stacked ? "rectangle.split.1x2" : "rectangle.split.2x1")
                }.buttonStyle(.plain).foregroundStyle(Ink.mint).help("Separate from "+sibling.pane.title)
            } else if !available.isEmpty {
                Menu("Split") {
                    ForEach(available) { other in
                        Button("Tab \((layout.tabs.firstIndex { $0.id == other.id } ?? 0)+1) · "+other.pane.title) { layout.split(tab.id,with:other.id); layout.select(tab.id) }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }
            Menu {
                if case .ssh(let target) = tab.pane,catalog.available(target) {
                    Menu("Replace host") {
                        ForEach(catalog.hosts) { host in
                            Button(host.title+" · "+host.projectAddress) { layout.replace(tab.id,with:.ssh(.ssh(host))) }
                        }
                    }.disabled(catalog.hosts.isEmpty)
                } else if case .local(_,let studio) = tab.pane {
                    Button("Choose starting folder…") {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        if panel.runModal() == .OK,let url = panel.url { layout.replace(tab.id,with:.local(path:url.path,studio:studio)) }
                    }
                }
                if sibling != nil { Button("Separate panes") { layout.separate(tab.id) } }
                Button("Move up") { if let previous { layout.move(tab.id,to:previous) } }.disabled(previous == nil)
                Button("Move down") { if let next { layout.move(tab.id,to:next) } }.disabled(next == nil)
                Divider()
                Button("Remove from opening tabs") { layout.remove(tab.id) }
            } label: { Image(systemName:"ellipsis") }.rowOptions(tab.pane.title)
        }.padding(.horizontal,12).frame(height:48)
    }

    private var files:some View {
        HStack(spacing:0) {
            VStack(spacing:12) {
                locationPicker(nil)
                ScrollView {
                    VStack(spacing:3) {
                        ForEach(layout.project.folders) { folder in
                            Button { selectedFolder = folder.id } label: {
                                HStack(spacing:10) {
                                    Image(systemName:folder.symbol).frame(width:20)
                                    VStack(alignment:.leading,spacing:3) {
                                        Text(folder.title).fontWeight(.medium)
                                        Text(folder.address).font(.caption).foregroundStyle(Ink.quiet).truncationMode(.middle)
                                    }.lineLimit(1)
                                    Spacer(minLength:0)
                                    if folder.problem != nil || folder.target.map({ !catalog.available($0) }) == true {
                                        Image(systemName:"exclamationmark.circle").foregroundStyle(Ink.warning)
                                    }
                                }.padding(.horizontal,10).frame(height:50).contentShape(Rectangle())
                            }.buttonStyle(SidebarStyle()).help(folder.label)
                                .background(selection == folder.id ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                        }
                    }
                }
            }.padding(14).frame(width:260).background(Ink.rail)
            Divider()
            if let id = selection,let i = layout.project.folders.firstIndex(where:{ $0.id == id }) {
                let folder = layout.project.folders[i]
                let s3 = folder.target?.kind == .s3
                VStack(alignment:.leading,spacing:15) {
                    HStack {
                        Label(folder.providerName,systemImage:folder.symbol).font(.headline)
                        Spacer()
                        Button("Remove shortcut") {
                            layout.project.folders.remove(at:i)
                            selectedFolder = nil
                        }.buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Keep the original files and connection")
                    }
                    locationPicker(folder)
                    if let link = folder.target,!catalog.available(link) {
                        Text("This connection changed. Choose its replacement above.").foregroundStyle(Ink.warning)
                    }
                    if s3 { folderField("Bucket or paste an s3:// address","All buckets",id,\.bucket) }
                    folderField(s3 ? "Folder inside bucket" : "Starting folder",s3 ? "Bucket root" : "/path",id,\.path)
                    if let problem = folder.problem { Text(problem).foregroundStyle(Ink.warning) }
                    else if s3 { Text(folder.address).font(.system(size:12,design:.monospaced)).lineLimit(1)
                        .truncationMode(.middle).foregroundStyle(Ink.quiet).help(folder.address) }
                    Spacer(minLength:0)
                }.padding(22).id(id)
            } else {
                ProjectPlaceholder(title:"Add file locations",subtitle:"Choose local folders, S3 buckets or SFTP servers.\nAdd as many as you need and open them in either pane.")
            }
        }
    }
    private var selection:UUID? { selectedFolder ?? layout.project.folders.first?.id }
    private func locationPicker(_ existing:ProjectFolder?) -> some View {
        Menu {
            Button("Folder on this Mac…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                if panel.runModal() == .OK,let url = panel.url { choose(existing,Location(path:url.path),nil) }
            }
            ForEach([Provider.s3,Provider.sftp],id:\.self) { provider in
                let entries = catalog.files.filter { $0.location.provider == provider }
                if !entries.isEmpty {
                    SwiftUI.Section(provider == .s3 ? "Amazon S3" : "SFTP") {
                        ForEach(entries) { file in
                            Button(file.name+" · "+file.location.label) { choose(existing,file.location,.file(file)) }
                        }
                    }
                }
            }
            if !catalog.hosts.isEmpty {
                SwiftUI.Section("SFTP via SSH") {
                    ForEach(catalog.hosts) { host in
                        Button(host.title+" · "+host.projectAddress) {
                            choose(existing,Location(provider:.sftp,path:host.filesFolder ?? "."),.ssh(host))
                        }
                    }
                }
            }
        } label: {
            HStack {
                if existing == nil { Image(systemName:"plus") }
                Text(existing?.title ?? "Add location").lineLimit(1)
                Spacer()
            }.padding(.horizontal,12).frame(height:36).foregroundStyle(existing == nil ? Ink.mint : Ink.white)
        }.menuStyle(.borderlessButton).menuIndicator(.visible).padding(.horizontal,10).frame(maxWidth:.infinity,minHeight:36).surface(8,color:Ink.field)
    }
    private func folderField(_ label:String,_ hint:String,_ id:UUID,_ key:WritableKeyPath<ProjectFolder,String>) -> some View {
        VStack(alignment:.leading,spacing:5) {
            Text(label).font(.callout).foregroundStyle(Ink.quiet)
            TextField(hint,text:Binding(get:{ layout.project.folders.first { $0.id == id }?[keyPath:key] ?? "" },set:{ value in
                if let i = layout.project.folders.firstIndex(where:{ $0.id == id }) {
                    if key == \ProjectFolder.bucket { layout.project.folders[i].setBucket(value) }
                    else { layout.project.folders[i][keyPath:key] = value }
                }
            }))
        }
    }
    private func choose(_ existing:ProjectFolder?,_ location:Location,_ target:ProjectLink?) {
        guard var item = ProjectFolder(side:target == nil ? .left : .right,location:location,target:target) else { return }
        if let existing,let i = layout.project.folders.firstIndex(where:{ $0.id == existing.id }) {
            item.id = existing.id
            item.side = existing.side
            layout.project.folders[i] = item
        } else { layout.project.folders.append(item) }
        selectedFolder = item.id
    }
    private var tunnels:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Choose tunnels for this project").font(.headline)
                Spacer()
                SearchBox(text:$query,hint:"Find a tunnel")
            }
            if catalog.tunnels.isEmpty && layout.project.tunnels.isEmpty {
                ProjectPlaceholder(title:"No saved tunnels",subtitle:"Save a rule in Port forwarding, then add it here.")
            } else {
                ScrollView {
                    VStack(spacing:0) {
                        ForEach(layout.project.tunnels.filter { !catalog.available($0) }) { link in
                            HStack {
                                Text(link.name).lineLimit(1)
                                Text("Missing or changed").foregroundStyle(Ink.warning)
                                Spacer()
                                Button("Remove from project") { layout.project.tunnels.removeAll { $0.id == link.id } }
                            }.padding(14)
                        }
                        ForEach(catalog.tunnels.filter { matches($0.title+" "+$0.target) }) { tunnel in
                            let link = ProjectLink.tunnel(tunnel,hosts:catalog.hosts)
                            let checked = layout.project.tunnels.contains { $0.matches(link) }
                            Button {
                                layout.project.tunnels.removeAll { $0.id == link.id }
                                if !checked { layout.project.tunnels.append(link) }
                            } label: {
                                HStack(spacing:12) {
                                    Text(tunnel.title).fontWeight(.medium)
                                    Spacer()
                                    Text(tunnel.listenerLabel+" → "+tunnel.destinationLabel)
                                        .font(.system(size:12,design:.monospaced)).foregroundStyle(Ink.quiet)
                                    Text(link.fingerprint.isEmpty ? "Missing host" : checked ? "Remove from project" : "Add to project")
                                        .font(.callout.weight(.medium)).foregroundStyle(checked ? Ink.quiet : Ink.mint)
                                        .frame(width:147,alignment:.trailing)
                                }.lineLimit(1).padding(14).contentShape(Rectangle())
                            }.buttonStyle(SidebarStyle()).accessibilityAddTraits(checked ? .isSelected : [])
                                .disabled(link.fingerprint.isEmpty)
                        }
                    }.surface()
                }
                Text("Start and stop tunnels in Overview. Removing a shortcut keeps the saved rule and any running tunnel.").font(.callout).foregroundStyle(Ink.quiet)
            }
        }.padding(20)
    }
}

struct ProjectPlaceholder:View {
    let title:String
    let subtitle:String
    var body:some View {
        VStack(spacing:13) {
            HStack(spacing:5) {
                mini(true)
                VStack(spacing:5) { mini(false); mini(false) }
            }.frame(width:106,height:66).padding(6).surface(10,color:Ink.panel)
            Text(title).font(.system(size:16,weight:.semibold))
            Text(subtitle).multilineTextAlignment(.center).foregroundStyle(Ink.quiet).lineSpacing(3)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
    }
    private func mini(_ highlighted:Bool) -> some View {
        RoundedRectangle(cornerRadius:5).fill(highlighted ? Ink.highlight : Ink.subtle)
            .overlay(alignment:.topLeading) {
                HStack(spacing:3) {
                    Image(systemName:"chevron.right").font(.system(size:9,weight:.bold))
                    Capsule().frame(width:11,height:2)
                }.foregroundStyle(highlighted ? Ink.mint : Ink.quiet).padding(6)
            }
    }
}


