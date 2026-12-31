import SwiftUI
import AppKit

@main struct Rules {
    @MainActor static func main() {
        precondition(TabReorder.steps(grab:65,distance:-100,stride:245) == -1)
        precondition(TabReorder.steps(grab:65,distance:-64,stride:245) == 0)
        precondition(TabReorder.steps(grab:210,distance:36,stride:245) == 1)
        precondition(TabReorder.steps(grab:210,distance:281,stride:245) == 2)
        precondition(TabReorder.steps(grab:4,distance:-6,stride:245) == 0)
        precondition(TabReorder.steps(grab:30,distance:123,stride:245) == 1)
        precondition(TabReorder.steps(grab:30,distance:-276,stride:245) == -2)
        for width:CGFloat in [94,120,156,245] {
            for start in 0..<6 {
                for end in 0..<6 {
                    let distance=CGFloat(end-start)*width
                    let delta=TabReorder.steps(grab:width*0.45,distance:distance,stride:width)
                    precondition(delta==end-start)
                    let drag=StudioTabMove(from:start,to:start+delta,distance:distance)
                    let slots=Set((0..<6).map{CGFloat($0)*width+drag.shift($0,stride:width)})
                    precondition(slots==Set((0..<6).map{CGFloat($0)*width}))
                }
            }
        }
        precondition(ShellProfile.resolve("untrusted") == .zsh)
        precondition(ShellProfile.resolve("bash") == .bash)
        print("PASS 144 placements plus terminal edge thresholds and fallback")
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:600,height:42),styleMask:[.titled],backing:.buffered,defer:false)
        let target=StudioTabSurface.Target(frame:window.contentView!.bounds)
        window.contentView!.addSubview(target)
        var shifts=[Int]()
        var clicks=[Int]()
        var drag: StudioTabMove?
        let state=Binding<StudioTabMove?>(get:{drag},set:{drag=$0})
        target.row=StudioTabSurface(ids:["pin","left","middle","right"],stride:150,pinned:1,titlebar:true,drag:state,
            select:{ _,count in clicks.append(count) },reorder:{ from,to in shifts.append(to-from) })
        func event(_ kind:NSEvent.EventType,_ x:CGFloat,clicks:Int=1) -> NSEvent {
            NSEvent.mouseEvent(with:kind,location:CGPoint(x:x,y:20),modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,
                               windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:clicks,pressure:1)!
        }
        precondition(target.hitTest(NSPoint(x:287,y:20)) == nil,"leave the close button clickable")
        target.mouseDown(with:event(.leftMouseDown,20))
        precondition(!window.isMovable)
        target.mouseDragged(with:event(.leftMouseDragged,330))
        target.mouseUp(with:event(.leftMouseUp,330))
        precondition(shifts.isEmpty,"pinned tab stays in its group")
        target.mouseDown(with:event(.leftMouseDown,470))
        target.mouseDragged(with:event(.leftMouseDragged,20))
        precondition(drag?.to==1)
        target.mouseUp(with:event(.leftMouseUp,20))
        precondition(shifts==[-2] && drag==nil)
        target.mouseDown(with:event(.leftMouseDown,333))
        target.mouseDragged(with:event(.leftMouseDragged,481))
        target.cancelOperation(nil)
        target.mouseUp(with:event(.leftMouseUp,481))
        precondition(shifts==[-2] && drag==nil)
        target.mouseDown(with:event(.leftMouseDown,185))
        target.mouseUp(with:event(.leftMouseUp,185,clicks:2))
        precondition(clicks==[2])
        target.detach()
        precondition(window.isMovable)
        print("PASS close button, pin boundary, cancellation, double-click, window movement restored")
    }
}
