import SwiftUI

// A window request carries only an opaque, one-use ID. The PTY stays with
// the source until SwiftUI has actually mounted the destination workspace.
@MainActor final class TerminalWindow {
    private static var requests:[UUID:TerminalWindow] = [:]
    weak var source:Tabs?
    weak var session:Session?
    let index:Int
    let sibling:UUID?
    let wasLead:Bool
    let saved:ProjectTerminal?
    let point:CGPoint?

    init?(_ session:Session,from source:Tabs,at point:CGPoint?) {
        guard session.owner === source,source.isForeground,
              source.draftTarget == nil,source.window?.attachedSheet == nil,
              source.closingTerminal == nil,session.phase != .disconnecting,
              let index=source.sessions.firstIndex(where:{ $0 === session }) else { return nil }
        self.source = source
        self.session = session
        self.index = index
        sibling = source.partner(session)?.id
        wasLead = source.isSplitLead(session)
        saved = session.projectPane
        self.point = point
    }

    static func outside(_ point:CGPoint,frame:CGRect) -> Bool {
        // Hysteresis for overshoots when moving the first/last tab.
        !frame.insetBy(dx:-10,dy:-10).contains(point)
    }
    static func returnZone(_ point:CGPoint,frame:CGRect) -> Bool {
        frame.contains(point) && point.y >= frame.maxY-TabHitArea.height
    }
    static func returnsHome(_ session:Session,at point:CGPoint) -> Bool {
        guard let origin=session.returnTab?.source,let window=origin.switcher?.active.window,
              window.isVisible,!window.isMiniaturized,window.attachedSheet == nil,
              origin.draftTarget == nil,origin.closingTerminal == nil else { return false }
        return returnZone(point,frame:window.frame)
    }
    static func open(_ session:Session,from tabs:Tabs,at point:CGPoint?,using openWindow:OpenWindowAction) {
        guard let request=TerminalWindow(session,from:tabs,at:point) else { return }
        if let point,returnsHome(session,at:point) {
            returnToSource(session)
            return
        }
        let id=UUID()
        requests[id] = request
        openWindow(id:"detached-terminal",value:id)
        DispatchQueue.main.asyncAfter(deadline:.now()+10) { requests[id] = nil }
    }

    static func receive(_ id:UUID,in destination:Tabs) {
        guard let request=requests.removeValue(forKey:id),
              destination.sessions.isEmpty,request.move(to:destination) else { return }
        destination.railVisible = false
        destination.detachedWindow = true
        if let point=request.point {
            DispatchQueue.main.async { [weak destination] in
                guard let window=destination?.window,let screen=NSScreen.screens.first(where:{ $0.frame.contains(point) }) else { return }
                let size=window.frame.size, area=screen.visibleFrame
                let x=max(area.minX,min(point.x-160,area.maxX-size.width))
                let y=min(area.maxY,max(point.y+23,area.minY+size.height))
                window.setFrameTopLeftPoint(CGPoint(x:x,y:y))
            }
        }
    }

    @discardableResult func move(to destination:Tabs) -> Bool {
        guard let session,let source,source !== destination,source.isForeground,
              session.owner === source,session.phase != .disconnecting,
              source.sessions.contains(where:{ $0 === session }),
              !destination.sessions.contains(where:{ $0 === session }),
              source.draftTarget == nil,destination.draftTarget == nil,
              source.closingTerminal == nil,destination.closingTerminal == nil,
              source.window?.attachedSheet == nil,destination.window?.attachedSheet == nil else { return false }

        let returning = session.returnTab?.source === destination ? session.returnTab : nil
        let other = source.partner(session)
        let visible = source.selected == session.id.uuidString || source.search.selectedPane === session
        if session.started { session.preserveViewport() }
        source.search.remove(session)
        source.separate(session)
        source.sessions.removeAll { $0 === session }
        let next = other ?? source.sessions.dropFirst(index).first ?? source.sessions.last
        if source.lastTerminal == session.id { source.lastTerminal = next?.id }
        if visible {
            if let next { source.showProjectTab(next) }
            else { source.selected = source.projectID == nil ? "Connections" : "Project details" }
        }
        session.owner = destination
        session.projectPane = nil
        if let saved=returning?.saved,let project=destination.projectStore.find(destination.projectID),
           project.terminals.filter({ $0 == saved }).count > destination.sessions.filter({ $0.projectPane == saved }).count {
            session.projectPane = saved
        }
        if returning != nil { session.returnTab = nil }
        else if session.returnTab?.source == nil { session.returnTab = self }
        let target = min(returning?.index ?? destination.sessions.count,destination.sessions.count)
        destination.sessions.insert(session,at:target)
        if let sibling=returning?.sibling,
           let partner=destination.sessions.first(where:{ $0.id == sibling }),
           destination.partner(partner) == nil {
            destination.selected = (returning?.wasLead == true ? session : partner).id.uuidString
            destination.pair(session,partner)
        }
        destination.showProjectTab(session)
        if session.started { destination.search.ready(session) }
        return true
    }

    static func returnToSource(_ session:Session) {
        guard let source=session.owner,let parent=session.returnTab?.source,
              let projects=parent.switcher,let window=projects.active.window,
              window.attachedSheet == nil,
              let request=TerminalWindow(session,from:source,at:nil),
              request.move(to:parent) else { return }
        projects.activate(parent)
        window.makeKeyAndOrderFront(nil)
        // Never close a window that acquired additional work while detached.
        if source.detachedWindow,source.sessions.isEmpty,source.switcher?.work.count == 1,
           source.projectID == nil,source.fileTabs.count == 1,!source.filePanes.contains(where:{ $0.visited }),
           source.closingWarnings(windowClosed:true).isEmpty {
            source.window?.performClose(nil)
        }
    }
}

// A nonactivating pointer cue stays visible beyond the strip. Never put a
// terminal snapshot, host, command or directory on another screen.
@MainActor final class TabDropCue {
    private let panel = NSPanel(contentRect:NSRect(x:0,y:0,width:140,height:32),
                                styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:true)
    private var returning:Bool?
    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.isExcludedFromWindowsMenu = true
        panel.level = .floating
        panel.collectionBehavior = [.transient,.fullScreenAuxiliary,.ignoresCycle]
    }
    func show(at point:CGPoint,returning:Bool) {
        if self.returning != returning {
            self.returning = returning
            panel.contentView = NSHostingView(rootView:
                Label(returning ? "Return tab" : "New window",
                      systemImage:returning ? "arrow.uturn.backward" : "macwindow.badge.plus")
                    .font(.system(size:12,weight:.medium))
                    .frame(width:140,height:32)
                    .background(.regularMaterial,in:Capsule())
                    .overlay(Capsule().strokeBorder(.primary.opacity(0.13),lineWidth:0.75)))
        }
        let area = NSScreen.screens.first { $0.frame.contains(point) }?.visibleFrame
        let x = point.x+156 > (area?.maxX ?? .infinity) ? point.x-156 : point.x+16
        let y = point.y-46 < (area?.minY ?? 0) ? point.y+14 : point.y-46
        panel.setFrameOrigin(CGPoint(x:x,y:y))
        if !panel.isVisible { panel.orderFront(nil) }
    }
    func hide() { panel.orderOut(nil) }
}
