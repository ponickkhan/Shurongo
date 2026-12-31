import AppKit
import SwiftUI
import SwiftTerm

func mono(_ n:CGFloat=12)->Font{Font.system(size:n,design:.monospaced)}
func rule(_ vertical:Bool=false)->some View{Rectangle().fill(edge).frame(width:vertical ? 1:nil,height:vertical ? nil:1)}
func symbol(_ name:String,_ size:CGFloat=13,_ weight:Font.Weight = .medium)->some View{Image(systemName:name).font(.system(size:size,weight:weight))}
func fileIcon(_ path:String)->some View { SourceMark(path:path) }
struct StudioPress:ButtonStyle{
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.isEnabled) private var enabled
    let hover:Bool
    let primary:Bool
    func makeBody(configuration:Configuration)->some View{
        let lit=hover && enabled
        let tile=RoundedRectangle(cornerRadius:8,style:.continuous)
        configuration.label
            .foregroundStyle(primary && enabled ? side : lit ? ink : muted)
            .background{tile.fill((primary && enabled ? teal : ink).gradient)
                .opacity(primary && enabled ? (lit ? 1:0.92) : lit ? 0.11:0)}
            .overlay(tile.strokeBorder(ink.opacity(lit ? 0.12:0),lineWidth:0.7))
            .scaleEffect(configuration.isPressed && !reduce ? 0.91:1)
            .opacity(enabled ? 1:0.4)
            .animation(reduce ? nil:.easeOut(duration:0.14),value:lit)
            .animation(reduce ? nil:.snappy(duration:0.18),value:configuration.isPressed)
    }
}
struct Tool:View {
    var name:String,label:String
    var primary:Bool
    var act:()->Void
    @State private var hover=false
    init(_ name:String,_ label:String,primary:Bool=false,_ act:@escaping ()->Void){
        self.name=name;self.label=label;self.primary=primary;self.act=act
    }
    var body:some View{
        Button(action:act){
            symbol(name,14,primary ? .semibold:.medium).symbolRenderingMode(.hierarchical)
                .frame(width:30,height:29).contentShape(Rectangle())
        }.buttonStyle(StudioPress(hover:hover,primary:primary))
            .onHover{hover=$0}.help(label).accessibilityLabel(label)
    }
}
struct Switcher:View {
    var labels:[String]
    var index:Int
    var choose:(Int)->Void
    var body:some View{
        HStack(spacing:2) {ForEach(labels.indices,id:\.self){i in
            Button{choose(i)}label:{Text(labels[i]).font(.system(size:12,weight:.medium)).foregroundStyle(index==i ? ink:muted).frame(maxWidth:.infinity).frame(height:25)
                .background(index==i ? (StudioPalette.current.light ? studioPanel:studioHighlight) : SwiftUI.Color.clear,in:RoundedRectangle(cornerRadius:6))}
            .buttonStyle(.plain)
        }}.padding(3).background(ink.opacity(0.05),in:RoundedRectangle(cornerRadius:8))
    }
}
extension TerminalTabColors {
    static var current: Self {
        let colors = StudioPalette.current
        return Self(light:colors.light, carbon:colors.carbon, text:ink, panel:studioPanel,
                    subtle:SwiftUI.Color(colors.subtle), highlight:studioHighlight)
    }
}

struct TabChip: View {
    @EnvironmentObject var hub: Hub
    @ObservedObject var s: Session
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hover = false
    @State private var overHandle = false
    let moving: Bool
    let width: CGFloat
    let highlight: Namespace.ID

    private var active: Bool { s.id == hub.focus }
    private var badge: String {
        // A shell is just one pane of the workspace. Only agent sessions
        // override Studio's mark with a provider badge.
        if let provider = s.saved.chatProvider, agentNames.contains(provider) { return provider }
        return agentNames.contains(s.client) ? s.client : "studio.workspace"
    }
    private var canMove: Bool {
        hub.shown.contains { $0.id != s.id && $0.saved.pinned == s.saved.pinned }
    }
    private var fade: Animation? { reduced ? nil : .easeOut(duration:0.13) }

    @ViewBuilder private var status: some View {
        if s.request != nil { symbol("hand.raised.fill",12).foregroundStyle(gold).help("Approval needed") }
        else if s.speaking { ProgressView().controlSize(.mini) }
        else if s.unread { Circle().fill(teal).frame(width:7,height:7).help("Unread reply") }
        else if s.saved.pinned { symbol("pin.fill",11).foregroundStyle(blue) }
    }
    var body: some View {
        HStack(spacing:3) {
            TerminalBadge(symbol:badge, active:active, grip:canMove && (overHandle || moving), dragging:moving)
                .frame(width:35,height:30).contentShape(Rectangle())
                .onHover { overHandle = $0 }
            HStack(spacing:5) {
                Text(verbatim:s.displayTitle).font(.system(size:13,weight:.medium))
                    .lineLimit(1).truncationMode(.middle).layoutPriority(1)
                    .foregroundStyle(active || hover ? ink : muted)
                if width >= 200 && s.displayTitle == "Workspace" {
                    Text(verbatim:hub.projectName).lineLimit(1).truncationMode(.middle)
                        .font(.system(size:13)).foregroundStyle(muted)
                }
                Spacer(minLength:0)
                status
                if s.important { symbol("star.fill",10).foregroundStyle(gold) }
                if s.dirty { Circle().fill(gold).frame(width:6,height:6).help("Unsaved changes") }
            }
            if !s.saved.pinned && hub.shown.count > 1 {
                Button { hub.archive(s) } label: {
                    symbol("xmark",10,.semibold).foregroundStyle(muted)
                        .opacity(hover || contrast == .increased ? 1:0)
                        .frame(width:22,height:22).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Hide "+s.displayTitle)
                 .help("Hide tab and keep its session").disabled(s.dirty || s.speaking)
            }
        }
        .padding(.leading,7).padding(.trailing,10).frame(width:width,height:30)
        .contentShape(Rectangle())
        .background {
            if active || moving {
                if active && !reduced {
                    WorkspaceSelection(lifted:moving).matchedGeometryEffect(id:"studio-tab",in:highlight)
                } else { WorkspaceSelection(lifted:moving) }
            } else { Capsule().fill(ink.opacity(hover ? 0.055:0)) }
        }
        .animation(fade,value:hover).onHover { hover = $0 }
        .onTapGesture { if !active {hub.open(s)} }
        .accessibilityAddTraits(active ? [.isButton,.isSelected] : .isButton)
        .accessibilityAction { hub.open(s) }
        .contextMenu {
            SessionActions(s:s)
            if canMove {
                Button("Move tab left") { hub.move(s,by:-1) }
                Button("Move tab right") { hub.move(s,by:1) }
            }
            Button("Reveal worktree in Finder"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:s.dir.path)}
            Button("Hide tab"){hub.archive(s)}.disabled(s.saved.pinned || hub.shown.count < 2)
        }
    }
}
struct Top:View {
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduced
    @EnvironmentObject var hub:Hub
    @State var list=false
    var body:some View {
        HStack(spacing:6){
            Spacer().frame(width:6)
            Tool("sidebar.left","Toggle explorer"){hub.showRail.toggle()}
            Tool("rectangle.stack","Sessions  ⇧⌘S"){hub.sessionList.toggle()}
                .overlay(alignment:.topTrailing){if hub.tabs.contains(where:{$0.unread}){Circle().fill(teal).frame(width:6,height:6)}}
                .popover(isPresented:$hub.sessionList){SessionList().environmentObject(hub)}
            rule(true).frame(height:19).padding(.horizontal,5)
            GeometryReader { geo in
                let sessions = hub.shown
                let count = CGFloat(max(sessions.count,1))
                let step = min(245,max(156,floor(geo.size.width/count)))
                StudioTabStrip(ids:sessions.map(\.id),current:hub.focus,stride:step,
                               pinned:sessions.prefix(while:{$0.saved.pinned}).count,titlebar:true,
                               select:{ i,_ in if hub.focus != sessions[i].id {hub.open(sessions[i])} },
                               reorder:{ from,to in hub.move(sessions[from],by:to-from) }) { i,moving in
                    let s=sessions[i]
                    TabChip(s:s,moving:moving,width:step-2,highlight:highlight)
                        .help(s.displayTitle+"\n"+(s.saved.brief ?? s.currentBranch))
                }
            }.frame(height:42)
            Tool("point.3.connected.trianglepath.dotted","Plan a feature  ⇧⌘P"){hub.beginPlan()}.disabled(hub.blocked)
            Tool("square.and.pencil","New session  ⌘T"){hub.setupFlow = .chat;hub.creating=true}
            Tool("checkmark.seal","Review changes, timeline and checks  ⇧⌘R"){hub.reviewPage=0;hub.reviewing=true}
            Tool("bubble.left.and.bubble.right","Toggle chat  ⇧⌘J"){hub.chatVisible.toggle()}
            rule(true).frame(height:19)
            Tool("checklist","Tasks  ⇧⌘K"){hub.inspecting=true}
                .overlay(alignment:.topTrailing){
                    if hub.batch.contains(where:{!(hub.scores[$0.id] ?? []).isEmpty}){
                        Circle().fill(gold).frame(width:6,height:6)
                    }
                }
        }.padding(.trailing,11).frame(height:52).background(studioBar)
    }
}
struct Explorer:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    var fileActions:FileActions{FileActions(s:s,hub:hub)}
    @State private var query=""
    @State private var folded=Set<String>()
    @State private var historyOpen=false
    @State private var hover=""
    @FocusState private var searching:Bool
    var paths:[String] {
        let all = s.tree ? s.live.keys.sorted():s.visible
        return all.filter{query.isEmpty || $0.localizedCaseInsensitiveContains(query)}
    }
    func row(_ name:String)->some View {
        let clash=hub.scores[s.id]?.first(where:{$0.path==name})
        let selected=name==s.file
        return Button{
            s.openFile(name,mode:s.tree ? nil:.changes)
        }label:{
            HStack(spacing:7){
                fileIcon(name)
                Text((name as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Spacer(minLength:2)
                if let clash {
                    symbol("square.on.square",11).foregroundStyle(gold).help(clash.kind+" · "+clash.other)
                }
                if s.live[name] != s.base[name]{
                    Text(s.live[name]==nil ? "D":s.base[name]==nil ? "A":"M").font(mono(11)).foregroundStyle(s.live[name]==nil ? coral:s.base[name]==nil ? teal:gold)
                }
            }.padding(.leading,25).padding(.trailing,10).frame(height:29).frame(maxWidth:.infinity)
            .background(ink.opacity(selected ? 0.1:hover==name ? 0.052:0),in:RoundedRectangle(cornerRadius:7))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{if $0{hover=name}else if hover==name{hover=""}}.help(name)
        .contextMenu{
            if s.live[name] != nil{
                Button("Show in Files"){s.reveal(name)}
                Button("Rename…"){fileActions.rename(name)}
                Button("Move to…"){fileActions.move(name)}
                Button("Move to Trash…",role:.destructive){fileActions.remove(name)}
                Divider()
            }
            Button{NSPasteboard.general.clearContents();NSPasteboard.general.setString(name,forType:.string)}label:{Label("Copy relative path",systemImage:"doc.on.doc")}
            Button{NSWorkspace.shared.activateFileViewerSelecting([s.dir.appendingPathComponent(name)])}label:{Label("Reveal in Finder",systemImage:"folder")}.disabled(s.live[name]==nil)
            Divider()
            Button{
                hub.chatVisible=true
                AttachButton(items:$s.attachments,warning:$s.fileWarning).add([s.dir.appendingPathComponent(name)])
            }label:{Label("Attach saved file to chat",systemImage:"paperclip")}
            .disabled(hub.direct || s.live[name]==nil || s.interactive)
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack(spacing:6){
                Button{hub.showProjects()}label:{
                    HStack(spacing:6){
                        symbol(hub.project==nil && !hub.direct ? "square.3.layers.3d":"folder",17).foregroundStyle(blue)
                        VStack(alignment:.leading,spacing:2){
                            HStack(spacing:4){Text(hub.projectName).font(.system(size:14,weight:.semibold));symbol("chevron.down",9).foregroundStyle(muted)}
                            Text(hub.projectLabel).font(.system(size:11)).foregroundStyle(muted)
                        }.lineLimit(1).truncationMode(.middle)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Projects  ⌘O\n"+(hub.project?.displayName ?? hub.projectName)).contextMenu{
                    Button("Open Folder or Repository…"){hub.showProjects()}
                    Button("Show Worktree in Finder"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:s.dir.path)}
                    Button("New File at Project Root…"){fileActions.create(folder:false,in:"")}
                    Button("New Folder at Project Root…"){fileActions.create(folder:true,in:"")}
                }
                Spacer(minLength:0)
                Tool("doc.badge.plus","New file  ⌘N"){fileActions.create(folder:false,in:s.tree ? fileActions.parent(fileActions.current):"")}
                Tool("folder.badge.plus","New folder  ⇧⌘N"){fileActions.create(folder:true,in:s.tree ? fileActions.parent(fileActions.current):"")}
                if hub.project==nil && !hub.direct{Tool("folder","Show this worktree in Finder"){NSWorkspace.shared.selectFile(nil,inFileViewerRootedAtPath:s.dir.path)}}
            }.padding(.horizontal,12).padding(.vertical,14)
            HStack(spacing:6){
                Switcher(labels:["Files","Changes  \(s.visible.count)"],index:s.tree ? 0:1){i in s.tree=i==0;if s.tree{s.reveal(s.file)};query=""}
            }.padding(.horizontal,12)
            HStack{symbol("magnifyingglass",12);TextField("Find a file",text:$query).textFieldStyle(.plain).focused($searching).onExitCommand{query="";searching=false};if !query.isEmpty{Button{query=""}label:{symbol("xmark.circle.fill",11)}.buttonStyle(.plain)}}.foregroundStyle(muted).padding(.horizontal,9).frame(height:28).background(subtle.opacity(0.78),in:RoundedRectangle(cornerRadius:7)).padding(.horizontal,12).padding(.vertical,9)
            if s.tree{
                NativeProjectTree(session:s,actions:fileActions,query:query,shared:Set((hub.scores[s.id] ?? []).map{$0.path}),reviewed:[])
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                    .overlay{if !query.isEmpty && !s.inventory.entries.keys.contains(where:{$0.localizedCaseInsensitiveContains(query)}){Text("No matching files").foregroundStyle(muted).allowsHitTesting(false)}}
                if let trash=s.trashReceipt{
                    HStack(spacing:6){symbol("trash",11);Text(trash.original.leaf).lineLimit(1).truncationMode(.middle);Spacer()
                        Tool("arrow.uturn.backward","Put Back"){fileActions.restore()}.buttonStyle(.borderless)
                        Button{s.trashReceipt=nil}label:{symbol("xmark",10)}.buttonStyle(.plain).help("Dismiss")
                    }.padding(9).background(subtle,in:RoundedRectangle(cornerRadius:8)).padding(.horizontal,10)
                }
                HStack(spacing:6){
                    if s.inventory.truncated{symbol("exclamationmark.circle",11)}
                    else if s.inventory.gitAvailable{
                        symbol(s.inventory.status.isEmpty ? "checkmark.circle":"doc.text",11)
                    }
                    Text(s.inventory.truncated ? "File list limited":s.inventory.gitAvailable ? (s.inventory.status.isEmpty ? "Working tree clean":s.inventory.status.count==1 ? "1 Git change":"\(s.inventory.status.count) Git changes"):hub.direct ? "Local folder":"Git unavailable")
                    Spacer()
                    if s.inventory.status.values.contains("??"){Text("U  Untracked").foregroundStyle(teal)}
                }.font(.system(size:11)).foregroundStyle(muted).padding(.horizontal,16).padding(.vertical,7)
            }else{
            ScrollView{
                LazyVStack(alignment:.leading,spacing:1){
                    let groups=Dictionary(grouping:paths,by:{($0 as NSString).deletingLastPathComponent})
                    ForEach(groups.keys.sorted{$0.isEmpty ? false:$1.isEmpty || $0<$1},id:\.self){k in
                        if !k.isEmpty {
                            Button{if !folded.insert(k).inserted{folded.remove(k)}}label:{
                                HStack(spacing:6){symbol(folded.contains(k) ? "chevron.right":"chevron.down",9).frame(width:10)
                                    SourceMark(path:k,folder:true,expanded:!folded.contains(k) || !query.isEmpty)
                                    Text(k).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                    Spacer();Text(String(groups[k]?.count ?? 0)).font(mono(10)).foregroundStyle(muted)
                                }.padding(.horizontal,7).frame(height:29).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if !folded.contains(k) || !query.isEmpty {ForEach(groups[k]!,id:\.self){name in row(name)}}
                    }
                    if paths.isEmpty {Text(!query.isEmpty ? "No matching files":"No edits in this task").foregroundStyle(muted).padding(12)}
                }.padding(.horizontal,9).frame(maxWidth:.infinity,alignment:.leading)
            }
            }
            if !hub.direct || s.inventory.gitAvailable{
                rule()
                HStack(spacing:5){
                    Button{hub.gitOpen=true}label:{
                        HStack(spacing:7){
                            symbol("arrow.triangle.branch",13)
                            Text(s.currentBranch).font(mono(12)).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength:0)
                        }.frame(height:30).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open Git workspace  ⇧⌘G")
                        .accessibilityLabel("Git workspace, branch "+s.currentBranch)
                    if !hub.direct{Tool("clock.arrow.circlepath","Timeline and checkpoints"){hub.reviewPage=1;hub.reviewing=true}}
                    Tool(historyOpen ? "chevron.down":"chevron.right",historyOpen ? "Hide commit history":"Show recent commits"){
                        if !historyOpen{s.log=history(s.dir)}
                        historyOpen.toggle()
                    }
                }.padding(.horizontal,14).frame(height:37).foregroundStyle(muted)
            if historyOpen{
            VStack(alignment:.leading,spacing:0){
                ForEach(Array(s.log.prefix(4)),id:\.self){subject in
                    HStack(spacing:11){ZStack{Rectangle().fill(edge).frame(width:1);Circle().fill(side).frame(width:7,height:7).overlay(Circle().stroke(muted,lineWidth:1.3))}
                        Text(String(subject.split(separator:" ",maxSplits:1).last ?? "")).font(.system(size:12)).lineLimit(1).foregroundStyle(muted)
                    }.frame(height:29).help(subject)
                }
            }.padding(.horizontal,19).padding(.bottom,16)
            }
            }
        }.frame(minWidth:185,idealWidth:224,maxWidth:246).background(side)
        .onAppear{if s.cursor.isEmpty{s.cursor=s.file};s.refreshFiles()}
        .onChange(of:s.revealID){_,_ in query=""}
    }
}
