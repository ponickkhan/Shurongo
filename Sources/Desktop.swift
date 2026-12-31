#if SHURONGO_STUDIO
import ShurongoStudio

extension WorkspaceTheme {
    var studioPalette: StudioPalette {
        let p = palette
        return StudioPalette(light:isLight, carbon:self == .carbon, canvas:p.canvas, bar:p.bar, rail:p.rail, panel:p.panel,
                             subtle:p.subtle, highlight:p.highlight, text:p.text, quiet:p.quiet, link:p.link)
    }
}
#endif
import SwiftUI

struct Desktop: View {
    var openProject:UUID? = nil
    var incomingTab:UUID? = nil
    @Environment(\.openWindow) private var openWindow
    @StateObject private var projects = ProjectSwitcher()

    var body:some View {
        ZStack {
            WorkspaceContent(tabs:projects.active)
                .id(projects.active.workspaceID)
                .environmentObject(projects.active)
                .environmentObject(projects.active.transfers)
        }
            .focusedSceneValue(\.shurongoWorkspace,projects.active)
            .modifier(AutomaticUpdates())
            .background(WorkspaceWindow(tabs:projects.active))
            .onAppear {
                #if STUDIO_PREVIEW
                let demo=UUID(uuidString:"A61118CD-A5A3-44A7-B7A6-C2A9487F4793")!
                if ProjectStore.shared.find(demo)==nil{
                    try? ProjectStore.shared.save(Project(id:demo,name:"Storefront",terminals:[.local(path:"/tmp",studio:false)]))
                }
                projects.mount(initial:openProject ?? demo)
                if let incomingTab{TerminalWindow.receive(incomingTab,in:projects.active)}
                else if CommandLine.arguments.contains("--studio-verify") {
                    // Let SwiftUI finish replacing the initial workspace before mounting Studio.
                    Task { @MainActor in
                        try? await Task.sleep(for:.milliseconds(500))
                        if CommandLine.arguments.contains("--studio-film"){
                            Appearance.shared.select(CommandLine.arguments.contains("--film-light") ? .porcelain:.carbon)
                        }
                        projects.active.selected="Studio"
                        print("Studio verification workspace mounted");fflush(stdout)
                    }
                }
                else if let folder=ProcessInfo.processInfo.environment["STUDIO_CAPTURE"]{
                    if CommandLine.arguments.contains("--verify-studio-themes") {
                        StudioWorkspace.themeCheck = WorkspaceTheme.allCases.map { theme in
                            (theme.rawValue, { Appearance.shared.select(theme); return theme.studioPalette })
                        }
                        if CommandLine.arguments.contains("--verify-studio-syntax") {
                            for dark in [true,false] {
                                StudioWorkspace.themeCheck.append((dark ? "AutoDark":"AutoLight", {
                                    let appearance=Appearance.shared
                                    appearance.setMode(.automatic)
                                    appearance.systemChanged(dark:dark)
                                    return (dark ? appearance.darkTheme : appearance.lightTheme).studioPalette
                                }))
                            }
                        }
                    }
                    Task{@MainActor in
                        try? await Task.sleep(for:.seconds(1))
                        if let window=NSApp.mainWindow{await StudioWorkspace.capture(window,folder:folder,name:"Workspace")}
                        projects.active.selected="Studio"
                        try? await Task.sleep(for:.seconds(1))
                        if let window=NSApp.mainWindow{await StudioWorkspace.capture(window,folder:folder,name:"Page")}
                    }
                }
                #else
                TransferBoard.shared.load()
                #if OLONGHON_PREVIEW
                projects.mount(initial:openProject ?? WorkspaceInvestigation.sample())
                #if OLONGHON_DIALOG_TEST
                WorkspaceTest.begin(projects)
                #endif
                #else
                projects.mount(initial:openProject)
                if let incomingTab { TerminalWindow.receive(incomingTab,in:projects.active) }
                else if openProject == nil { projects.active.restoreShells() }
                if incomingTab == nil, openProject == nil, projects.active.selected == "Connections",
                   StarterGuide.claimFirstVisit(defaults:.standard, hasProjects:!projects.active.projectStore.projects.isEmpty) {
                    projects.active.selected = "Get started"
                }
                if NSApp.isActive { Usage.shared.observe(.foreground) }
                #endif
                TunnelMenu.shared.register(projects.active,openWindow)
                #if OLONGHON_WORKSPACE
                SecurityBackground.shared.register(projects.active,openWindow)
                #endif
                #endif
            }
            #if SHURONGO_STUDIO
            .onChange(of:Appearance.shared.theme,initial:true) { _,theme in theme.studioPalette.apply() }
            #endif
            .onChange(of:Appearance.shared.theme) { _,_ in
                for tabs in projects.work { tabs.sessions.forEach { $0.applyAppearance() } }
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.willTerminateNotification)) { _ in
                #if !STUDIO_PREVIEW
                TransferBoard.shared.stopRunning()
                ActivityLog.shared.flush()
                #endif
            }
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
                #if !STUDIO_PREVIEW
                Usage.shared.observe(.foreground)
                #endif
            }
            .onDisappear { projects.shutdown() }
            .alert("Close \(projects.closing?.workspaceTitle ?? "project")?",
                   isPresented:Binding(get:{ projects.closing != nil },set:{ if !$0 { projects.closing = nil } }),
                   presenting:projects.closing) { tabs in
                Button("Keep open",role:.cancel) {}
                Button("Close project",role:.destructive) { projects.close(tabs) }
            } message: { tabs in
                Text((tabs.closeWarnings + ["The saved project stays in your library."]).joined(separator:"\n\n"))
            }
    }
}

private struct WorkspaceContent:View {
    @ObservedObject var tabs:Tabs
    private var closing: Session? { tabs.closingTerminal }
    @State private var filesVisited = false
    var body: some View {
        HStack(spacing:0) {
            if tabs.railVisible { SiteRail(); Divider() }
            VStack(spacing:0) {
            if UUID(uuidString:tabs.selected) != nil || !tabs.railVisible {
            TerminalStrip(closing:$tabs.closingTerminal)
            Divider()
            }
            #if OLONGHON_WORKSPACE
            AccessStrip(tabs:tabs)
            #endif
            ZStack {
                #if OLONGHON_WORKSPACE
                if tabs.selected == "Security", let project=tabs.projectStore.find(tabs.projectID) {
                    SecurityPage(project:project,watch:tabs.security).id(project.id)
                }
                if tabs.selected == "Monitor", let project=tabs.projectStore.find(tabs.projectID) {
                    ServerMonitorPage(project:project).id(project.id)
                }
                if tabs.selected == "Agents" {
                    if let item = tabs.projectStore.find(tabs.projectID) {
                        AgentsPage(item:item).id(item.id)
                    } else {
                        ContentUnavailableView("Open a saved project",systemImage:"rectangle.stack")
                    }
                }
                #endif
                #if SHURONGO_STUDIO
                if tabs.selected == "Studio" {
                    StudioWorkspace(appearance:Binding(
                        get:{Appearance.shared.mode.rawValue},
                        set:{if let mode=Appearance.Mode(rawValue:$0){Appearance.shared.setMode(mode)}}
                    ))
                        .tint(Ink.accent)
                }
                #endif
                if tabs.selected == "Get started" { GettingStarted() }
                if tabs.selected == "Connections" || tabs.selected == "Port forwarding" { HostsView().id(tabs.selected) }
                if filesVisited || tabs.selected == "Files" {
                    Workspace(left:tabs.left,right:tabs.right).id(tabs.currentFileTab.id).opacity(tabs.selected == "Files" ? 1 : 0).allowsHitTesting(tabs.selected == "Files").accessibilityHidden(tabs.selected != "Files")
                }
                if tabs.selected == "Share" { ShareView(share:tabs.sharing) }
                if tabs.selected == "Activity log" { ActivityView() }
                if let projects = tabs.switcher,tabs.selected == "Projects" || tabs.selected == "Project details" {
                    ProjectsView(projects:projects)
                }
                if tabs.selected == "Keychain" { KeychainView() }
                if tabs.selected == "Account" { AccountView(store:.shared) }
                if let session = tabs.sessions.first(where: { $0.id.uuidString == tabs.selected }) {
                    SearchWorkspace(primary:session,search:tabs.search)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.ignoresSafeArea(.container,edges:.top).preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark).foregroundStyle(Ink.white).background(Ink.canvas)
        .tint(Ink.accent)
        .overlay(alignment:.topTrailing) {
            if tabs.browsingTerminals { SessionNavigator() }
        }
        .onChange(of:tabs.selected) { _,key in
            if key == "Files" { filesVisited = true }
            if tabs.browsingTerminals { tabs.browsingTerminals = false }
        }
        .onDisappear { tabs.browsingTerminals = false }
        #if OLONGHON_WORKSPACE
        .sheet(isPresented:$tabs.showMCPSettings) {
            if let item = tabs.projectStore.find(tabs.projectID) { MCPSettings(project:item) }
        }
        #endif
        .sheet(item:$tabs.editingProject) { ProjectEditor(tabs:tabs,project:$0) }
        .sheet(isPresented:$tabs.saveProject) { ProjectEditor(tabs:tabs) }
        .sheet(isPresented:$tabs.palette,onDismiss:tabs.finishPalette) { CommandPalette(snippets:tabs.showSnippets).environmentObject(tabs) }
        .alert(closing?.block != nil ? "Leave persistent terminal?" : closing?.projectPane == nil ? "Close terminal?" : "Disconnect terminal?",isPresented:Binding(get:{closing != nil},set:{if !$0 { tabs.closingTerminal = nil }})) {
            Button("Cancel",role:.cancel) {}
            if let closing,closing.block != nil {
                Button("Detach") { tabs.close(closing) }
                Button("End terminal",role:.destructive) { tabs.endShell(closing) }
            } else {
                Button("Disconnect",role:.destructive) { if let closing { tabs.close(closing) } }
            }
        } message: { Text(closing?.block != nil ? "Detach keeps the shell running. End terminal stops its commands for every viewer." : closing?.projectPane == nil ? "This ends the session and can interrupt running commands." : "Running commands may be interrupted. The saved terminal stays in the project for reconnecting.") }
        .sheet(item:$tabs.unlock) { request in
            S3UnlockSheet(request:request).environmentObject(tabs)
        }
        .alert("Cannot connect",isPresented:Binding(get:{tabs.issue != nil},set:{if !$0 { tabs.issue = nil }})) {
            Button("OK") {}
        } message: { Text(tabs.issue ?? "") }
    }
}

struct TerminalStrip:View {
    @AppStorage("terminalTheme") private var theme = "Workspace"
    @EnvironmentObject var tabs:Tabs
    @Binding var closing:Session?
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    var body:some View {
        HStack(spacing:7) {
            if !tabs.railVisible {
                Button { tabs.railVisible = true } label: { Image(systemName:"sidebar.left") }.padding(.leading,80).help("Show sidebar")
            }
            if !tabs.railVisible,let projects = tabs.switcher {
                WorkspacePicker(projects:projects).frame(width:168)
            }
            GeometryReader { area in
                TerminalTabRow(closing:$closing,available:area.size.width)
                    .frame(width:area.size.width,height:area.size.height,alignment:.leading)
            }
            if !tabs.sessions.isEmpty {
                RowAction("Show open terminals","eye",size:29) { tabs.browsingTerminals = true }
                    .foregroundStyle(tabs.browsingTerminals ? Ink.mint : Ink.quiet)
            }
            RowAction("Command palette · ⌘K","command",size:29) { tabs.palette = true }.foregroundStyle(Ink.quiet)
            NewTabButton()
            if !tabs.railVisible,tabs.selected != "Project details",let project = tabs.projectStore.find(tabs.projectID) {
                Button { tabs.selected = "Project details" } label: {
                    Label("Overview",systemImage:"rectangle.grid.2x2").fixedSize()
                }.help("Back to "+project.name).foregroundStyle(Ink.mint)
            }
            if let primary = tabs.sessions.first(where:{ $0.id.uuidString == tabs.selected }) {
                Divider().frame(height:18)
                TerminalActions(primary:primary)
            }
        }.buttonStyle(.plain).padding(.horizontal,14).frame(height:TabHitArea.height)
            .background(theme == "Slate" && !Appearance.shared.theme.isLight ? SlateTerminal.strip : Ink.bar)
    }
}

// Drag state never exports shell text, server names or paths to the pasteboard.
private struct TabMove:Equatable {
    let id:UUID
    let offset:CGFloat
    let steps:Int
    var outside = false
}

// The hidden title bar covers the entire 46pt strip. Keep a single stationary
// AppKit target over occupied slots, independent of the animated tab views.
enum TabHitArea {
    static let height:CGFloat = 46
    static let closeSize:CGFloat = 22
    static let trailing:CGFloat = 7
    static let gap:CGFloat = 2

    static func closeRect(slot:Int,stride:CGFloat) -> CGRect {
        CGRect(x:CGFloat(slot+1)*stride-gap-trailing-closeSize,y:(height-closeSize)/2,
               width:closeSize,height:closeSize)
    }

    static func slot(at point:CGPoint,stride:CGFloat,closable:[Bool]) -> Int? {
        guard stride > 0,point.x >= 0,point.x < CGFloat(closable.count)*stride,
              point.y >= 0,point.y < height else { return nil }
        let i = Int(point.x/stride)
        guard closable.indices.contains(i) else { return nil }
        if closable[i],closeRect(slot:i,stride:stride).contains(point) { return nil }
        return i
    }
}

private struct TabSurface:NSViewRepresentable {
    @Environment(\.openWindow) private var openWindow
    let sessions:[Session]
    let tabs:Tabs
    @Binding var drag:TabMove?
    let stride:CGFloat

    final class Target:NSView {
        weak var tabs:Tabs?
        var openWindow:OpenWindowAction?
        var drag:Binding<TabMove?>?
        var stride:CGFloat = 0
        var ids:[UUID] = []
        var closable:[Bool] = []
        private var press:(slot:Int,point:CGPoint)?
        private var moved = false
        private var cue:TabDropCue?
        private weak var suspendedWindow:NSWindow?
        private var tracking:NSTrackingArea?

        // macOS can start dragging a hidden title bar in the window server,
        // before AppKit dispatches mouseDown. Reserve the occupied strip on
        // entry and keep it reserved until a drag finishes, even outside it.
        private func reserveStrip() {
            guard let window,window.isMovable,!ids.isEmpty else { return }
            suspendedWindow = window
            window.isMovable = false
        }
        private func releaseStrip() {
            suspendedWindow?.isMovable = true
            suspendedWindow = nil
        }
        func syncPointer() {
            guard press == nil else { return }
            guard let window,!isHiddenOrHasHiddenAncestor,!ids.isEmpty,
                  visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream,from:nil))
            else { releaseStrip(); return }
            reserveStrip()
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if tracking == nil {
                let area = NSTrackingArea(rect:.zero,options:[.activeAlways,.mouseEnteredAndExited,
                    .enabledDuringMouseDrag,.inVisibleRect],owner:self)
                tracking = area
                addTrackingArea(area)
            }
            syncPointer()
        }
        override func mouseEntered(with event:NSEvent) { reserveStrip() }
        override func mouseExited(with event:NSEvent) {
            if press == nil { releaseStrip() }
        }

        override var mouseDownCanMoveWindow:Bool { false }
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        private func slot(_ point:CGPoint) -> Int? {
            TabHitArea.slot(at:point,stride:stride,closable:closable)
        }
        override func hitTest(_ point:NSPoint) -> NSView? {
            if let event=NSApp.currentEvent, event.type == .rightMouseDown ||
                (event.type == .leftMouseDown && event.modifierFlags.contains(.control)) { return nil }
            guard slot(convert(point,from:superview)) != nil else { return nil }
            return super.hitTest(point)
        }
        override func resetCursorRects() {
            let region = bounds.intersection(visibleRect)
            guard !region.isNull, !region.isEmpty, !region.isInfinite else { return }
            addCursorRect(region,cursor:moved ? .closedHand : .openHand)
            if !moved {
                for i in closable.indices where closable[i] {
                    let close = region.intersection(TabHitArea.closeRect(slot:i,stride:stride))
                    if !close.isNull && !close.isEmpty { addCursorRect(close,cursor:.arrow) }
                }
            }
        }
        override func mouseDown(with event:NSEvent) {
            clear()
            let point = convert(event.locationInWindow,from:nil)
            guard let window,let i=slot(point),ids.indices.contains(i) else { return }
            press = (i,point)
            reserveStrip()
            NotificationCenter.default.addObserver(self,selector:#selector(interrupted),
                name:NSWindow.didResignKeyNotification,object:window)
        }
        private func position(_ event:NSEvent) -> TabMove? {
            guard let press,ids.indices.contains(press.slot) else { return nil }
            let offset = convert(event.locationInWindow,from:nil).x - press.point.x
            // A detached tab can land on the original title bar inside the
            // usual ten-point overshoot margin. Prefer the explicit return.
            let outside = window.map { win in
                let screen = win.convertPoint(toScreen:event.locationInWindow)
                if !win.frame.contains(screen),let item = tabs?.sessions.first(where:{ $0.id == ids[press.slot] }),
                   TerminalWindow.returnsHome(item,at:screen) { return true }
                return TerminalWindow.outside(screen,frame:win.frame)
            } ?? false
            let grab = press.point.x - CGFloat(press.slot)*stride
            let steps = TabReorder.steps(grab:grab,distance:offset,stride:stride)
            return TabMove(id:ids[press.slot],offset:offset,
                           steps:outside ? 0 : min(ids.count-1-press.slot,max(-press.slot,steps)),outside:outside)
        }
        override func mouseDragged(with event:NSEvent) {
            guard let move=position(event),let press else { return }
            let vertical = convert(event.locationInWindow,from:nil).y - press.point.y
            guard moved || hypot(move.offset,vertical) >= 4 else { return }
            if !moved { moved = true; window?.invalidateCursorRects(for:self) }
            NSCursor.closedHand.set()
            if move.outside,let window,let session=tabs?.sessions.first(where:{ $0.id == move.id }) {
                let point = window.convertPoint(toScreen:event.locationInWindow)
                if cue == nil { cue = TabDropCue() }
                cue?.show(at:point,returning:TerminalWindow.returnsHome(session,at:point))
            } else { cue?.hide() }
            drag?.wrappedValue = move
        }
        override func mouseUp(with event:NSEvent) {
            defer { clear() }
            guard let tabs,let move=position(event),
                  let session=tabs.sessions.first(where:{ $0.id == move.id }) else { return }
            if moved,move.outside,let window,let openWindow {
                let drop = window.convertPoint(toScreen:event.locationInWindow)
                clear()
                TerminalWindow.open(session,from:tabs,at:drop,using:openWindow)
            } else if moved || abs(move.offset) >= 8 {
                tabs.moveTerminal(session,by:move.steps)
            } else if slot(convert(event.locationInWindow,from:nil)) == press?.slot {
                tabs.selectTerminal(session)
            }
        }
        func detach() {
            clear()
            releaseStrip()
            if let tracking { removeTrackingArea(tracking); self.tracking = nil }
        }
        @objc private func interrupted() { clear(); releaseStrip() }
        override func cancelOperation(_ sender:Any?) { clear() }
        override func viewWillMove(toWindow newWindow:NSWindow?) {
            if newWindow !== window { clear(); releaseStrip() }
            super.viewWillMove(toWindow:newWindow)
        }
        func clear() {
            guard press != nil else { return }
            NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:window)
            press = nil
            cue?.hide()
            cue = nil
            syncPointer()
            if moved {
                moved = false
                drag?.wrappedValue = nil
                window?.invalidateCursorRects(for:self)
            }
        }
    }
    func makeNSView(context:Context) -> Target { Target() }
    func updateNSView(_ view:Target,context:Context) {
        let ids = sessions.map(\.id)
        let closable = sessions.map { $0.projectPane == nil || $0.dormant == nil }
        if view.ids != ids || view.stride != stride || view.closable != closable {
            view.clear()
            view.ids = ids
            view.stride = stride
            view.closable = closable
            view.syncPointer()
            view.window?.invalidateCursorRects(for:view)
        }
        view.tabs = tabs
        view.openWindow = openWindow
        view.drag = $drag
    }
    static func dismantleNSView(_ view:Target,coordinator:()) { view.detach() }
}

// Use complete slots between the sidebar and the fixed terminal controls.
struct TabStripMetrics:Equatable {
    let count:Int
    let slots:Int
    let width:CGFloat
    var lastStart:Int { count-slots }
    var overflow:Bool { lastStart > 0 }
    init(count:Int,available:CGFloat) {
        self.count = count
        let arrows:CGFloat = count>1 && CGFloat(count)*146 > available ? 56 : 0
        let space = max(0,available-arrows)
        slots = min(count,max(1,Int(space/146)))
        width = min(243,max(0,floor(space/CGFloat(max(1,slots)))-TabHitArea.gap))
    }
    func start(_ proposed:Int,showing target:Int? = nil) -> Int {
        let base = min(lastStart,max(0,proposed))
        guard let target,(0..<count).contains(target) else { return base }
        return max(target-slots+1,min(target,base))
    }
}

private struct TerminalTabRow:View {
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Binding var closing:Session?
    @Namespace private var highlight
    @State private var drag:TabMove?
    let available:CGFloat
    @State private var first = 0
    private var metrics:TabStripMetrics { TabStripMetrics(count:tabs.sessions.count,available:available) }
    private var width:CGFloat { metrics.width }
    private var start:Int { metrics.start(first) }
    private func revealSelected() {
        let target = tabs.sessions.firstIndex { $0 === tabs.search.selectedPane }
        first = metrics.start(first,showing:target)
    }
    private func arrow(_ direction:Int) -> some View {
        let next = metrics.start(start + direction)
        return RowAction(direction < 0 ? "Previous tabs" : "Next tabs",
                         direction < 0 ? "chevron.left" : "chevron.right",size:28) {
            withAnimation(settle) { first = next }
        }.disabled(next == start || drag != nil).foregroundStyle(Ink.quiet)
    }
    private var stride:CGFloat { width+TabHitArea.gap }
    private var settle:Animation? { reduced ? nil : .easeOut(duration:0.15) }
    private func shift(_ id:UUID) -> CGFloat {
        guard let drag,let start=tabs.sessions.firstIndex(where:{ $0.id == drag.id }),
              let i=tabs.sessions.firstIndex(where:{ $0.id == id }) else { return 0 }
        if i==start {
            if drag.outside { return 0 }
            let lower = CGFloat(self.start-start)*stride, upper = CGFloat(self.start+metrics.slots-start-1)*stride
            return max(lower,min(upper,drag.offset))
        }
        let end = start+drag.steps
        if start<i && i<=end { return -stride }
        if end<=i && i<start { return stride }
        return 0
    }
    var body:some View {
        HStack(spacing:0) {
            if metrics.overflow { arrow(-1) }
            row
            if metrics.overflow { arrow(1) }
        }
        .onAppear { revealSelected() }
        .onChange(of:metrics.slots) { _,_ in revealSelected() }
        .onChange(of:tabs.sessions.map(\.id)) { _,_ in revealSelected() }
        .onChange(of:tabs.search.selectedPane?.id) { _,_ in revealSelected() }
    }
    private var row:some View {
        // One coordinate for the live drag and the committed position avoids
        // animating a stack reflow and an opposing offset on mouse-up.
        ZStack(alignment:.leading) {
            ForEach(Array(tabs.sessions[start..<(start+metrics.slots)].enumerated()),id:\.element.id) { index,session in
                let moving = drag?.id == session.id
                let position = CGFloat(index)*stride + shift(session.id)
                TerminalTab(session:session,closing:$closing,highlight:highlight,
                            moving:moving,detaching:moving && drag?.outside == true,stride:stride)
                    .frame(width:width)
                    .opacity(moving && drag?.outside == true ? 0.55 : 1)
                    .scaleEffect(moving && !reduced ? 1.018 : 1)
                    .animation(settle,value:moving)
                    .offset(x:position)
                    .zIndex(moving ? 2 : 0)
                    .animation(moving ? nil : settle,value:position)
                    .id(session.id.uuidString)
            }
        }
        .frame(width:CGFloat(metrics.slots)*stride,height:TabHitArea.height,alignment:.leading)
        .clipped()
        .background {
            if metrics.slots > 0 {
                TerminalTabTrack()
            }
        }
        .overlay {
            TabSurface(sessions:Array(tabs.sessions[start..<(start+metrics.slots)]),
                       tabs:tabs,drag:$drag,stride:stride)
                .accessibilityHidden(true)
        }
        .onDisappear { drag = nil }
        .animation(reduced || drag != nil ? nil : .smooth(duration:0.22), value:tabs.search.selectedPane?.id)
    }
}

private struct TerminalTab:View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorSchemeContrast) private var contrast
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject var session:Session
    @Binding var closing:Session?
    let highlight:Namespace.ID
    let moving:Bool
    let detaching:Bool
    let stride:CGFloat
    @State private var overHandle = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    private var job:TerminalJob? { session.displayedJob }
    private var fade:Animation? { !reduceMotion ? .easeOut(duration:0.13) : nil }
    private var active:Bool { tabs.search.selectedPane === session }
    private var paired:Bool {
        guard let selected = tabs.search.selectedPane else { return false }
        return tabs.partner(selected) === session
    }
    private var icon:String {
        if session.dormant != nil { return "terminal" }
        if session.phase == .failed { return "exclamationmark.triangle" }
        if let block=session.block { return block.state == "blocked" ? "hand.raised.fill" : "rectangle.stack" }
        if session.host != nil { return "lock" }
        if let job { return job.symbol }
        return session.studio ? "chevron.left.forwardslash.chevron.right" : "terminal"
    }
    private var path:String? { session.displayFolder }
    private var name:String {
        if session.dormant != nil || session.host != nil { return tabs.search.label(session.id) }
        return session.processLabel
    }
    private var title:String { name + (path.map { "  " + $0 } ?? "") }
    private var compactName:String {
        if stride < 184, session.block == nil, session.host == nil, job == nil,let path,path != "~",path != "/" {
            return path.split(separator:"/").last.map(String.init) ?? name
        }
        return name
    }
    private var tabLabel:some View {
        HStack(spacing:5) {
            Text(verbatim:compactName).font(.system(size:13,weight:.medium)).lineLimit(1)
                .truncationMode(.middle).layoutPriority(1)
                .foregroundStyle(active || hovering ? Ink.white : Ink.quiet)
                .contentTransition(.opacity).animation(fade,value:name)
            if let path,stride >= 184 {
                ViewThatFits(in:.horizontal) {
                    Text(verbatim:path).fixedSize()
                    if path.filter({ $0 == "/" }).count > 1 {
                        Text(verbatim:"…/"+path.split(separator:"/").suffix(2).joined(separator:"/")).fixedSize()
                    }
                    if let leaf = path.split(separator:"/").last {
                        Text(verbatim:"…/"+leaf).fixedSize()
                    }
                    Text(verbatim:path).truncationMode(.head)
                }.font(.system(size:13)).foregroundStyle(Ink.quiet).lineLimit(1)
                    .contentTransition(.opacity).animation(fade,value:path)
            }
            if session.layout.environment == .production {
                Image(systemName:"shield.lefthalf.filled").foregroundStyle(Ink.warning).help("Production")
                    .fixedSize().layoutPriority(2)
            }
            SearchBadge(search:tabs.search,id:session.id)
        }.frame(maxWidth:.infinity,alignment:.leading).frame(height:30).contentShape(Rectangle())
    }
    private var selectButton:some View {
        let environment = session.layout.environment?.rawValue ?? (session.host == nil ? "Local" : "SSH")
        return tabLabel
            .accessibilityElement(children:.ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tabs.selectTerminal(session) }
            .accessibilityAddTraits(active ? .isSelected : [])
            .accessibilityLabel(Text("\(title) · \(environment) · \(session.label)"))
    }
    private var closeButton:some View {
        let action = session.projectPane == nil ? "Close \(title)" : "Disconnect \(title) and keep saved terminal"
        let close = {
            if session.closed { tabs.close(session) } else { closing = session }
        }
        return Button(action:close) {
            Image(systemName:"xmark").font(.system(size:10,weight:.semibold))
                .opacity(hovering || contrast == .increased ? 1 : 0)
                .frame(width:TabHitArea.closeSize,height:TabHitArea.closeSize).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).accessibilityLabel(action).help(action)
         .foregroundStyle(Ink.quiet)
         .animation(fade,value:hovering)
    }
    var body:some View {
        let address = session.host?.projectAddress ?? session.layout.title
        let idle = Ink.white.opacity(hovering ? 0.055 : paired ? 0.025 : 0)
        HStack(spacing:3) {
            ZStack {
                if detaching {
                    Image(systemName:"macwindow.badge.plus").foregroundStyle(Ink.mint).font(.system(size:15))
                } else if session.phase == .connecting && !overHandle && !moving {
                    ProgressView().controlSize(.mini)
                } else {
                    TerminalBadge(symbol:icon,active:active,grip:overHandle || moving,dragging:moving)
                }
            }.frame(width:35,height:30).contentShape(Rectangle())
                .onHover { overHandle = $0 }
                .help("Drag to reorder or drop outside to open a new window")
                .accessibilityHidden(true)
            selectButton
            if session.projectPane == nil || session.dormant == nil { closeButton }
        }.padding(.leading,7).padding(.trailing,TabHitArea.trailing)
            .background {
                ZStack {
                    Capsule().fill(active ? .clear : idle).animation(fade,value:hovering)
                    if active || moving {
                        let material = WorkspaceSelection(lifted:moving)
                        if active && !reduceMotion {
                            material.matchedGeometryEffect(id:"selected-tab",in:highlight)
                        } else { material }
                    }
                }.padding(.leading,TabHitArea.gap)
            }
            .modifier(PaneDrop(session:session,tab:true))
            .task(id:session.phase) { await session.followShell() }
            .onHover { hovering = $0 }
            .contextMenu {
                if session.lostConnection {
                    Button("Reconnect to "+session.title) { tabs.restart(session,focus:true) }
                    if let path = session.lastLoginFolder {
                        Button("Reconnect in "+path.safeDisplay) { tabs.restart(session,focus:true,reuseFolder:true) }
                    }
                    Divider()
                }
                Button("Move Tab to New Window") { TerminalWindow.open(session,from:tabs,at:nil,using:openWindow) }
                    .disabled(tabs.draftTarget != nil || session.phase == .disconnecting)
                if session.returnTab?.source?.switcher != nil {
                    Button("Return Tab to Original Window") { TerminalWindow.returnToSource(session) }
                }
                Divider()
                Button("Move tab left") { tabs.moveTerminal(session,by:-1) }
                    .disabled(tabs.sessions.first === session)
                Button("Move tab right") { tabs.moveTerminal(session,by:1) }
                    .disabled(tabs.sessions.last === session)
                if let folder = session.shellFolder, session.host == nil, session.phase == .connected {
                    Divider()
                    Button("New tab in this folder") { tabs.open(path:folder,studio:session.studio) }
                    Button("Copy folder path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(folder,forType:.string)
                    }
                }
            }
            .help(Text("\(title) · \(address) · \(session.label)"))
    }
}

struct HostsView: View {
    @EnvironmentObject var tabs: Tabs
    @AppStorage("savedHosts.v1") var stored = Data()
    @State private var draft: Host?
    private var forwarding:Bool { tabs.selected == "Port forwarding" }
    private var query:String { forwarding ? "" : tabs.hostSearch }
    @State private var quick = ""
    @State private var findingConnections = false
    @FocusState private var filterFocused:Bool
    private var showingFilter:Bool { !fresh && (findingConnections || !query.isEmpty) }
    private func closeFilter() {
        filterFocused = false
        findingConnections = false
        tabs.hostSearch = ""
    }
    private var group:String? { get { tabs.hostGroup } nonmutating set { tabs.hostGroup = newValue } }
    private var favorites:Bool { get { tabs.favoritesOnly } nonmutating set { tabs.favoritesOnly = newValue } }
    @State private var removing: Host?
    var hosts: [Host] {
        get { (try? JSONDecoder().decode([Host].self,from:stored)) ?? [] }
        nonmutating set { if let data = try? JSONEncoder().encode(newValue) { stored = data } }
    }
    private var visible:[Host] {
        hosts.filter { $0.forwarding != nil }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    @AppStorage("vault.connections.v1") private var connectionsData = Data()
    @State private var editing:SavedConnection?
    @State private var deleting:SavedConnection?
    @State private var failure = ""
    private var kind:String { get { tabs.hostService } nonmutating set { tabs.hostService = newValue } }
    private var saved:[SavedConnection] {
        get { (try? JSONDecoder().decode([SavedConnection].self,from:connectionsData)) ?? [] }
        nonmutating set { if let encoded = try? JSONEncoder().encode(newValue) { connectionsData = encoded } }
    }
    @AppStorage(ConnectionArrangement.orderKey) private var order = ConnectionOrder.manual
    @AppStorage(ConnectionArrangement.storage) private var arrangementData = Data()
    @AppStorage("tunnels.cards") private var tunnelCards = false
    @AppStorage("tunnels.order.v1") private var tunnelOrder = ConnectionOrder.manual
    @AppStorage(ConnectionArrangement.tunnelStorage) private var tunnelArrangement = Data()
    private var arrangement: ConnectionArrangement { .decode(arrangementData) }
    @discardableResult private func move(_ id:UUID, to target:UUID) -> Bool {
        var value = arrangement
        // Start from the displayed sort, including any hidden slots. Otherwise
        // dragging in Recently used could jump back to an old manual order.
        let all = HostDirectory(hosts:hosts,files:saved,query:"",service:"All",group:nil,favorites:false,
                                order:order,arrangement:value)
        guard value.move(id,to:target,visible:directory.results.map(\.id),all:all.results.map(\.id)) else { return false }
        arrangementData = (try? JSONEncoder().encode(value)) ?? arrangementData
        order = .manual
        return true
    }
    @ViewBuilder private func arrangeMenu(_ item:DirectoryItem) -> some View {
        if !forwarding {
            let ids = directory.results.map(\.id)
            if let i = ids.firstIndex(of:item.id), ids.count > 1 {
                Menu("Manual order") {
                    Button("Move to Top") { move(item.id,to:ids[0]) }.disabled(i == 0)
                    Button("Move Up") { move(item.id,to:ids[max(0,i-1)]) }.disabled(i == 0)
                    Button("Move Down") { move(item.id,to:ids[min(ids.count-1,i+1)]) }.disabled(i+1 == ids.count)
                    Button("Move to Bottom") { move(item.id,to:ids[ids.count-1]) }.disabled(i+1 == ids.count)
                }
            }
        }
    }
    private var directory:HostDirectory {
        HostDirectory(hosts:hosts,files:saved,query:query,service:kind,group:group,favorites:favorites,order:order,arrangement:arrangement)
    }
    private var filtered:Bool { group != nil || favorites || kind != "All" }
    private var fresh:Bool { !forwarding && hosts.isEmpty && saved.isEmpty && query.isEmpty }
    @AppStorage(Tunnel.storage) private var tunnelData = Data()
    @State private var editingTunnel:Tunnel?
    @State private var removingTunnel:Tunnel?
    private var tunnels:[Tunnel] { Tunnel.decode(tunnelData) }
    @State private var copyInfo:(id:UUID,profile:Bool,template:Bool)?
    private var copies:ConnectionCopies { ConnectionCopies(hosts:hosts,files:saved,tunnels:tunnels) }

    @AppStorage(ConnectionTemplate.storage) private var templateData = Data()
    @State private var savingTemplate:DirectoryItem?
    @State private var templateName = ""
    @State private var library = false
    @State private var removingTemplate:ConnectionTemplate?
    @State private var selecting = false
    @State private var selection = Set<UUID>()
    @State private var reviewCopies = false

    private var templates:[ConnectionTemplate] {
        get { (try? JSONDecoder().decode([ConnectionTemplate].self,from:templateData)) ?? [] }
        nonmutating set { if let data = try? JSONEncoder().encode(newValue) { templateData = data } }
    }
    private func saveTemplate(_ item:DirectoryItem) {
        templateName = item.title
        savingTemplate = item
    }
    private func templateEditor(_ item:DirectoryItem) -> some View {
        let name = templateName.trimmingCharacters(in:.whitespacesAndNewlines)
        let exists = templates.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        return VStack(alignment:.leading,spacing:16) {
            Text("Save as template").font(.title2.bold())
            TextField("Template name",text:$templateName)
            Text(exists ? "Choose a different template name." :
                "Reuse these settings on this Mac from New connection. Passwords and S3 access keys stay with the original.")
                .foregroundStyle(exists ? Ink.warning : Ink.quiet).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("Cancel") { savingTemplate = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save template") {
                    templates = templates + [ConnectionTemplate(name:name,item:item)]
                    savingTemplate = nil
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).disabled(exists || name.isEmpty)
            }
        }.padding(24).frame(width:430).formSurface()
    }
    private var templateLibrary:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Connection templates").font(.title2.bold())
            Text("Choose a starting point. You can change every field before saving.").foregroundStyle(Ink.quiet)
            ScrollView {
                VStack(spacing:6) {
                    ForEach(templates) { template in
                        HStack {
                            Button {
                                library = false
                                DispatchQueue.main.async { duplicate(template.source,fromTemplate:true) }
                            } label: {
                                HStack {
                                    ConnectionMark(kind:ConnectionSummary(template.source).kind)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(template.name).font(.headline)
                                        Text(template.source.service+" · "+ConnectionSummary(template.source).address)
                                            .foregroundStyle(Ink.quiet)
                                    }.lineLimit(1)
                                    Spacer()
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button { removingTemplate = template } label: { Image(systemName:"trash") }
                                .buttonStyle(.plain).help("Remove template").accessibilityLabel("Remove "+template.name)
                        }.padding(12).surface(10)
                    }
                }
            }.frame(maxHeight:320).scrollBounceBehavior(.basedOnSize)
            HStack { Spacer(); Button("Close") { library = false }.keyboardShortcut(.cancelAction) }
        }.padding(24).frame(width:500).formSurface()
        .alert("Remove this template?",isPresented:Binding(get:{ removingTemplate != nil },set:{ if !$0 { removingTemplate = nil } }),presenting:removingTemplate) { template in
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                templates = templates.filter { $0.id != template.id }
                if templates.isEmpty { library = false }
            }
        } message: { _ in Text("Your connections will stay unchanged.") }
    }
    private func endSelection() {
        selection.removeAll()
        selecting = false
    }
    private var selectedItems:[DirectoryItem] { directory.results.filter { selection.contains($0.id) } }
    private func changeSelection(groupName:String? = nil,favorite:Bool? = nil) {
        let ids = Set(selectedItems.map(\.id))
        let updatedGroup = groupName.map { HostDirectory.groupName($0,among:directory.groups) }
        var servers = hosts, storage = saved
        for i in servers.indices where ids.contains(servers[i].id) {
            if let updatedGroup { servers[i].group = updatedGroup }
            if let favorite { servers[i].favorite = favorite }
        }
        for i in storage.indices where ids.contains(storage[i].id) {
            if let updatedGroup { storage[i].group = updatedGroup }
            if let favorite { storage[i].favorite = favorite }
        }
        hosts = servers
        saved = storage
        if group != nil,let updatedGroup { group = updatedGroup }
        ActivityLog.shared.record(.hosts,"Updated connections",String(ids.count)+" selected",.success)
        endSelection()
    }
    private func saveCopies() {
        let batch = copies.batch(selectedItems)
        var servers = hosts, storage = saved
        for item in batch {
            switch item {
            case .ssh(let host): servers.append(host)
            case .file(let file): storage.append(file)
            }
        }
        hosts = servers
        saved = storage
        ActivityLog.shared.record(.hosts,"Duplicated connections",String(batch.count)+" copies",.success)
        endSelection()
        resetFilters()
    }
    private func selectionView(_ model:HostDirectory) -> some View {
        let ids = Set(model.results.map(\.id))
        let count = selection.intersection(ids).count
        let all = !ids.isEmpty && count == ids.count
        let starred = model.results.filter { selection.contains($0.id) }.allSatisfy(\.favorite)
        return VStack(spacing:12) {
            HStack(spacing:8) {
                RowAction(all ? "Deselect all" : "Select all visible connections",
                          all ? "checkmark.square.fill" : count > 0 ? "minus.square.fill" : "square") {
                    selection = all ? [] : ids
                }.disabled(ids.isEmpty).foregroundStyle(count > 0 ? Ink.mint : Ink.quiet)
                Text("\(count) selected").foregroundStyle(Ink.quiet).monospacedDigit()
                Spacer()
                Group {
                    Menu {
                        Button("Ungrouped") { changeSelection(groupName:"") }
                        ForEach(model.groups,id:\.self) { name in Button(name) { changeSelection(groupName:name) } }
                        Divider()
                        Button("New group…") { groupName = ""; groupTarget = selectedItems.first }
                    } label: {
                        Image(systemName:"folder").frame(width:30,height:30)
                    }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Move to group").accessibilityLabel("Move to group")
                    RowAction(count > 0 && starred ? "Remove from favorites" : "Add to favorites",
                              count > 0 && starred ? "star.fill" : "star") { changeSelection(favorite:!starred) }
                    RowAction("Duplicate selected connections…","plus.square.on.square") { reviewCopies = true }
                }.disabled(count == 0)
                Divider().frame(height:16)
                RowAction("Exit selection","xmark") { endSelection() }
            }.font(.system(size:13,weight:.medium)).foregroundStyle(Ink.symbol)
                .padding(.horizontal,8).frame(height:40).surface(8)
            ScrollView {
                LazyVGrid(columns:[GridItem(cards ? .adaptive(minimum:300) : .flexible(),spacing:12)],spacing:8) {
                    ForEach(model.results) { item in
                        let checked = selection.contains(item.id)
                        let summary = ConnectionSummary(item)
                        Button {
                            if checked { selection.remove(item.id) } else { selection.insert(item.id) }
                        } label: {
                            HStack(spacing:12) {
                                Image(systemName:checked ? "checkmark.square.fill" : "square").font(.system(size:17)).foregroundStyle(checked ? Ink.mint : Ink.quiet)
                                ConnectionMark(kind:summary.kind,system:summary.system)
                                VStack(alignment:.leading,spacing:4) {
                                    Text(item.title).font(.headline)
                                    Text(summary.address).foregroundStyle(Ink.quiet)
                                }
                                Spacer()
                                if !cards { Text(item.group).foregroundStyle(Ink.quiet) }
                                Text(item.service).font(.callout)
                            }.lineLimit(1).padding(14).surface(10,color:checked ? Ink.highlight : Ink.panel).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(checked ? .isSelected : [])
                    }
                }
            }
        }
        .onChange(of:ids) { _,visible in selection.formIntersection(visible) }
        .alert("Duplicate \(count) connections?",isPresented:$reviewCopies) {
            Button("Cancel",role:.cancel) {}
            Button("Save copies",action:saveCopies)
        } message: { Text("Each copy gets its own name. Groups and SSH key selections are kept. Enter passwords or S3 access keys when connecting. Nothing will start.") }
    }

    private func duplicate(_ item:DirectoryItem,fromTemplate:Bool = false) {
        switch item {
        case .ssh(let host):
            if forwarding,let rule = host.forwarding {
                duplicate(Tunnel(hostID:host.id,name:host.title,rule:rule,database:false))
            } else {
                var copy = copies.host(host)
                if fromTemplate { copy.name = ""; copy.group = group ?? copy.group }
                copyInfo = fromTemplate ? nil : (copy.id,false,false)
                draft = copy
            }
        case .file(let entry):
            var copy = copies.file(entry)
            if fromTemplate { copy.name = ""; copy.group = group ?? copy.group }
            copyInfo = (copy.id,entry.location.provider == .s3 && !entry.usesAccessKeys,fromTemplate)
            editing = copy
        }
    }
    private func duplicate(_ tunnel:Tunnel) {
        let copy = copies.tunnel(tunnel)
        copyInfo = (copy.id,false,false)
        editingTunnel = copy
    }
    private func databaseTunnel(_ host:Host?) -> Tunnel {
        var item = Tunnel(hostID:host?.id ?? UUID())
        if host == nil { item.server = Host() }
        item.rule.listen = Tunnel.suggestedPort(for:item.rule.port,excluding:copies.usedPorts(except:item.id))
        return item
    }
    private func newTunnel() {
        editingTunnel = databaseTunnel(hosts.first)
    }
    private func saveTunnel(_ tunnel:Tunnel,_ start:Bool) throws {
        let editing = tunnels.contains { $0.id == tunnel.id }
        tunnelData = try TunnelManager.shared.updating(tunnel,in:tunnels,using:hosts,start:start)
        ActivityLog.shared.record(.tunnels,editing ? "Updated tunnel" : "Created tunnel",tunnel.logTarget,.success)
        TunnelManager.shared.clearInactive(tunnel.id)
        tunnelScope = .all
        tunnelQuery = ""
        if start {
            tabs.showTunnel(tunnel.id)
            tabs.startTunnel(tunnel)
        }
    }
    private func newSSH() {
        draft = Host(group:group ?? "",favorite:favorites)
    }
    private func newFileHost(_ provider:Provider) {
        editing = SavedConnection(location:Location(provider:provider,path:provider == .sftp ? "." : ""),favorite:favorites,group:group)
    }
    private func resetFilters() {
        group = nil; kind = "All"; favorites = false; closeFilter(); failure = ""
    }
    @State private var choosing = false
    @AppStorage("connections.cards") private var cards = false
    @FocusState private var quickFocused:Bool
    private func service(_ service:ConnectionKind,_ caption:String,action:@escaping ()->Void) -> some View {
        Button {
            choosing = false
            DispatchQueue.main.async { action() }
        } label: {
            HStack(spacing:12) {
                ConnectionMark(kind:service)
                VStack(alignment:.leading,spacing:3) {
                    Text(service.rawValue).font(.system(size:14,weight:.medium))
                    Text(caption).font(.system(size:12)).foregroundStyle(Ink.quiet)
                }
                Spacer()
            }.padding(10).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle())
    }
    private var header:some View {
        HStack(spacing:12) {
            PageHeading(forwarding ? "Port forwarding" : "Connections",forwarding ? "arrow.left.arrow.right" : "rectangle.connected.to.line.below")
            Spacer()
            if forwarding {
                if !tunnels.isEmpty || !visible.isEmpty {
                    SearchBox(text:$tunnelQuery,hint:"Find tunnel or port")
                    DirectoryLayout(cards:$tunnelCards)
                }
                RowAction("New tunnel","plus",size:33,action:newTunnel)
            } else {
                if !fresh {
                    RowAction(selecting ? "Exit selection" : "Select connections","checklist",size:33) {
                        if selecting { endSelection() } else { selecting = true }
                    }.foregroundStyle(selecting ? Ink.mint : Ink.quiet)
                        .background(selecting ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:8))
                        .accessibilityAddTraits(selecting ? .isSelected : [])
                    DirectoryLayout(cards:$cards)
                }
                RowAction("New connection","plus",size:33) { choosing.toggle() }
                .disabled(selecting).keyboardShortcut("n",modifiers:[.command,.shift])
                .popover(isPresented:$choosing,arrowEdge:.bottom) {
                    VStack(spacing:3) {
                        service(.ssh,"Open a remote terminal",action:newSSH)
                        service(.sftp,"Transfer files over SSH") { newFileHost(.sftp) }
                        service(.s3,"Browse buckets and objects") { newFileHost(.s3) }
                        if !templates.isEmpty {
                            Divider()
                            Button {
                                choosing = false
                                DispatchQueue.main.async { library = true }
                            } label: {
                                HStack {
                                    Label("From template…",systemImage:"square.stack")
                                    Spacer()
                                    Text(String(templates.count)).foregroundStyle(Ink.quiet)
                                }.padding(12).contentShape(Rectangle())
                            }.buttonStyle(SidebarStyle())
                        }
                    }.padding(7).frame(width:278).formSurface()
                }
            }
        }
    }
    private var quickConnect:some View {
        HStack(spacing:12) {
            Image(systemName:"terminal").font(.system(size:15,weight:.medium)).foregroundStyle(Ink.quiet)
            Text("Quick SSH").font(.system(size:13,weight:.medium))
            Divider().frame(height:17)
            TextField("SSH address",text:$quick,prompt:Text("user@host:port or SSH alias").foregroundColor(Ink.quiet)).textFieldStyle(.plain)
                .font(.system(size:13)).focused($quickFocused).onSubmit(connect)
                .accessibilityLabel("Quick SSH connection")
            Button(action:connect) {
                HStack(spacing:6) {
                    Text("Connect")
                    Image(systemName:"return").font(.system(size:11))
                }.foregroundStyle(quick.isEmpty ? Ink.quiet : Ink.mint).font(.system(size:13,weight:.medium))
                    .frame(height:30).padding(.horizontal,9).contentShape(Rectangle())
            }.buttonStyle(SidebarStyle()).disabled(quick.isEmpty)
        }.padding(.leading,15).padding(.trailing,6).frame(height:44)
            .surface(9,color:Ink.panel)
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(quickFocused ? Ink.mint : .clear).allowsHitTesting(false))
    }
    // Keep filter text separate from the SSH draft. Return here never opens a session.
    private var connectionFilter:some View {
        HStack(spacing:10) {
            Image(systemName:"magnifyingglass").foregroundStyle(Ink.mint)
            TextField("Filter saved connections",text:$tabs.hostSearch)
                .textFieldStyle(.plain).focused($filterFocused)
                .task { findingConnections = true; filterFocused = true }
            if !query.isEmpty {
                RowAction("Clear search","xmark.circle.fill",size:24) {
                    tabs.hostSearch = ""
                    filterFocused = true
                }.foregroundStyle(Ink.quiet)
            }
            Divider().frame(height:17)
            Button("Done",action:closeFilter).buttonStyle(.plain).foregroundStyle(Ink.mint)
                .keyboardShortcut(.cancelAction).help("Clear search and return to Quick SSH · Esc")
        }.font(.system(size:13)).padding(.horizontal,15).frame(height:44)
            .surface(9,color:Ink.panel)
            .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(filterFocused ? Ink.mint : .clear).allowsHitTesting(false))
    }
    private func filters(_ model:HostDirectory) -> some View {
        HStack(spacing:10) {
            HStack(spacing:5) {
                ForEach(["All","SSH","SFTP","S3"],id:\.self) { service in
                    ScopeButton(service,model.counts[service,default:0],selected:kind == service) { kind = service }
                }
            }.fixedSize()
            Spacer(minLength:0)
            if filtered {
                Button("Clear",action:resetFilters).buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    .help("Clear search and all filters").fixedSize()
            }
            Menu {
                Picker("Group",selection:$tabs.hostGroup) {
                    Text("All groups").tag(String?.none)
                    Text("Ungrouped").tag(Optional(""))
                    ForEach(model.groups,id:\.self) { name in Text(name).tag(Optional(name)) }
                }.pickerStyle(.inline)
                if model.groups.isEmpty {
                    Divider()
                    Text("Type a group name when editing a connection.")
                }
            } label: {
                Label(group == "" ? "Ungrouped" : group ?? "All groups",systemImage:"folder")
            }.menuStyle(.borderlessButton).menuIndicator(.visible)
                .tint(group == nil ? Ink.quiet : Ink.mint)
                .padding(.horizontal,9).frame(width:132,height:30)
                .background(group == nil ? .clear : Ink.highlight,in:RoundedRectangle(cornerRadius:7))
                .help(group == "" ? "Ungrouped" : group ?? "Filter by group")
            Button { favorites.toggle() } label: {
                HStack(spacing:6) {
                    Image(systemName:favorites ? "star.fill" : "star")
                    Text("Favorites")
                    Text(String(model.favoriteCount)).font(.system(size:11)).monospacedDigit()
                }.font(.system(size:13,weight:.medium)).foregroundStyle(favorites ? Ink.mint : Ink.quiet)
                    .padding(.horizontal,9).frame(height:30).background(favorites ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
            }.buttonStyle(.plain).fixedSize().help(favorites ? "Show all matching connections" : "Show only favorites")
                .accessibilityAddTraits(favorites ? .isSelected : [])
            Divider().frame(height:16)
            HStack(spacing:3) {
                RowAction("Filter saved connections · ⌘F","magnifyingglass") {
                    findingConnections = true
                    filterFocused = true
                }.keyboardShortcut("f")
                    .foregroundStyle(showingFilter ? Ink.mint : Ink.quiet)
                    .background(showingFilter ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                    .accessibilityAddTraits(showingFilter ? .isSelected : [])
                DirectorySort(order:$order,data:$arrangementData,grouped:true)
            }.fixedSize()
        }
    }
    private func star(_ item:DirectoryItem) -> some View {
        let action = item.favorite ? "Remove from favorites" : "Add to favorites"
        return Button {
            switch item {
            case .ssh(let host):
                hosts = hosts.map { var h = $0; if h.id == host.id { h.favorite.toggle() }; return h }
            case .file(let entry):
                saved = saved.map { var h = $0; if h.id == entry.id { h.favorite.toggle() }; return h }
            }
        } label: {
            Image(systemName:item.favorite ? "star.fill" : "star").font(.system(size:14))
                .foregroundStyle(item.favorite ? Ink.white : Ink.quiet.opacity(0.72))
                .frame(width:28,height:30).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help(action).accessibilityLabel(action+" · "+item.title)
    }
    private func groupMenu(_ item:DirectoryItem) -> some View {
        Menu("Move to group") {
            Button("Ungrouped") { assign(item,"") }.disabled(item.group.isEmpty)
            ForEach(directory.groups,id:\.self) { name in
                Button(name) { assign(item,name) }.disabled(item.group.caseInsensitiveCompare(name) == .orderedSame)
            }
            Divider()
            Button("New group…") {
                groupName = ""
                groupTarget = item
            }
        }
    }
    @State private var groupTarget:DirectoryItem?
    @State private var groupName = ""
    private func assign(_ item:DirectoryItem,_ input:String) {
        let name = HostDirectory.groupName(input,among:directory.groups)
        switch item {
        case .ssh:
            hosts = hosts.map { var h = $0; if h.id == item.id { h.group = name }; return h }
        case .file:
            saved = saved.map { var h = $0; if h.id == item.id { h.group = name }; return h }
        }
        if group != nil { group = name }
    }
    @State private var tunnelQuery = ""
    private enum TunnelScope { case all,active,project }
    @State private var tunnelScope:TunnelScope = .project
    @State private var projectRules:Project?
    @ViewBuilder private func tunnelRow(_ tunnel:Tunnel,host:Host?,projectLink:ProjectLink?) -> some View {
        if let projectLink {
            TunnelRow(tunnel:tunnel,host:host,edit:{ projectRules = tabs.projectStore.find(tabs.projectID) },
                      context:.project(projectLink),card:tunnelCards)
        } else {
            TunnelRow(tunnel:tunnel,host:host,edit:{ editingTunnel = tunnel },
                      context:.directory(duplicate:{ duplicate(tunnel) },remove:{ removingTunnel = tunnel }),card:tunnelCards)
        }
    }
    @ViewBuilder private var tunnelPage:some View {
        let arrangement = ConnectionArrangement.decode(tunnelArrangement)
        let saved = arrangement.sorted(tunnels,by:tunnelOrder,title:\.title)
        let attached = visible
        if saved.isEmpty && attached.isEmpty {
            TunnelWelcome(database:newTunnel,custom:{
                var item = databaseTunnel(hosts.first)
                item.database = false
                item.rule = Forward()
                editingTunnel = item
            })
        } else {
            let servers = hosts
            let term = tunnelQuery.trimmingCharacters(in:.whitespacesAndNewlines)
            let matches = saved.filter { tunnel in
                let host = tunnel.server ?? servers.first { $0.id == tunnel.hostID }
                return tunnel.matches(term,host:host)
            }
            let active = matches.filter { TunnelManager.shared.active($0.id) }
            let projectLinks = tabs.projectTunnels
            let projectRows = matches.filter { tunnel in
                projectLinks.first { $0.id == tunnel.id }?.matches(.tunnel(tunnel,hosts:servers)) == true
            }
            let showProject = tunnelScope == .project && !projectLinks.isEmpty && !saved.isEmpty
            let showActive = tunnelScope == .active && !saved.isEmpty
            let rows = showProject ? projectRows : showActive ? active : matches
            let linked = attached.filter { host in
                guard let rule = host.forwarding else { return false }
                return term.isEmpty || [host.title,host.address,rule.listen,rule.destination,rule.port,rule.kind.rawValue]
                    .contains { $0.localizedCaseInsensitiveContains(term) }
            }
            if !saved.isEmpty {
                HStack(spacing:5) {
                    ScopeButton("All tunnels",matches.count,selected:!showActive && !showProject) { tunnelScope = .all }
                    if !projectLinks.isEmpty {
                        ScopeButton("This project",projectRows.count,selected:showProject) { tunnelScope = .project }
                    }
                    ScopeButton("Active",active.count,selected:showActive) { tunnelScope = .active }
                    Spacer()
                    TunnelAlertMenu()
                    DirectorySort(order:$tunnelOrder,data:$tunnelArrangement,grouped:false)
                }
            }
            if rows.isEmpty && (showProject || showActive || linked.isEmpty) {
                EmptyResults(title:showActive && term.isEmpty ? "No active tunnels" : "No matching tunnels") {
                    tunnelScope = .all
                    tunnelQuery = ""
                }
            } else {
                ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:16) {
                        if !rows.isEmpty {
                            DirectoryItems(items:rows,cards:tunnelCards,framed:tunnelCards || !Ink.carbon,move:{ id,target in
                                var next = arrangement
                                if next.move(id,to:target,visible:rows.map(\.id),all:saved.map(\.id)),
                                   let data = try? JSONEncoder().encode(next) {
                                    tunnelArrangement = data
                                    tunnelOrder = .manual
                                }
                            }) { tunnel in
                                tunnelRow(tunnel,host:tunnel.server ?? servers.first(where:{ $0.id == tunnel.hostID }),
                                          projectLink:showProject ? projectLinks.first(where:{ $0.id == tunnel.id }) : nil)
                            }
                        }
                        if !linked.isEmpty && !showActive && !showProject {
                            Text("Starts with SSH login").font(.headline).padding(.top,4)
                            LazyVGrid(columns:directoryColumns(tunnelCards),spacing:14) {
                                ForEach(linked) { host in card(host) }
                            }
                        }
                    }
                }.scrollBounceBehavior(.basedOnSize)
                .onChange(of:tabs.revealTunnel,initial:true) { _,id in
                    guard let id else { return }
                    DispatchQueue.main.async {
                        proxy.scrollTo(id,anchor:.center)
                        if tabs.revealTunnel == id { tabs.revealTunnel = nil }
                    }
                }
                }
            }
        }
    }
    private var browser:some View {
        VStack(alignment:.leading,spacing:16) {
            header
            if forwarding {
                tunnelPage.onChange(of:tabs.revealTunnel,initial:true) { _,id in
                    if id != nil { tunnelScope = .all; tunnelQuery = "" }
                }.onChange(of:Set(TunnelManager.shared.runs.values.filter { $0.attention != nil }.map(\.tunnel.id))) { old,new in
                    if new.contains(where:{ !old.contains($0) }) { tunnelScope = .all }
                }
            }
            else {
                if showingFilter { connectionFilter } else { quickConnect }
                if !failure.isEmpty { Text(failure).foregroundStyle(Ink.warning) }
                if fresh {
                    Text("Add your first connection").font(.system(size:19,weight:.semibold)).padding(.top,10)
                    HStack(spacing:14) {
                        choice(.ssh,"Terminal access",action:newSSH)
                        choice(.sftp,"Remote files") { newFileHost(.sftp) }
                        choice(.s3,"Buckets and folders") { newFileHost(.s3) }
                    }
                    Spacer()
                } else {
                    let model = directory
                    filters(model)
                    if selecting {
                        selectionView(model)
                    } else if model.results.isEmpty {
                        ContentUnavailableView {
                            Label(favorites ? "No matching favorites" : "No matching connections",systemImage:favorites ? "star" : "magnifyingglass")
                        } description: {
                            Text(favorites ? "Click the star next to a connection to add it to Favorites." : "Try another search, group or service.")
                        } actions: {
                            Button("Clear filters",action:resetFilters)
                        }.centeredPlaceholder()
                    } else if !cards {
                        connectionList(model.results)
                    } else {
                        ScrollView {
                            DirectoryItems(items:model.results,cards:true,framed:false,move:{ move($0,to:$1) }) { item in
                                switch item {
                                case .ssh(let host): card(host)
                                case .file(let entry): fileCard(entry)
                                }
                            }
                        }
                    }
                }
            }
        }.pageInsets()
        .sheet(item:$projectRules) { ProjectEditor(tabs:tabs,project:$0,section:.tunnels) }
        .sheet(item:$editingTunnel,onDismiss:{ copyInfo = nil }) { [copyInfo] item in
            TunnelEditor(draft:item,hosts:hosts,usedPorts:copies.usedPorts(except:item.id),
                existing:tunnels.contains { $0.id == item.id },copying:copyInfo?.id == item.id,save:saveTunnel)
        }
        .alert("Delete saved tunnel?",isPresented:Binding(get:{removingTunnel != nil},set:{ if !$0 { removingTunnel = nil } }),presenting:removingTunnel) { item in
            Button("Cancel",role:.cancel) {}
            Button("Delete tunnel",role:.destructive) {
                if let data = try? TunnelManager.shared.removing(item.id,from:tunnels) {
                    tunnelData = data
                    TunnelManager.shared.changed()
                    ActivityLog.shared.record(.tunnels,"Removed tunnel",item.logTarget,.success)
                }
            }
        } message: { _ in Text("This deletes the rule for all projects and stops the tunnel. The saved SSH host stays in Connections.") }
    }
    func choice(_ service:ConnectionKind,_ subtitle:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(alignment:.leading,spacing:8) {
                ConnectionMark(kind:service).padding(.bottom,10)
                Text(service.rawValue).font(.system(size:16,weight:.medium))
                Text(subtitle).foregroundStyle(Ink.quiet).font(.system(size:13))
            }.padding(20).frame(maxWidth:.infinity,alignment:.leading).surface()
        }.buttonStyle(SidebarStyle())
    }
    var body: some View {
        browser
        .onChange(of:tabs.addingSSH,initial:true) { _,requested in
            guard requested,!forwarding else { return }
            tabs.addingSSH = false
            newSSH()
        }
        .sheet(item:$savingTemplate) { item in templateEditor(item) }
        .sheet(isPresented:$library) { templateLibrary }
        .sheet(item:$groupTarget) { item in
            VStack(alignment:.leading,spacing:16) {
                Text("New group").font(.title2.bold())
                Text(selecting ? "Move the selected connections to a new group." : "Move "+item.title+" into a group. You can add more connections from their ••• menus.")
                    .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                TextField("Group name",text:$groupName)
                HStack {
                    Button("Cancel") { groupTarget = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button(selecting ? "Move selected" : "Move connection") {
                        if selecting { changeSelection(groupName:groupName) } else { assign(item,groupName) }
                        groupTarget = nil
                    }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                        .disabled(groupName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }.padding(24).frame(width:400).formSurface()
        }
        .sheet(item:$editing,onDismiss:{ copyInfo = nil }) { [copyInfo] entry in
            ConnectionEditor(item:entry,existing:saved.contains { $0.id == entry.id },
                copying:copyInfo?.id == entry.id && copyInfo?.template == false,useProfile:copyInfo?.profile == true,groups:directory.groups) { updated in
                let editing = saved.contains { $0.id == updated.id }
                saved = saved.filter { $0.id != updated.id } + [updated]
                ActivityLog.shared.record(.hosts,editing ? "Updated file connection" : "Added file connection",updated.location.logTarget,.success)
                if !editing { resetFilters() } else if group != nil { group = updated.group ?? "" }
            }
        }.alert("Remove connection?",isPresented:Binding(get:{deleting != nil},set:{ if !$0 { deleting = nil } })) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                guard let entry = deleting else { return }
                do {
                    if entry.hasKeys { try VaultKeychain.remove(entry.id) }
                    if entry.hasPassword == true { try SFTPKeychain.remove(entry.id) }
                    saved = saved.filter { $0.id != entry.id }
                    if group != nil { group = nil }
                    ActivityLog.shared.record(.hosts,"Removed file connection",entry.location.logTarget,.success)
                } catch { failure = error.localizedDescription }
            }
        } message: { Text("Removes the saved connection and its saved credentials from this Mac. Remote files and open sessions stay unchanged.") }.sheet(item:$draft,onDismiss:{ copyInfo = nil }) { [copyInfo] host in
            HostEditor(draft:host,existing:hosts.contains { $0.id == host.id },
                copying:copyInfo?.id == host.id,usedPorts:copies.usedPorts(except:host.id),groups:directory.groups) { updated in
                let editing = hosts.contains { $0.id == updated.id }
                hosts = hosts.filter { $0.id != updated.id } + [updated]
                ActivityLog.shared.record(.hosts,editing ? "Updated SSH host" : "Added SSH host",updated.logTarget,.success)
                if !editing { resetFilters() } else if group != nil { group = updated.group }
            }
        }.alert("Remove saved host?",isPresented:Binding(get:{removing != nil},set:{if !$0 { removing = nil }})) {
            Button("Cancel",role:.cancel) {}
            Button("Remove",role:.destructive) {
                guard let removing else { return }
                hosts = hosts.filter { $0.id != removing.id }
                ActivityLog.shared.record(.hosts,"Removed SSH host",removing.logTarget,.success)
                group = nil
            }
        } message: {
            if tunnels.contains(where:{ $0.hostID == removing?.id }) {
                Text("Tunnels using this host will need a new SSH host before they can start again.")
            } else { Text(removing?.title ?? "") }
        }
    }
    func connect() {
        do {
            var server = Host()
            try server.setEndpoint(quick,username:"",port:"")
            tabs.open(server)
        } catch { tabs.issue = error.localizedDescription }
    }
    @ViewBuilder private func itemActions(_ item:DirectoryItem) -> some View {
        arrangeMenu(item)
        switch item {
        case .ssh(let host):
            Button("Edit") { draft = host }
            Button(forwarding ? "Duplicate tunnel…" : "Duplicate…") { duplicate(item) }
            if !forwarding { Button("Save as template…") { saveTemplate(item) } }
            Button("Create database tunnel…") { editingTunnel = databaseTunnel(host) }
            Button("Open in new tab") { tabs.open(host) }
            groupMenu(item)
            Button("Remove",role:.destructive) { removing = host }
        case .file(let entry):
            Button("Edit") { editing = entry }
            Button("Duplicate…") { duplicate(item) }
            Button("Save as template…") { saveTemplate(item) }
            groupMenu(item)
            Button("Remove",role:.destructive) { deleting = entry }
        }
    }
    private func itemMenu(_ item:DirectoryItem) -> some View {
        Menu { itemActions(item) } label: { Image(systemName:"ellipsis").frame(width:26,height:26) }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Ink.quiet).frame(width:28)
        .accessibilityLabel("Options for "+item.title).help("More options")
    }
    private func connectionList(_ items:[DirectoryItem]) -> some View {
        // Match the card view's choice of live session first, then most recent closed tab.
        var sessions:[UUID:Session] = [:]
        for session in tabs.sessions {
            guard let id = session.host?.id else { continue }
            if !session.closed || sessions[id]?.closed != false { sessions[id] = session }
        }
        let sessionCount = sessions.isEmpty ? 0 : items.filter { sessions[$0.id] != nil }.count
        let rowsHeight = CGFloat(items.count) * (DirectoryMetrics.row + 1) - 1
            + CGFloat(sessionCount) * DirectoryMetrics.session
        return VStack(spacing:0) {
            HStack(spacing:15) {
                Text("Name").frame(maxWidth:.infinity,alignment:.leading)
                Text("Service").frame(width:128,alignment:.leading)
                Text("Group").frame(width:112,alignment:.leading)
                Color.clear.frame(width:136,height:1)
            }.font(.system(size:12,weight:.medium)).foregroundStyle(Ink.quiet)
                .padding(.horizontal,16).frame(height:34).background(Ink.subtle.opacity(0.42))
            Rectangle().fill(Ink.line).frame(height:1)
            ScrollView {
                DirectoryItems(items:items,cards:false,framed:false,move:{ move($0,to:$1) }) { item in
                    connectionRow(item,session:sessions[item.id])
                }
            }.frame(maxHeight:rowsHeight).scrollBounceBehavior(.basedOnSize)
        }.surface(12).clipShape(RoundedRectangle(cornerRadius:12))
            .frame(maxHeight:.infinity,alignment:.top)
    }
    private func connectionRow(_ item:DirectoryItem,session:Session?) -> some View {
        let presentation = ConnectionSummary(item)
        func launch() {
            switch item {
            case .ssh(let host): tabs.connect(host)
            case .file(let entry): open(entry)
            }
        }
        return VStack(spacing:0) {
            HStack(spacing:15) {
                Button(action:launch) {
                    HStack(spacing:12) {
                        ConnectionMark(kind:presentation.kind,system:presentation.system)
                        VStack(alignment:.leading,spacing:4) {
                            Text(item.title).font(.system(size:14,weight:.semibold))
                            Text(presentation.address).font(.system(size:12.5)).foregroundStyle(Ink.quiet)
                        }.lineLimit(1).truncationMode(.middle)
                        Spacer(minLength:0)
                    }.frame(maxWidth:.infinity,alignment:.leading).frame(height:62).contentShape(Rectangle())
                }.buttonStyle(.plain).help(presentation.address)
                VStack(alignment:.leading,spacing:3) {
                    Text(presentation.kind.rawValue).font(.system(size:13,weight:.medium))
                    if !presentation.detail.isEmpty {
                        Text(presentation.detail).font(.system(size:12)).foregroundStyle(Ink.quiet)
                    }
                }.frame(width:128,alignment:.leading).lineLimit(1)
                Text(item.group.isEmpty ? "—" : item.group).foregroundStyle(Ink.quiet)
                    .font(.system(size:13)).lineLimit(1).frame(width:112,alignment:.leading)
                HStack(spacing:4) {
                    Spacer(minLength:0)
                    if case .ssh(let host) = item {
                        RowAction("Browse files on "+item.title,"folder") { tabs.browse(host) }
                        RowAction("Open terminal for "+item.title,"terminal",action:launch)
                    } else {
                        RowAction("Browse files on "+item.title,"folder",action:launch)
                    }
                    star(item)
                    itemMenu(item)
                }.frame(width:136)
            }.frame(height:DirectoryMetrics.row)
            if let session {
                SessionControls(session:session).padding(.bottom,10).frame(height:DirectoryMetrics.session)
            }
        }.padding(.horizontal,16).modifier(DirectoryHover())
        .contextMenu { itemActions(item) }
    }
    func tile(_ title:String,_ address:String,_ service:String,_ icon:ConnectionKind,system:HostOS? = nil,open:@escaping ()->Void) -> some View {
        Button(action:open) {
            HStack(spacing:14) {
                ConnectionMark(kind:icon,system:system)
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:15,weight:.medium))
                    Text(address).foregroundStyle(Ink.quiet).font(.system(size:13)).truncationMode(.middle)
                    Text(service).foregroundStyle(Ink.quiet).font(.system(size:12,weight:.medium))
                }.lineLimit(1)
                Spacer(minLength:0)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help(address)
    }
    func card(_ host:Host) -> some View {
        let linked = tabs.sessions.filter { $0.host?.id == host.id }
        let session = linked.last(where:{ !$0.closed }) ?? linked.last
        return VStack(spacing:14) {
        HStack {
            tile(host.title,host.address + (host.port.isEmpty ? "" : ":" + host.port),[host.system?.rawValue ?? "SSH",host.environment?.rawValue ?? "",host.group].filter { !$0.isEmpty }.joined(separator:"  ·  "),.ssh,system:host.system) { tabs.connect(host) }
            star(.ssh(host))
            itemMenu(.ssh(host))
        }
        if forwarding,let rule = host.forwarding {
            Button { draft = host } label: {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Text(rule.kind.rawValue+" tunnel").font(.headline).foregroundStyle(Ink.mint)
                        Spacer()
                        Image(systemName:"slider.horizontal.3")
                    }
                    HStack {
                        Text((rule.kind == .remote ? "Server" : "Mac")+":"+rule.listen)
                        Image(systemName:"arrow.right").foregroundStyle(Ink.quiet)
                        Text(rule.kind == .dynamic ? "SOCKS proxy" : rule.destination+":"+rule.port).truncationMode(.middle)
                    }.font(.system(size:12,design:.monospaced)).lineLimit(1)
                }.padding(12).surface(9,color:Ink.field)
            }.buttonStyle(.plain).help("Edit forwarding")
        }
        Divider()
        HStack(spacing:6) {
            if let session { SessionControls(session:session) }
            else { Spacer(minLength:0) }
            if !forwarding {
                RowAction("Browse "+host.title+" using SFTP","folder",size:26) { tabs.browse(host) }
            }
            if let session {
                RowAction("Show terminal for "+host.title,"terminal",size:26) { tabs.showProjectTab(session) }
            } else {
                RowAction("Open terminal for "+host.title,"terminal",size:26) { tabs.connect(host) }
            }
        }.font(.system(size:13,weight:.medium)).frame(height:26)
        }.padding(18).surface()
        .contextMenu { itemActions(.ssh(host)) }
    }
    func fileCard(_ entry:SavedConnection) -> some View {
        let summary = ConnectionSummary(.file(entry))
        return VStack(spacing:14) {
        HStack {
            tile(entry.name,summary.address,[summary.kind.rawValue,entry.group ?? ""].filter { !$0.isEmpty }.joined(separator:"  ·  "),summary.kind) { open(entry) }
            star(.file(entry))
            itemMenu(.file(entry))
        }
        Divider()
        HStack {
            Text(summary.detail).foregroundStyle(Ink.quiet)
            Spacer()
            RowAction("Browse files on "+entry.name,"folder",size:26) { open(entry) }
        }.font(.system(size:13,weight:.medium)).frame(height:24)
        }.padding(18).surface()
        .contextMenu { itemActions(.file(entry)) }
    }
    func open(_ entry:SavedConnection) {
        failure = ""
        tabs.openFiles(entry,in:tabs.right)
    }
}


private enum DirectoryMetrics {
    static let row:CGFloat = 68
    static let session:CGFloat = 34
}

private struct ConnectionSummary {
    let kind:ConnectionKind
    let address:String
    let detail:String
    var system:HostOS?
    init(_ item:DirectoryItem) {
        switch item {
        case .ssh(let host):
            kind = .ssh
            system = host.system
            address = host.address + (host.port.isEmpty ? "" : ":" + host.port)
            detail = host.system?.rawValue ?? ""
        case .file(let entry):
            let location = entry.location
            if location.provider == .s3 {
                kind = .s3
                address = location.label
                detail = location.region.isEmpty ? "Auto region" : location.region
            } else {
                kind = .sftp
                let port = location.sftpPort.map { ":"+String($0) } ?? ""
                address = location.account + port + (location.path == "." ? "" : " · "+location.path)
                detail = location.passwordLogin == true ? "Password" : "SSH key or agent"
            }
        }
    }
}
