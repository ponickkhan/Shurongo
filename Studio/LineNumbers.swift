import AppKit
import SwiftUI

/// TextKit works in UTF-16. Count logical lines, then ask the layout manager
/// for the actual baseline of each visible first fragment, including blank rows.
struct SourceLines {
    let starts:[Int]
    let indents:[Int]
    let step:Int
    init(_ string:String){
        let text=string as NSString
        var offsets=[0],position=0
        while position<text.length{
            var end=0,bodyEnd=0
            text.getLineStart(nil,end:&end,contentsEnd:&bodyEnd,for:NSRange(location:position,length:0))
            if end>bodyEnd{offsets.append(end)}
            position=end
        }
        starts=offsets
        // Cache indentation with the line map. Ignore comments aligned one
        // space in and prefer two-space blocks when the file uses both.
        var depths=[Int]()
        for start in offsets {
            var pos=start,depth=0
            while pos<text.length {
                let c=text.character(at:pos)
                if c==32 {depth+=1}
                else if c==9 {depth+=4-depth%4}
                else {break}
                pos+=1
            }
            depths.append(depth)
        }
        indents=depths
        step=depths.contains(2) ? 2:4
    }
    func row(at offset:Int)->Int{
        var lo=0,hi=starts.count
        while lo<hi {
            let mid=(lo+hi)/2
            if starts[mid]<=offset{lo=mid+1}else{hi=mid}
        }
        return max(0,lo-1)
    }
}

final class SourceGutter:NSRulerView{
    private weak var editor:NSTextView?
    private(set) var lines=SourceLines("")
    private var labels=[(CGFloat,Int)]()
    private let face=NSFont.monospacedSystemFont(ofSize:11.5,weight:.regular)
    override var isFlipped:Bool{true}
    init(scroll:NSScrollView,editor:NSTextView){
        self.editor=editor
        super.init(scrollView:scroll,orientation:.verticalRuler)
        clipsToBounds=true
        clientView=editor
        identifier=NSUserInterfaceItemIdentifier("studio.source.lines")
        setAccessibilityLabel("Line numbers")
        scroll.contentView.postsBoundsChangedNotifications=true
        NotificationCenter.default.addObserver(self,selector:#selector(invalidate),name:NSView.boundsDidChangeNotification,object:scroll.contentView)
        NotificationCenter.default.addObserver(self,selector:#selector(invalidate),name:NSTextView.didChangeSelectionNotification,object:editor)
        NotificationCenter.default.addObserver(self,selector:#selector(invalidate),name:NSView.frameDidChangeNotification,object:editor)
        reload()
    }
    required init(coder:NSCoder){fatalError("Use init(scroll:editor:)")}
    @objc private func invalidate(){needsDisplay=true}
    func reload(){
        lines=SourceLines(editor?.string ?? "")
        let width=CGFloat(29+8*max(2,String(lines.starts.count).count))
        if width != ruleThickness{ruleThickness=width}
        needsDisplay=true
    }
    // A newline by itself has a control glyph at the bottom of its line
    // fragment. Use the normal text baseline for that empty row instead.
    func baseline(row:Int,manager m:NSLayoutManager,font:NSFont)->CGFloat{
        let offset=lines.starts[row]
        guard let storage=m.textStorage,offset<storage.length else{
            return m.extraLineFragmentRect.minY+m.defaultBaselineOffset(for:font)
        }
        let glyph=m.glyphIndexForCharacter(at:offset)
        let fragment=m.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
        let first=(storage.string as NSString).character(at:offset)
        switch first{
        case 10,13,0x2028,0x2029,0x85:
            return fragment.minY+m.defaultBaselineOffset(for:font)
        default:
            return fragment.minY+m.location(forGlyphAt:glyph).y
        }
    }
    override func draw(_ dirtyRect:NSRect){
        NSColor(paper).setFill();bounds.intersection(dirtyRect).fill()
        guard let t=editor,let m=t.layoutManager,let box=t.textContainer,let font=t.font else{return}
        let origin=t.textContainerOrigin
        let rect=t.visibleRect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs=m.glyphRange(forBoundingRect:rect,in:box)
        let first=m.characterRange(forGlyphRange:glyphs,actualGlyphRange:nil).location
        let active=lines.row(at:t.selectedRange().location)
        let length=(t.string as NSString).length
        labels.removeAll(keepingCapacity:true)
        for row in lines.row(at:first)..<lines.starts.count{
            let offset=lines.starts[row]
            guard offset<=length else{break}
            let y=baseline(row:row,manager:m,font:font)
            let top=convert(NSPoint(x:0,y:y+origin.y),from:t).y-face.ascender
            if top>bounds.maxY{break}
            if top+face.ascender<0{continue}
            let number=String(row+1) as NSString
            let focused=row==active && t.isEditable
            let attrs:[NSAttributedString.Key:Any]=[
                .font:focused ? NSFont.monospacedSystemFont(ofSize:11.5,weight:.semibold):face,
                .foregroundColor:focused ? NSColor(SourceSyntax.Tone.function.color):NSColor(muted).withAlphaComponent(0.88)]
            let x=ruleThickness-7-number.size(withAttributes:attrs).width
            number.draw(at:NSPoint(x:x,y:top.rounded()),withAttributes:attrs)
            labels.append((top,row))
        }
    }
    override func mouseDown(with event:NSEvent){
        let y=convert(event.locationInWindow,from:nil).y
        guard let t=editor,let row=labels.first(where:{y >= $0.0-3 && y < $0.0+17})?.1,row<lines.starts.count else{return}
        let start=lines.starts[row],end=row+1<lines.starts.count ? lines.starts[row+1]:(t.string as NSString).length
        window?.makeFirstResponder(t)
        t.setSelectedRange(NSRange(location:start,length:end-start))
    }
}
