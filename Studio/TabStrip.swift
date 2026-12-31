import AppKit
import SwiftUI

struct StudioTabMove: Equatable {
    var from, to: Int
    var distance: CGFloat
    func shift(_ index: Int, stride: CGFloat) -> CGFloat {
        if index == from { return distance }
        if from < index && index <= to { return -stride }
        if to <= index && index < from { return stride }
        return 0
    }
}

// The visual tabs move underneath a stationary target. AppKit owns the
// complete press, even when the pointer leaves the chip or crosses a sibling.
struct StudioTabSurface: NSViewRepresentable {
    let ids: [String]
    let stride: CGFloat
    let pinned: Int
    let titlebar: Bool
    @Binding var drag: StudioTabMove?
    let select: (Int, Int) -> Void
    let reorder: (Int, Int) -> Void

    final class Target: NSView {
        var row: StudioTabSurface?
        private var press: (index:Int, origin:CGPoint)?
        private var moving = false
        private weak var reserved: NSWindow?
        private var tracking: NSTrackingArea?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        private func reserve() {
            guard row?.titlebar == true, let window, window.isMovable else { return }
            reserved=window
            window.isMovable=false
        }
        private func releaseWindow() { reserved?.isMovable=true; reserved=nil }
        func sync() {
            guard press == nil else { return }
            if let window, !isHiddenOrHasHiddenAncestor,
               visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream,from:nil)) { reserve() }
            else { releaseWindow() }
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if tracking == nil {
                let area=NSTrackingArea(rect:.zero,options:[.activeAlways,.inVisibleRect,.mouseEnteredAndExited,.enabledDuringMouseDrag],owner:self)
                addTrackingArea(area);tracking=area
            }
            sync()
        }
        override func mouseEntered(with event:NSEvent) { reserve() }
        override func mouseExited(with event:NSEvent) { if press == nil { releaseWindow() } }
        private func slot(_ point:CGPoint) -> Int? {
            guard let row, row.stride > 0, bounds.contains(point) else { return nil }
            let index=Int(point.x/row.stride)
            guard row.ids.indices.contains(index) else { return nil }
            let trailing=CGFloat(index+1)*row.stride-point.x
            let closable = !row.titlebar || (index >= row.pinned && row.ids.count > 1)
            if closable && trailing <= (row.titlebar ? 33 : 24) { return nil }
            return index
        }
        override func hitTest(_ point:NSPoint) -> NSView? {
            if let e=NSApp.currentEvent, e.type == .rightMouseDown || e.modifierFlags.contains(.control) { return nil }
            guard slot(convert(point,from:superview)) != nil else { return nil }
            return super.hitTest(point)
        }
        override func mouseDown(with event:NSEvent) {
            let origin=convert(event.locationInWindow,from:nil)
            guard let index=slot(origin),let window else { return }
            press=(index,origin); reserve()
            NotificationCenter.default.addObserver(self,selector:#selector(interrupted),name:NSWindow.didResignKeyNotification,object:window)
        }
        private func move(_ event:NSEvent) -> StudioTabMove? {
            guard let row,let press else {return nil}
            let i=press.index, step=row.stride
            let lower=i < row.pinned ? 0 : row.pinned
            let upper=(i < row.pinned ? row.pinned : row.ids.count)-1
            guard lower < upper else {return nil}
            let dx=convert(event.locationInWindow,from:nil).x-press.origin.x
            let steps=TabReorder.steps(grab:press.origin.x-CGFloat(i)*step,distance:dx,stride:step)
            return StudioTabMove(from:i,to:max(lower,min(upper,i+steps)),
                                 distance:max(CGFloat(lower-i)*step,min(CGFloat(upper-i)*step,dx)))
        }
        override func mouseDragged(with event:NSEvent) {
            guard let row,let press, moving || abs(convert(event.locationInWindow,from:nil).x-press.origin.x)>=4 else {return}
            moving=true
            autoscroll(with:event)
            guard let pending=move(event) else {return}
            NSCursor.closedHand.set()
            row.drag=pending
        }
        override func mouseUp(with event:NSEvent) {
            guard let row,let press else {return}
            let pending=move(event)
            let click = !moving && slot(convert(event.locationInWindow,from:nil)) == press.index
            clear()
            if let pending, pending.to != pending.from { row.reorder(pending.from,pending.to) }
            else if click { row.select(press.index,event.clickCount) }
        }
        @objc private func interrupted() { clear();releaseWindow() }
        override func cancelOperation(_ sender:Any?) { clear() }
        override func viewWillMove(toWindow next:NSWindow?) {
            if next !== window { interrupted() }
            super.viewWillMove(toWindow:next)
        }
        func clear() {
            guard press != nil else {return}
            NotificationCenter.default.removeObserver(self,name:NSWindow.didResignKeyNotification,object:window)
            press=nil
            if moving { row?.drag=nil; moving=false; NSCursor.arrow.set() }
            sync()
        }
        func detach() { interrupted();row=nil }
    }
    func makeNSView(context:Context) -> Target { Target() }
    func updateNSView(_ view:Target,context:Context) {
        if let old=view.row,old.ids != ids || old.pinned != pinned || old.stride != stride { view.clear() }
        view.row=self
        view.identifier=NSUserInterfaceItemIdentifier(titlebar ? "studio.session.tabs":"studio.shell.tabs")
        view.sync()
    }
    static func dismantleNSView(_ view:Target,coordinator:()) { view.detach() }
}

struct StudioTabStrip<Label:View>: View {
    let ids: [String]
    let current: String?
    let stride: CGFloat
    var pinned = 0
    var titlebar = false
    let select: (Int, Int) -> Void
    let reorder: (Int, Int) -> Void
    @ViewBuilder var label: (Int, Bool) -> Label
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var drag: StudioTabMove?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal,showsIndicators:false) {
                ZStack(alignment:.leading) {
                    ForEach(Array(ids.enumerated()), id:\.element) { i,id in
                        let moving=drag?.from==i
                        let position=CGFloat(i)*stride+(drag?.shift(i,stride:stride) ?? 0)
                        label(i,moving)
                            .frame(width:stride-2)
                            .offset(x:position)
                            .zIndex(moving ? 2:0)
                            .animation(moving || reduced ? nil:.smooth(duration:0.18),value:position)
                            .id(id)
                    }
                }
                .frame(width:CGFloat(ids.count)*stride,height:titlebar ? 42:36,alignment:.leading)
                .background {
                    if !ids.isEmpty {
                        if titlebar { TerminalTabTrack() }
                        else {
                            let track=RoundedRectangle(cornerRadius:12,style:.continuous)
                            track.fill(ink.opacity(StudioPalette.current.light ? 0.065:0.06))
                                .overlay(track.strokeBorder(ink.opacity(0.045),lineWidth:0.6))
                                .frame(height:34)
                        }
                    }
                }
                .animation(reduced || drag != nil ? nil:.smooth(duration:0.18),value:current)
                .overlay {
                    StudioTabSurface(ids:ids,stride:stride,pinned:pinned,titlebar:titlebar,drag:$drag,
                                     select:select,reorder:reorder).accessibilityHidden(true)
                }
            }
            .onChange(of:current,initial:true){ _,id in if let id { reader.scrollTo(id,anchor:.center) } }
            .onChange(of:ids){ _,_ in if let current {reader.scrollTo(current)} }
        }
        .frame(height:titlebar ? 42:36)
    }
}
