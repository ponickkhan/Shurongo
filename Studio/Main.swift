import SwiftUI
import AppKit
@MainActor final class Lifecycle:NSObject, NSApplicationDelegate,NSWindowDelegate,ObservableObject{
    @Published var hub=Hub()
    private var openProjects=[String:Hub]()
    func applicationDidFinishLaunching(_ notification: Notification) {
        DispatchQueue.main.async {self.begin()}
    }
    func begin(){
        guard openProjects.isEmpty else{return}
        NSApp.activate(ignoringOtherApps:true)
        if testing{
            print("Launching Studio verification");fflush(stdout)
            NSApp.windows.first(where:{$0.canBecomeMain})?.makeKeyAndOrderFront(nil)
        }
        if !testing,let id=ProcessInfo.processInfo.environment["STUDIO_OPEN_PROJECT"] ?? UserDefaults.standard.string(forKey:"activeRepository"),
           let item=StudioProject.recent.first(where:{$0.id==id}){hub=Hub(item)}
        register(hub)
        if !testing,let id=hub.project?.id{UserDefaults.standard.set(id,forKey:"activeRepository")}
        hub.bootstrap()
        #if STUDIO_PREVIEW
        if testing{Task{@MainActor in await exercise(hub,self)}}
        else if let folder=ProcessInfo.processInfo.environment["STUDIO_CAPTURE"]{
            Task{@MainActor in await captureWorkspace(hub,folder)}
        }
        #endif
    }
    func register(_ item:Hub){
        item.chooseProject={ [weak self] id in self?.select(id) }
        item.openFolders={ [weak self] in
            guard let self else{return []}
            return self.openProjects.values.compactMap(\.local).sorted{
                $0.path.localizedStandardCompare($1.path) == .orderedAscending
            }
        }
        openProjects[item.workspaceID]=item
    }
    func select(_ id:String){
        guard hub.switchingAllowed else{hub.error="Finish the running operation before switching.";return}
        let next:Hub
        if let item=openProjects[id]{next=item}
        else if id.hasPrefix("folder:/"){
            next=Hub(local:URL(fileURLWithPath:String(id.dropFirst(7)),isDirectory:true))
            next.start()
            guard next.active != nil else{hub.error=next.error;return}
            register(next)
        }else{
            let project=StudioProject.recent.first{$0.id==id}
            guard project != nil || id=="sample" else{hub.error="Could not reopen this project.";return}
            next=Hub(project);next.start()
            guard next.active != nil else{hub.error=next.error;return}
            register(next)
        }
        if !hub.tabs.isEmpty{hub.sync()}
        hub=next
        if !testing && !next.direct{UserDefaults.standard.set(id,forKey:"activeRepository")}
        hub.poll()
    }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply{
        if testing{return .terminateNow}
        for item in openProjects.values {
            if item.checking || item.chatting || item.inBatch || item.rehearsing || item.gitOpen || item.projectsOpen || item.tabs.contains(where:{$0.dirty}){
                let alert=NSAlert();alert.messageText="Finish work in "+item.projectName
                alert.informativeText="Save drafts, finish active operations and close project or Git panels before quitting."
                alert.runModal();return .terminateCancel
            }
        }
        let live=openProjects.values.flatMap{$0.tabs}.flatMap{$0.shells}.filter{$0.running}
        if !live.isEmpty{
            let alert=NSAlert();alert.messageText="End \(live.count) live session(s)?"
            alert.informativeText="Terminals across all open projects will stop. Task files and history stay on this Mac."
            alert.addButton(withTitle:"Keep working");alert.addButton(withTitle:"Quit")
            guard alert.runModal() == .alertSecondButtonReturn else{return .terminateCancel}
        }
        return .terminateNow
    }
    func stop(){
        let sessions=openProjects.values.flatMap{$0.tabs}
        sessions.flatMap{$0.links}.forEach{$0.stop()}
        sessions.flatMap{$0.shells}.filter{$0.running}.forEach{$0.view.endSession()}
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool{true}
}
struct EditorStack:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let railWidth:CGFloat
    @AppStorage("studio.shellHeight") private var height=212.0
    @GestureState private var delta:CGFloat=0
    var body:some View{
        GeometryReader{size in
            let limit=max(140,size.size.height-200)
            let expanded=hub.visibleTerminal && !s.layout.focusMode && hub.expandedTerminal
            let h=expanded ? size.size.height-1 : min(limit,max(140,height-delta))
            VStack(spacing:0){
                // Keep the shell wide enough for a path and a Git segment without
                // shrinking the user's terminal font or covering the chat.
                HStack(spacing:0) {
                    if hub.showRail && !s.layout.focusMode {
                        Explorer(s:s).id(s.id).frame(width:railWidth).clipped()
                        rule(true)
                    }
                    Group{
                        if !s.proposals.isEmpty && s.showProposal{ProposedChanges(s:s)}
                        else{DocumentPane(s:s)}
                    }.id(s.id).frame(maxWidth:.infinity,maxHeight:.infinity).clipped()
                }
                    .frame(height:expanded ? 0:nil).clipped().accessibilityHidden(expanded).allowsHitTesting(!expanded)
                if hub.visibleTerminal && !s.layout.focusMode{
                    rule().frame(height:1)
                    Console(s:s).id(s.id).frame(height:h)
                        .overlay(alignment:.top){
                            if !expanded { Color.clear.frame(height:7).offset(y:-3).contentShape(Rectangle())
                                .onHover{on in if on{NSCursor.resizeUpDown.push()}else{NSCursor.pop()}}
                                .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global)
                                    .updating($delta){v,d,_ in d=v.translation.height}
                                    .onEnded{v in height=min(limit,max(140,height-v.translation.height))}) }
                        }
                }
            }.frame(width:size.size.width,height:size.size.height)
        }
    }
}
struct WorkspaceView:View {
    @EnvironmentObject var hub:Hub
    var body:some View{
        VStack(spacing:0){
            if hub.direct,let s=hub.active{FolderBar(s:s)}else if !hub.missingTools{Top()}
            rule()
            if let s=hub.active{
                GeometryReader{area in
                    let width=area.size.width
                    let showingChat = !hub.direct && hub.chatVisible && !s.layout.focusMode
                    let chat=showingChat ? min(402,max(302,(width*0.29).rounded())):0
                    let files=hub.showRail ? min(246,max(192,(width*0.19).rounded())):0
                    let middle=max(0,width-chat-(showingChat ? 1:0))
                    HStack(spacing:0){
                        EditorStack(s:s,railWidth:files).frame(width:middle).clipped()
                        if showingChat{
                            rule(true)
                            ChatPanel(s:s).id(s.id).frame(width:chat).clipped()
                        }
                    }.frame(width:width,height:area.size.height)
                }
                rule()
                HStack(spacing:9){
                    if !hub.showRail{symbol("arrow.triangle.branch",12);Text(s.currentBranch).font(mono(11))}
                    TerminalToggle()
                    Text("\(hub.tabs.flatMap{$0.shells}.filter{$0.running}.count) live").font(.caption)
                    Spacer()
                    if hub.direct{
                        Text(s.dirty ? "Unsaved edits":"Editing in place").foregroundStyle(muted)
                    }else{Button{hub.reviewPage=2;hub.reviewing=true}label:{
                        HStack(spacing:6){
                            let draft=hub.batch.contains{$0.dirty}
                            Circle().fill(draft ? gold:hub.outcome.map{$0.limited ? gold:($0.ok ? teal:coral)} ?? muted).frame(width:6,height:6)
                            Text(!hub.phase.isEmpty ? hub.phase : hub.checking ? "Running checks…":draft ? "Unsaved edits":hub.outcome?.statusText ?? "Checks").lineLimit(1)
                        }
                    }.buttonStyle(.plain)}
                }.font(.system(size:12)).foregroundStyle(muted).padding(.horizontal,17).frame(height:29).background(side)
            }else if hub.missingTools{NeedsTools()}else if !hub.error.isEmpty || hub.project != nil{Button("Open Projects…"){hub.showProjects()}.frame(maxWidth:.infinity,maxHeight:.infinity)}else{ProgressView().frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.frame(minWidth:778,minHeight:480).background(paper).foregroundStyle(ink)
        .ignoresSafeArea(.container,edges:.top)
        .sheet(isPresented:$hub.projectsOpen,onDismiss:{
            if let id=hub.pendingSelection{hub.pendingSelection=nil;hub.chooseProject?(id)}
        }){ProjectPicker().environmentObject(hub)}
        .sheet(item:$hub.organizing){s in OrganizeSession(s:s).environmentObject(hub)}
        .sheet(isPresented:$hub.permissionsOpen){PermissionsPanel().environmentObject(hub)}
        .sheet(isPresented:$hub.gitOpen){if let s=hub.active{GitWorkspace(s:s).environmentObject(hub)}}
        .sheet(isPresented:$hub.reviewing){ReviewPanel().environmentObject(hub).errors(hub)}
        .sheet(isPresented:$hub.inspecting){Tasks().environmentObject(hub).errors(hub)}
        .sheet(isPresented:$hub.planOpen){hub.planner}
        .sheet(isPresented:$hub.creating){Batch(mode:hub.setupFlow).environmentObject(hub).errors(hub)}
        .errors(hub,root:true)
    }
}
extension View{
    func errors(_ hub:Hub,root:Bool=false)->some View{
        alert("Studio",isPresented:Binding(get:{!hub.error.isEmpty && (!root || (!hub.inspecting && !hub.creating && !hub.reviewing))},set:{if !$0{hub.error=""}})){Button("OK"){hub.error=""}}message:{Text(hub.error)}
    }
}
struct StudioRoot:View{
    @ObservedObject var life:Lifecycle
    var body:some View{
        ZStack{
            WorkspaceView().environmentObject(life.hub).id(ObjectIdentifier(life.hub))
        }.onAppear{DispatchQueue.main.async{life.begin()}}
    }
}
private struct StudioFocus:FocusedValueKey { typealias Value=Lifecycle }
extension FocusedValues{
    var studioLife:Lifecycle? {
        get{self[StudioFocus.self]}
        set{self[StudioFocus.self]=newValue}
    }
}

// One SwiftTerm surface can belong to only one NSWindow at a time.
@MainActor private final class StudioHost:ObservableObject{
    static let shared=StudioHost()
    @Published var owner:UUID?
    weak var window:NSWindow?
}
@MainActor public struct StudioWorkspace:View{
    private static let life=Lifecycle()
    @State private var entry=UUID()
    @ObservedObject private var host=StudioHost.shared
    private let appearance:Binding<String>
    public init(appearance:Binding<String> = .constant("")){self.appearance=appearance}
    public var body:some View{
        ZStack{
            paper
            if host.owner==entry{
                StudioRoot(life:Self.life).focusedSceneValue(\.studioLife,Self.life)
            }else if host.owner != nil{
                ContentUnavailableView{
                    Label("Studio is open in another window",systemImage:"macwindow.on.rectangle")
                }actions:{Button("Show Studio"){host.window?.makeKeyAndOrderFront(nil)}}
            }
        }.environment(\.studioAppearance,appearance).onAppear{claim()}
         .onChange(of:host.owner){_,value in if value==nil{claim()}}
         .onDisappear{if host.owner==entry{host.owner=nil;host.window=nil}}
    }
    private func claim(){
        guard host.owner==nil else{return}
        host.owner=entry
        host.window=NSApp.keyWindow ?? NSApp.mainWindow
    }
    public static func allowQuit()->Bool{life.applicationShouldTerminate(NSApp) == .terminateNow}
    public static func stop(){life.stop()}
}
@MainActor public struct StudioShortcuts:Commands{
    @FocusedValue(\.studioLife) private var current
    public init(){}
    public var body:some Commands{
        CommandMenu("Studio"){
            if let life=current{
                Button("Plan a Feature…"){life.hub.beginPlan()}.keyboardShortcut("p",modifiers:[.command,.shift]).disabled(life.hub.active==nil || life.hub.blocked || !life.hub.switchingAllowed).disabled(life.hub.direct)
                Button("Open Folder or Repository…"){life.hub.showProjects()}.keyboardShortcut("o").disabled(life.hub.missingTools)
                Button("New File…"){life.hub.newItem(folder:false)}.keyboardShortcut("n",modifiers:.command).disabled(life.hub.active==nil)
                Button("New Folder…"){life.hub.newItem(folder:true)}.keyboardShortcut("n",modifiers:[.command,.shift]).disabled(life.hub.active==nil)
                Divider()
                if let s=life.hub.active {
                    Button("Save File"){life.hub.saveFiles(s)}.keyboardShortcut("s")
                    Button("Save All Files"){life.hub.saveFiles(s,all:true)}.keyboardShortcut("s",modifiers:[.command,.option])
                    Button("Close File"){life.hub.requestClose(s,s.file,in:s.layout.active)}.keyboardShortcut("w",modifiers:[.command,.option])
                    Button("Reopen Closed File"){s.editLayout{$0.reopen()}}.keyboardShortcut("t",modifiers:[.command,.option,.shift])
                    Button("Previous File"){s.cycleFile(-1)}.keyboardShortcut("[",modifiers:[.command,.option])
                    Button("Next File"){s.cycleFile(1)}.keyboardShortcut("]",modifiers:[.command,.option])
                    Button("Split Editor Right"){s.splitEditor(.right)}.keyboardShortcut("\\",modifiers:.command)
                    Button("Split Editor Below"){s.splitEditor(.below)}.keyboardShortcut("\\",modifiers:[.command,.option])
                    Button("Join Editor Groups"){s.editLayout{$0.join()}}
                    Button("Toggle Editor Focus"){s.toggleEditorFocus()}.keyboardShortcut("f",modifiers:[.command,.option,.shift])
                    Divider()
                }
                Button("New session"){life.hub.setupFlow = .chat;life.hub.creating=true}.keyboardShortcut("t").disabled(life.hub.active==nil).disabled(life.hub.direct)
                Button("Show sessions"){life.hub.sessionList.toggle()}.keyboardShortcut("s",modifiers:[.command,.shift]).disabled(life.hub.direct)
                Button("New Terminal in Current Session"){life.hub.newShell()}.keyboardShortcut("`",modifiers:[.control,.shift])
                Button("Toggle Terminal"){life.hub.toggleConsole()}.keyboardShortcut("`",modifiers:.control)
                Button("Toggle chat"){life.hub.chatVisible.toggle()}.keyboardShortcut("j",modifiers:[.command,.shift]).disabled(life.hub.direct)
                Button("Git workspace"){life.hub.gitOpen=true}.disabled(life.hub.direct && life.hub.active?.inventory.gitAvailable != true).keyboardShortcut("g",modifiers:[.shift,.command]).disabled(life.hub.active==nil)
                Button("Review changes"){life.hub.reviewPage=0;life.hub.reviewing=true}.keyboardShortcut("r",modifiers:[.shift,.command]).disabled(life.hub.active==nil).disabled(life.hub.direct)
                Button("Tasks"){life.hub.inspecting=true}.keyboardShortcut("k",modifiers:[.shift,.command]).disabled(life.hub.active==nil).disabled(life.hub.direct)
                Divider()
                ForEach(1...5,id:\.self){n in
                    Button("Switch to task \(n)"){if life.hub.shown.count>=n{life.hub.open(life.hub.shown[n-1])}}.keyboardShortcut(KeyEquivalent(Character(String(n))))
                }
            }
        }
    }
}
