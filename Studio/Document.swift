import SwiftUI
import AppKit
import SwiftTerm
struct Editable:NSViewRepresentable{
    @Binding var text:String
    var readOnly=false
    var palette = StudioPalette.current
    var syntax = SyntaxPreferences.shared.style
    let language:String
    var hooks:EditorHooks?=nil
    var marks=[Int]()
    var marker:SwiftUI.Color=teal
    var jump:EditorJump?=nil
    @MainActor final class C:NSObject,NSTextViewDelegate{
        var draft:Binding<String>
        var hooks:EditorHooks?
        var lastJump:UUID?
        var markedRows=[Int]()
        var ready=false
        weak var view:NSTextView?
        @objc func rememberPosition(){
            guard ready,let view,let pane=view.enclosingScrollView else{return}
            let r=view.selectedRange()
            if r.location != NSNotFound {hooks?.remember(FilePosition(location:r.location,length:r.length,scroll:pane.contentView.bounds.minY))}
        }
        func restore(_ item:EditorJump?,initial:Bool){
            guard let view else{return}
            let offset=hooks?.position ?? FilePosition()
            if let item {
                guard lastJump != item.id else{return}
                lastJump=item.id
            } else if !initial{return}
            let length=view.string.utf16.count
            let start=min(length,max(0,item?.range.location ?? offset.location))
            let range=NSRange(location:start,length:min(length-start,max(0,item?.range.length ?? offset.length)))
            ready=false
            view.setSelectedRange(range)
            DispatchQueue.main.async{[weak self,weak view] in
                guard let self,let view,view.delegate===self else{return}
                if item != nil {view.scrollRangeToVisible(range);view.showFindIndicator(for:range)}
                else if offset.scroll>0 {view.scroll(NSPoint(x:0,y:offset.scroll))}
                self.ready=true;self.rememberPosition()
            }
        }
        func diff(_ rows:[Int],color:SwiftUI.Color,to t:NSTextView,force:Bool=false) {
            guard force || rows != markedRows,let manager=t.layoutManager else{return}
            markedRows=rows
            let text=t.string as NSString
            manager.removeTemporaryAttribute(.backgroundColor,forCharacterRange:NSRange(location:0,length:text.length))
            guard !rows.isEmpty else{return}
            let starts=SourceLines(t.string).starts
            for i in rows where i>0 && i<=starts.count {
                let start=starts[i-1],end=i<starts.count ? starts[i]:text.length
                if end>start {manager.addTemporaryAttribute(.backgroundColor,value:NSColor(color).withAlphaComponent(0.16),forCharacterRange:NSRange(location:start,length:end-start))}
            }
        }
        let language:String
        private var paint:Task<Void,Never>?
        private var palette: StudioPalette?
        private var syntax: SyntaxStyle?
        private var tokens = [SourceSyntax.Token]()

        func textViewDidChangeSelection(_ notification:Notification) {
            rememberPosition()
            guard let view=notification.object as? SourceEditorView,view.focusColor != nil else{return}
            view.setNeedsDisplay(view.visibleRect)
        }
        func applyPalette(_ next: StudioPalette, syntax style: SyntaxStyle, to t: NSTextView) {
            guard palette != next || syntax != style else { return }
            let recolor=palette != next || syntax?.theme != style.theme || syntax?.emphasis != style.emphasis
            if recolor {
                if palette != next {t.textColor = NSColor(SwiftUI.Color(next.text))}
                let accent=NSColor(SourceSyntax.Tone.function.tint(style,palette:next))
                t.insertionPointColor = accent
                t.selectedTextAttributes=[.backgroundColor:accent.withAlphaComponent(next.light ? 0.16:0.29)]
                t.enclosingScrollView?.verticalRulerView?.needsDisplay = true
            }
            palette=next
            syntax=style
            (t as? SourceEditorView)?.focusColor = style.lineFocus && t.isEditable
                ? NSColor(SourceSyntax.Tone.function.tint(style,palette:next)).withAlphaComponent(next.light ? 0.052:0.08) : nil
            if recolor {repaint(t)}
        }

        // Theme switches reuse the parsed ranges. Never replace the document or its undo stack.
        private func repaint(_ t: NSTextView) {
            guard let layout=t.layoutManager, !t.hasMarkedText() else { return }
            let length = t.textStorage?.length ?? 0
            let colors = Dictionary(uniqueKeysWithValues:SourceSyntax.Tone.allCases.map{($0,NSColor($0.color))})
            for key in [NSAttributedString.Key.foregroundColor,.strokeWidth,.obliqueness] {
                layout.removeTemporaryAttribute(key,forCharacterRange:NSRange(location:0,length:length))
            }
            for token in tokens where NSMaxRange(token.range) <= length {
                if let color = colors[token.tone] {
                    layout.addTemporaryAttribute(.foregroundColor,value:color,forCharacterRange:token.range)
                    // Optical emphasis without changing glyph widths or undo state.
                    if token.tone == .keyword || token.tone == .function {
                        layout.addTemporaryAttribute(.strokeWidth,value:-0.65,forCharacterRange:token.range)
                    } else if token.tone == .comment {
                        layout.addTemporaryAttribute(.obliqueness,value:0.12,forCharacterRange:token.range)
                    }
                }
            }
            t.needsDisplay = true
        }
        init(_ draft:Binding<String>,language:String){self.draft=draft;self.language=language}
        func textDidChange(_ e:Notification){
            guard let t=e.object as? NSTextView else{return}
            (t.enclosingScrollView?.verticalRulerView as? SourceGutter)?.reload()
            draft.wrappedValue=t.string
            highlight(t,typing:true)
        }
        func highlight(_ t:NSTextView,typing:Bool=false){
            paint?.cancel()
            tokens.removeAll()
            guard !t.hasMarkedText() else{return}
            let source=t.string,language=self.language
            paint=Task{[weak t, weak self] in
                if typing{try? await Task.sleep(for:.milliseconds(42))}
                guard !Task.isCancelled else{return}
                let work=Task.detached(priority:.userInitiated){
                    source.utf8.count<=65536 ? await EditorGrammar.shared.paint(source,language):[]
                }
                let tokens=await withTaskCancellationHandler(operation:{await work.value},onCancel:{work.cancel()})
                guard !Task.isCancelled,let t,let self,!t.hasMarkedText(),t.string.utf8.elementsEqual(source.utf8) else{return}
                self.tokens = tokens
                self.repaint(t)
            }
        }
        func stop(){paint?.cancel();NotificationCenter.default.removeObserver(self)}
    }
    func makeCoordinator()->C{C($text,language:language)}
    func makeNSView(context:Context)->NSScrollView{
        let pane=SourceEditorView.scrollableTextView()
        let t=pane.documentView as! NSTextView
        t.identifier=NSUserInterfaceItemIdentifier("studio.source.editor")
        t.isEditable = !readOnly
        t.isRichText=false;t.allowsUndo=true;t.isAutomaticQuoteSubstitutionEnabled=false;t.isAutomaticDashSubstitutionEnabled=false;t.isAutomaticTextReplacementEnabled=false;t.isContinuousSpellCheckingEnabled=false
        t.font=NSFont.monospacedSystemFont(ofSize:14,weight:.regular)
        t.drawsBackground=false;pane.drawsBackground=false
        t.textContainerInset=NSSize(width:9,height:15)
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineSpacing=5
        let cell=(" " as NSString).size(withAttributes:[.font:t.font!]).width
        paragraph.tabStops=[]
        paragraph.defaultTabInterval=4*cell
        paragraph.headIndent=4*cell
        t.defaultParagraphStyle=paragraph
        t.string=text;t.setSelectedRange(NSRange(location:0,length:0));t.delegate=context.coordinator;t.usesFindBar=true
        pane.hasVerticalRuler=true;pane.hasHorizontalRuler=false
        pane.verticalRulerView=SourceGutter(scroll:pane,editor:t)
        pane.rulersVisible=true
        let c=context.coordinator
        c.view=t;c.hooks=hooks
        (t as? SourceEditorView)?.activateEditor={ [weak c] in c?.hooks?.activate() }
        (t as? SourceEditorView)?.symbolAction={ [weak c] word,refs in c?.hooks?.navigate(word,refs) }
        NotificationCenter.default.addObserver(c,selector:#selector(C.rememberPosition),name:NSView.boundsDidChangeNotification,object:pane.contentView)
        c.restore(jump,initial:true)
        context.coordinator.applyPalette(palette,syntax:syntax,to:t)
        context.coordinator.highlight(t)
        return pane
    }
    func updateNSView(_ v:NSScrollView,context:Context){
        let t=v.documentView as! NSTextView
        context.coordinator.draft=$text
        context.coordinator.hooks=hooks
        let changed = !t.hasMarkedText() && !t.string.utf8.elementsEqual(text.utf8)
        context.coordinator.applyPalette(palette,syntax:syntax,to:t)
        if changed{
            let selection=t.selectedRange()
            t.string=text;t.undoManager?.removeAllActions()
            t.setSelectedRange(NSRange(location:min(selection.location,text.utf16.count),length:0))
            (v.verticalRulerView as? SourceGutter)?.reload()
            context.coordinator.highlight(t)
        }
        context.coordinator.diff(marks,color:marker,to:t,force:changed)
        context.coordinator.restore(jump,initial:false)
    }
    static func dismantleNSView(_ v:NSScrollView,coordinator:C){
        coordinator.stop()
        (v.documentView as? NSTextView)?.delegate=nil
    }
}
struct TermSurface:NSViewRepresentable{
    let v:SafeTerm
    var palette = StudioPalette.current
    func makeNSView(context:Context)->SafeTerm{v.applyTerminalPreferences();v.applyPalette(palette);return v}
    func updateNSView(_ ns:SafeTerm,context:Context){ns.applyPalette(palette)}
}
struct CodeView:View {
    let rows:[Line]
    let language:String
    var body:some View{
        GeometryReader{geo in
            ScrollView([.horizontal,.vertical]){
                LazyVStack(alignment:.leading,spacing:0){
                    ForEach(rows.indices,id:\.self){i in
                        let line=rows[i]
                        let tint=line.sign=="+" ? teal:coral
                        HStack(spacing:0){
                            Text(line.old.map(String.init) ?? "").frame(width:35,alignment:.trailing)
                            Text(line.new.map(String.init) ?? "").frame(width:35,alignment:.trailing)
                            Text(line.sign).foregroundStyle(tint).frame(width:38)
                            Text(SourceSyntax.formatted(line.text,language)).font(mono(13.5)).foregroundStyle(ink).fixedSize().textSelection(.enabled).padding(.trailing,18)
                        }.font(mono(11)).foregroundStyle(muted).frame(height:23).frame(minWidth:geo.size.width,alignment:.leading)
                        .background(line.sign.isEmpty ? SwiftUI.Color.clear:tint.opacity(0.098))
                        .overlay(alignment:.leading){if !line.sign.isEmpty{Rectangle().fill(tint.opacity(0.65)).frame(width:2)}}
                    }
                }.padding(.vertical,12).frame(minHeight:geo.size.height,alignment:.topLeading)
            }.defaultScrollAnchor(.topLeading)
        }
    }
}
