import AppKit

@main struct Proof{
    @MainActor static func main() async {
        _=NSApplication.shared
        for (s,starts) in [("",[0]),("\n\n",[0,1,2]),("a\r\nb\rc",[0,3,5]),("🪴\n\nবাংলা\n",[0,3,4,10])] {
            let index=SourceLines(s)
            precondition(index.starts==starts,"line starts \(index.starts)")
            for (r,n) in starts.enumerated(){precondition(index.row(at:n)==r)}
        }
        let spaces=SourceLines("if x\n  y\n    🪴\n")
        precondition(spaces.step==2 && spaces.indents==[0,2,4,0])
        let tabs=SourceLines("a\n\tb\n\t\tc")
        precondition(tabs.step==4 && tabs.indents==[0,4,8])
        print("PASS Unicode, indentation, empty lines, CRLF and trailing newline")
        let win=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:240),styleMask:[.titled],backing:.buffered,defer:false)
        let pane=SourceEditorView.scrollableTextView()
        win.contentView=pane
        let text=pane.documentView as! SourceEditorView
        text.isRichText=false;text.font=NSFont.monospacedSystemFont(ofSize:14,weight:.regular)
        text.textContainerInset=NSSize(width:10,height:14)
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineSpacing=4
        text.defaultParagraphStyle=paragraph
        text.string="first\n"+String(repeating:"ভালো কোড ",count:12)+"\n\n🪴\n"+(1...200).map(String.init).joined(separator:"\n")
        pane.hasVerticalRuler=true
        let ruler=SourceGutter(scroll:pane,editor:text)
        pane.verticalRulerView=ruler;pane.rulersVisible=true
        win.layoutIfNeeded()
        let lm=text.layoutManager!
        lm.ensureLayout(for:text.textContainer!)
        precondition(ruler.lines.starts.count==204)
        let blank=ruler.baseline(row:2,manager:lm,font:text.font!)
        let next=ruler.baseline(row:3,manager:lm,font:text.font!)
        let regular=ruler.baseline(row:5,manager:lm,font:text.font!)-ruler.baseline(row:4,manager:lm,font:text.font!)
        precondition(abs(next-blank-regular)<0.1,"Blank line baseline drift")
        print("PASS matching blank and normal row spacing")
        let g=lm.glyphIndexForCharacter(at:ruler.lines.starts[2])
        precondition(lm.lineFragmentRect(forGlyphAt:g,effectiveRange:nil).minY>55)
        text.insertText("\n\n",replacementRange:NSRange(location:0,length:0));ruler.reload()
        precondition(ruler.lines.starts.count==206)
        text.scrollRangeToVisible(NSRange(location:(text.string as NSString).length,length:0))
        precondition(text.visibleRect.minY>100)
        let bitmap=ruler.bitmapImageRepForCachingDisplay(in:ruler.bounds)!
        ruler.cacheDisplay(in:ruler.bounds,to:bitmap)
        try! bitmap.representation(using:.png,properties:[:])!.write(to:Bundle.main.bundleURL.appendingPathComponent("gutter.png"))
        func clickLine(_ line:Int){
            let offset=ruler.lines.starts[line-1]
            let glyph=lm.glyphIndexForCharacter(at:offset)
            let y=lm.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil).midY+text.textContainerOrigin.y
            let location=NSPoint(x:ruler.ruleThickness-7,y:text.convert(NSPoint(x:0,y:y),to:nil).y)
            let event=NSEvent.mouseEvent(with:.leftMouseDown,location:location,modifierFlags:[],timestamp:0,windowNumber:win.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            ruler.mouseDown(with:event)
            precondition(text.selectedRange().location==offset && text.selectedRange().length==ruler.lines.starts[line]-offset,"Click selected wrong logical line")
        }
        text.focusColor=NSColor.systemBlue.withAlphaComponent(0.06)
        let last=(text.string as NSString).length
        text.setSelectedRange(NSRange(location:last,length:0))
        precondition((text.focusRect?.height ?? 0)>0)
        clickLine(204)
        precondition(text.focusRect==nil,"Do not paint over a selection")
        text.setSelectedRange(NSRange(location:ruler.lines.starts[1],length:0))
        precondition((text.focusRect?.height ?? 0)>0,"Empty row must have a focus line")
        text.focusColor=nil
        precondition(text.focusRect==nil)
        print("PASS line focus on empty and final rows, no overlay on selections")
        clickLine(204)
        text.scrollRangeToVisible(NSRange(location:0,length:0))
        ruler.cacheDisplay(in:ruler.bounds,to:bitmap)
        clickLine(4)
        print("PASS 206 logical lines, wrapped Bangla, insertions, scrolling and line selection")
        for (language,code,required) in [
            ("php","<?php function total(int $x) {return $x * 2;}",["delimiter","variable","function","type","operation"]),
            ("js","const f = x => x * 3",["function","number","operation"]),
            ("html","<a href='x'>🪴</a>",["property","string"]),
            ("css",".card { color: red; }",["function","property"]),
            ("py","from x import TestCase\nself.assertEqual(1,2)",["keyword","type","function"])
        ]{
            let tokens=await EditorGrammar.shared.paint(code,language)
            let colors=Set(tokens.map{$0.tone.rawValue})
            print(language,colors)
            precondition(Set(required).isSubset(of:colors),"syntax \(language)")
        }
    }
}
