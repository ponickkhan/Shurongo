import AppKit
import SwiftUI

private enum StudioAppearanceKey: EnvironmentKey {
    static let defaultValue: Binding<String> = .constant("")
}
extension EnvironmentValues {
    var studioAppearance: Binding<String> {
        get { self[StudioAppearanceKey.self] }
        set { self[StudioAppearanceKey.self]=newValue }
    }
}

struct SyntaxPanel: View {
    @Environment(\.studioAppearance) private var mode
    @Bindable private var prefs=SyntaxPreferences.shared

    private func preview(_ theme:SyntaxTheme) -> some View {
        let selected=prefs.style.theme==theme
        let style=SyntaxStyle(theme:theme,emphasis:prefs.style.emphasis)
        func token(_ text:String,_ tone:SourceSyntax.Tone)->Text {
            Text(verbatim:text).foregroundColor(tone.tint(style,palette:.current))
        }
        let sample=HStack(spacing:0) {
            token("let ",.keyword)
            token("id",.variable)
            token(" = ",.operation)
            token("tag",.function)
            token("(",.punctuation)
            token("\"v2\"",.string)
            token(")",.punctuation)
        }
        return Button{prefs.style.theme=theme}label:{
            HStack(spacing:9){
                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                    .foregroundStyle(selected ? blue:muted.opacity(0.55))
                Text(theme.rawValue).font(.system(size:13,weight:selected ? .semibold:.medium))
                Spacer(minLength:5)
                sample.font(mono(12)).lineLimit(1).fixedSize()
            }.padding(.horizontal,10).frame(height:36)
                .background(selected ? studioHighlight:paper,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(selected ? blue.opacity(0.55):edge,lineWidth:0.75))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(theme.rawValue)
            .accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack {
                Text("Syntax highlighting").font(.headline)
                Spacer()
                Button{prefs.style=SyntaxStyle()}label:{symbol("arrow.counterclockwise",12)}
                    .buttonStyle(.plain).foregroundStyle(muted).help("Reset syntax and line focus")
                    .accessibilityLabel("Reset syntax and line focus")
            }
            VStack(spacing:5){ForEach(SyntaxTheme.allCases,id:\.self){theme in preview(theme)}}
            VStack(spacing:3) {
                HStack{
                    Text("Color intensity")
                    Spacer()
                    Text(prefs.style.emphasis,format:.percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(muted)
                }
                Slider(value:$prefs.style.emphasis,in:0...1,step:0.05).accessibilityLabel("Syntax color intensity")
            }
            Toggle("Highlight current line",isOn:$prefs.style.lineFocus)
                .toggleStyle(.switch).controlSize(.small)
            if !mode.wrappedValue.isEmpty {
                Divider()
                HStack {
                    Text("App appearance")
                    Spacer()
                    Picker("App appearance",selection:mode){
                        ForEach(["Auto","Light","Dark"],id:\.self){ Text($0).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.small)
                }.help("Auto follows the light and dark themes selected in Shurongo")
            }
        }.font(.system(size:12.5)).padding(17).frame(width:316).foregroundStyle(ink)
    }
}

final class SourceEditorView: NSTextView {
    var activateEditor:(()->Void)?
    var symbolAction:((String,Bool)->Void)?
    private let history=UndoManager()
    override var undoManager:UndoManager?{history}
    override func becomeFirstResponder()->Bool {
        let accepted=super.becomeFirstResponder()
        if accepted {activateEditor?()}
        return accepted
    }
    private func identifier(at offset:Int)->String {
        let text=string as NSString
        let valid=CharacterSet.alphanumerics.union(CharacterSet(charactersIn:"_"))
        func part(_ i:Int)->Bool {
            guard i>=0,i<text.length,let c=Unicode.Scalar(text.character(at:i)) else{return false}
            return valid.contains(c)
        }
        var a=min(text.length,offset),b=a
        while part(a-1){a-=1}
        while part(b){b+=1}
        return text.substring(with:NSRange(location:a,length:b-a))
    }
    override func mouseDown(with event:NSEvent){
        activateEditor?()
        if event.modifierFlags.contains(.command),let symbolAction{
            let location=characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
            let word=identifier(at:location)
            if !word.isEmpty{symbolAction(word,event.modifierFlags.contains(.shift));return}
        }
        super.mouseDown(with:event)
    }
    @objc private func definition(){symbolAction?(identifier(at:selectedRange().location),false)}
    @objc private func references(){symbolAction?(identifier(at:selectedRange().location),true)}
    override func keyDown(with event:NSEvent){
        if event.keyCode==111,symbolAction != nil {
            if event.modifierFlags.contains(.shift){references()}else{definition()}
            return
        }
        super.keyDown(with:event)
    }
    override func menu(for event:NSEvent)->NSMenu? {
        let result=super.menu(for:event)
        guard let result,symbolAction != nil else{return result}
        let location=characterIndexForInsertion(at:convert(event.locationInWindow,from:nil))
        if !NSLocationInRange(location,selectedRange()){setSelectedRange(NSRange(location:location,length:0))}
        if identifier(at:location).isEmpty{return result}
        result.insertItem(.separator(),at:0)
        for (title,action) in [("Find References",#selector(references)),("Go to Definition",#selector(definition))] {
            result.insertItem(withTitle:title,action:action,keyEquivalent:"",at:0).target=self
        }
        return result
    }
    var focusColor: NSColor? { didSet { needsDisplay=true } }
    var focusRect: NSRect? {
        guard focusColor != nil,selectedRange().length==0,
              let layout=layoutManager,let container=textContainer,let length=textStorage?.length else{return nil}
        let cursor=selectedRange().location
        guard cursor<=length else{return nil}
        let row: NSRect
        if cursor==length && layout.extraLineFragmentTextContainer===container {
            row=layout.extraLineFragmentRect
        } else {
            guard length>0 else{return nil}
            let glyph=layout.glyphIndexForCharacter(at:min(cursor,length-1))
            row=layout.lineFragmentRect(forGlyphAt:glyph,effectiveRange:nil)
        }
        return NSRect(x:bounds.minX,y:row.minY+textContainerOrigin.y,width:bounds.width,height:row.height)
    }
    private func drawIndentation(_ rect:NSRect) {
        guard let map=(enclosingScrollView?.verticalRulerView as? SourceGutter)?.lines,
              let lm=layoutManager,let box=textContainer,let font,let length=textStorage?.length,length>0 else{return}
        let origin=textContainerOrigin
        let range=lm.glyphRange(forBoundingRect:rect.offsetBy(dx:-origin.x,dy:-origin.y),in:box)
        guard range.length>0 else{return}
        let chars=lm.characterRange(forGlyphRange:range,actualGlyphRange:nil)
        let cell=(" " as NSString).size(withAttributes:[.font:font]).width
        let scale=window?.backingScaleFactor ?? 1
        let left=origin.x+box.lineFragmentPadding
        NSColor(ink).withAlphaComponent(StudioPalette.current.light ? 0.18:0.22).setFill()
        for row in map.row(at:chars.location)...map.row(at:NSMaxRange(chars)) {
            let start=map.starts[row],depth=map.indents[row]
            guard depth>=map.step,start<length else{continue}
            let g=lm.glyphIndexForCharacter(at:start)
            let frame=lm.lineFragmentRect(forGlyphAt:g,effectiveRange:nil)
            // Stop at the first wrap. Continuations can start further left.
            for level in 0..<min(24,depth/map.step) {
                let x=left+CGFloat(level*map.step)*cell
                if x+cell>frame.maxX {break}
                NSRect(x:(x*scale).rounded()/scale,y:origin.y+frame.minY,width:1/scale,height:frame.height).intersection(rect).fill()
            }
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        if let rect=focusRect,rect.intersects(dirtyRect),let color=focusColor {
            color.setFill()
            NSBezierPath(roundedRect:rect.insetBy(dx:3,dy:0),xRadius:5,yRadius:5).fill()
        }
        drawIndentation(dirtyRect)
        super.draw(dirtyRect)
    }
}
