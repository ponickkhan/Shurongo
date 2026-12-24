import SwiftUI

// This is deliberately a window-local gesture. Shells, paths and output
// never become drag payloads, and a WebView cannot interpret a drop as paste.
enum PanePlacement:Equatable {
    case swap, split, separate
    var label:String {
        switch self {
        case .swap: return "Swap panes"
        case .split: return "Split here"
        case .separate: return "Separate into tabs"
        }
    }
    var symbol:String {
        switch self {
        case .swap: return "arrow.left.arrow.right"
        case .split: return "rectangle.split.2x1"
        case .separate: return "rectangle.on.rectangle"
        }
    }
}

@MainActor extension Tabs {
    func placement(of source:Session,over target:Session,tab:Bool) -> PanePlacement? {
        guard isForeground, draftTarget == nil, !search.editing,
              sessions.contains(where:{ $0 === source }),sessions.contains(where:{ $0 === target }),
              let active = search.selectedPane,
              active === source || (!expandedPane && partner(active) === source) else { return nil }
        if let sibling = partner(source) {
            if tab && target === source { return .separate }
            return sibling === target && !expandedPane ? .swap : nil
        }
        return tab && source !== target && partner(target) == nil ? .split : nil
    }

    @discardableResult
    func placePane(_ source:Session,over target:Session,tab:Bool,expecting action:PanePlacement) -> Bool {
        guard placement(of:source,over:target,tab:tab) == action,
              let active = search.selectedPane else { return false }
        for pane in (source === target ? [source] : [source,target]) where pane.started && pane.surface.window != nil {
            pane.preserveViewport()
        }
        switch action {
        case .swap:
            // The selected tab identifies the leading side. Keyboard focus
            // is independent and must stay with the same terminal.
            selected = (isSplitLead(source) ? target : source).id.uuidString
            search.restorePane(active)
        case .split:
            pair(target,source)
            selected = target.id.uuidString
            search.restorePane(source)
        case .separate:
            changePersistentSplit(source,axis:"separate")
            separate(source)
            selected = source.id.uuidString
            search.restorePane(source)
        }
        return true
    }
}

@MainActor @Observable final class PaneMove {
    struct Destination:Equatable {
        let id:UUID
        let tab:Bool
        let action:PanePlacement
    }
    private(set) var source:UUID?
    private(set) var destination:Destination?
    func cancel() {
        source = nil
        destination = nil
    }
    // SwiftUI can briefly keep both the outgoing and incoming copy of a
    // split alive. Use only anchors that are still on screen in this window.
    @ObservationIgnored fileprivate let anchors = NSHashTable<PaneRegion>.weakObjects()
    // A SwiftUI background can report the entire scroll strip as visible.
    static func contains(_ point:NSPoint,bounds:NSRect,visible:NSRect) -> Bool {
        bounds.intersection(visible).contains(point)
    }
    func update(_ session:Session,in tabs:Tabs,point:NSPoint,window:NSWindow) {
        if source != session.id { source = session.id }
        var next:Destination?
        for region in anchors.allObjects {
            guard region.window === window, !region.isHiddenOrHasHiddenAncestor,
                  Self.contains(region.convert(point,from:nil),bounds:region.bounds,visible:region.visibleRect),
                  let candidate = region.session,
                  let action = tabs.placement(of:session,over:candidate,tab:region.tab) else { continue }
            next = Destination(id:candidate.id,tab:region.tab,action:action)
            if region.tab { break }
        }
        if destination != next { destination = next }
    }
    func finish(_ session:Session,in tabs:Tabs) {
        defer { cancel() }
        guard source == session.id,let dest = destination,
              let target = tabs.sessions.first(where:{ $0.id == dest.id }) else { return }
        tabs.placePane(session,over:target,tab:dest.tab,expecting:dest.action)
    }
}

// Use actual clipped AppKit coordinates across scroll and split views.
fileprivate final class PaneRegion:NSView {
    weak var session:Session?
    var tab = false
}

private struct PaneAnchor:NSViewRepresentable {
    let session:Session
    let tab:Bool
    let move:PaneMove
    func makeNSView(context:Context) -> PaneRegion { PaneRegion() }
    func updateNSView(_ view:PaneRegion,context:Context) {
        view.session = session
        view.tab = tab
        move.anchors.add(view)
    }
}

struct PaneDrop:ViewModifier {
    let session:Session
    let tab:Bool
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content:Content) -> some View {
        let dest = tabs.paneMove.destination
        content.background(PaneAnchor(session:session,tab:tab,move:tabs.paneMove).allowsHitTesting(false))
            .overlay {
                if let dest, dest.id == session.id, dest.tab == tab {
                    let edge = RoundedRectangle(cornerRadius:tab ? 17 : 10,style:.continuous)
                    ZStack {
                        edge.fill(tab ? Ink.bar : Ink.mint.opacity(0.085))
                        edge.strokeBorder(Ink.mint.opacity(0.78),lineWidth:1.25)
                        Label(dest.action.label,systemImage:dest.action.symbol)
                            .font(.system(size:12,weight:.semibold))
                            .foregroundStyle(Ink.white)
                            .padding(.horizontal,13).padding(.vertical,7)
                            .background(Ink.bar,in:Capsule())
                    }.allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(reduced ? nil : .easeOut(duration:0.1),value:dest?.id == session.id && dest?.tab == tab)
    }
}

private struct PaneSurface:NSViewRepresentable {
    let session:Session
    let tabs:Tabs
    @Binding var hover:Bool
    final class Handle:NSView {
        weak var session:Session?
        weak var tabs:Tabs?
        var hover:Binding<Bool>?
        private var origin:NSPoint?
        private var moved = false
        private var tracking:NSTrackingArea?
        override var mouseDownCanMoveWindow:Bool { false }
        override func resetCursorRects() {
            addCursorRect(bounds,cursor:moved ? .closedHand : .openHand)
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect:.zero,options:[.activeInKeyWindow,.mouseEnteredAndExited,.inVisibleRect],owner:self)
            addTrackingArea(area)
            tracking = area
        }
        override func mouseEntered(with event:NSEvent) { hover?.wrappedValue = true }
        override func mouseExited(with event:NSEvent) { hover?.wrappedValue = false }
        override func mouseDown(with event:NSEvent) {
            origin = event.locationInWindow
            moved = false
        }
        override func mouseDragged(with event:NSEvent) {
            guard let origin,let session,let tabs,let window else { return }
            let point = event.locationInWindow
            guard moved || hypot(point.x-origin.x,point.y-origin.y) >= 4 else { return }
            if !moved { moved = true; window.invalidateCursorRects(for:self) }
            NSCursor.closedHand.set()
            tabs.paneMove.update(session,in:tabs,point:point,window:window)
        }
        override func mouseUp(with event:NSEvent) {
            defer { clear() }
            guard origin != nil,let session,let tabs,let window else { return }
            if !moved { tabs.selectTerminal(session); return }
            let previous = tabs.paneMove.destination
            tabs.paneMove.update(session,in:tabs,point:event.locationInWindow,window:window)
            if previous == tabs.paneMove.destination { tabs.paneMove.finish(session,in:tabs) }
        }
        override func cancelOperation(_ sender:Any?) { clear() }
        func clear() {
            if moved, tabs?.paneMove.source == session?.id { tabs?.paneMove.cancel() }
            origin = nil
            moved = false
            window?.invalidateCursorRects(for:self)
        }
    }
    func makeNSView(context:Context) -> Handle { Handle() }
    func updateNSView(_ view:Handle,context:Context) {
        view.session = session
        view.tabs = tabs
        view.hover = $hover
    }
    static func dismantleNSView(_ view:Handle,coordinator:()) { view.clear() }
}

struct PaneHandle:View {
    @ObservedObject var session:Session
    let location:String
    let text:Color
    let muted:Color
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hover = false
    var body:some View {
        let moving = tabs.paneMove.source == session.id
        let reveal = moving || hover
        HStack(spacing:6) {
            ZStack {
                Group {
                    if session.host != nil { Image(systemName:"lock") }
                    else if let job=session.displayedJob {
                        Image(systemName:job.symbol == "cup.and.saucer.fill" ? "cup.and.saucer" : job.symbol)
                            .symbolRenderingMode(.monochrome).font(.system(size:12,weight:.regular))
                            .transition(.opacity.combined(with:.scale(scale:reduced ? 1 : 0.85)))
                    }
                    else {
                        Path { p in
                            p.move(to:CGPoint(x:1,y:1));p.addLine(to:CGPoint(x:5.5,y:5))
                            p.addLine(to:CGPoint(x:1,y:9))
                            p.move(to:CGPoint(x:7,y:9));p.addLine(to:CGPoint(x:12,y:9))
                        }.stroke(style:StrokeStyle(lineWidth:1.35,lineCap:.round,lineJoin:.round))
                            .frame(width:13,height:10)
                    }
                }.animation(reduced ? nil : .easeOut(duration:0.14),value:session.displayedJob).opacity(reveal ? 0 : 1).scaleEffect(reveal && !reduced ? 0.62 : 1)
                Path { p in
                    for i in 0..<4 {
                        let transform = CGAffineTransform(translationX:6.5,y:6.5).rotated(by:CGFloat(i) * .pi/2)
                        p.move(to:CGPoint.zero.applying(transform))
                        p.addLine(to:CGPoint(x:0,y:-5.5).applying(transform))
                        p.move(to:CGPoint(x:-1.9,y:-3.7).applying(transform))
                        p.addLine(to:CGPoint(x:0,y:-5.6).applying(transform))
                        p.addLine(to:CGPoint(x:1.9,y:-3.7).applying(transform))
                    }
                }.stroke(style:StrokeStyle(lineWidth:1.35,lineCap:.round,lineJoin:.round))
                    .frame(width:13,height:13)
                    .opacity(reveal ? 1 : 0).scaleEffect(reveal || reduced ? 1 : 0.65)
                    .rotationEffect(.degrees(reveal || reduced ? 0 : -28))
            }.font(.system(size:12,weight:.semibold)).frame(width:14,height:16).foregroundStyle(text)
            Text(verbatim:session.processLabel).font(.system(size:13.5,weight:.medium)).foregroundStyle(text).layoutPriority(1)
            if location != session.title {
                Text(verbatim:location).foregroundStyle(muted)
                    .truncationMode(.middle).contentTransition(.opacity)
                    .animation(reduced ? nil : .easeOut(duration:0.12),value:location)
            }
        }.lineLimit(1).padding(.horizontal,7).frame(height:24)
            .background(Capsule().fill(text.opacity(moving ? 0.15 : (hover ? 0.085 : 0))))
            .animation(reduced ? nil : .snappy(duration:0.19),value:reveal)
            .overlay(PaneSurface(session:session,tabs:tabs,hover:$hover))
            .help(location+" · "+(tabs.partner(session) != nil ? "Drag onto the other pane to swap, or onto this tab to separate" : "Drag onto another single tab to split"))
            .accessibilityElement(children:.ignore)
            .accessibilityLabel(session.processLabel+" · "+location)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tabs.selectTerminal(session) }
    }
}
