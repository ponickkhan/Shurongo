import SwiftUI

// A small vector instrument on a recessed, machined surface. All animation
// lives in the tab strip. No timeline runs while the window is idle.
struct TerminalBadge:View {
    let symbol:String
    let active:Bool
    let grip:Bool
    let dragging:Bool
    @Environment(\.accessibilityReduceMotion) private var reduced
    private var tint:Color {
        switch symbol {
        case "studio.workspace": return Color(rgb:0xe4edff)
        case "Claude Code": return Color(rgb:0xffb895)
        case "Codex", "fish.fill": return Color(rgb:0xa8d7ff)
        case "dollarsign": return Color(rgb:0xffd39a)
        case "cup.and.saucer.fill": return Color(rgb:0xffcc85)
        case "network","arrow.up.arrow.down","lock": return Color(rgb:0x91cdff)
        case "cylinder.split.1x2","sparkles": return Color(rgb:0xccafff)
        case "shippingbox.fill","shippingbox": return Color(rgb:0x86d6fb)
        case "arrow.triangle.branch": return Color(rgb:0xffac8c)
        case "exclamationmark.triangle": return Color(rgb:0xffbc75)
        default: return Color(rgb:0x87ee97)
        }
    }
    private var tile:RoundedRectangle { RoundedRectangle(cornerRadius:6.5,style:.continuous) }
    private var stroke:LinearGradient {
        LinearGradient(colors:[.white.opacity(0.36),.white.opacity(0.10),.white.opacity(0.04)],
                       startPoint:.top,endPoint:.bottom)
    }
    private var keycap:some View {
        let stops = symbol == "studio.workspace"
            ? [Color(rgb:0x636fba),Color(rgb:0x394981),Color(rgb:0x222d59)]
            : [Color(rgb:0x414548),Color(rgb:0x2c2f32),Color(rgb:0x212326)]
        return tile.fill(LinearGradient(colors:stops,startPoint:.top,endPoint:.bottom))
            .overlay { tile.strokeBorder(stroke,lineWidth:0.65) }
            .background(tile.fill(Color(rgb:0x0b0e11)).padding(-0.7).offset(y:0.3))
            .shadow(color:.black.opacity(0.26),radius:0.8,y:0.8)
    }
    // The keycap itself forms the outer window of the sidebar's Studio
    // mark. At tab size a second window outline would crowd the chevrons.
    private var workspace:some View {
        ZStack(alignment:.leading) {
            RoundedRectangle(cornerRadius:1.4,style:.continuous)
                .fill(LinearGradient(colors:[Color(rgb:0xc2e9ff),Color(rgb:0x85baff)],
                                     startPoint:.top,endPoint:.bottom))
                .frame(width:3.3,height:11)
            Path { p in
                p.move(to:CGPoint(x:9.3,y:2.1))
                p.addLine(to:CGPoint(x:6.2,y:5.5))
                p.addLine(to:CGPoint(x:9.3,y:8.9))
                p.move(to:CGPoint(x:13.5,y:2.1))
                p.addLine(to:CGPoint(x:16.6,y:5.5))
                p.addLine(to:CGPoint(x:13.5,y:8.9))
            }.stroke(tint,style:StrokeStyle(lineWidth:1.75,lineCap:.round,lineJoin:.round))
        }.frame(width:17,height:11)
    }
    private var prompt:some View {
        ZStack(alignment:.bottomTrailing) {
            Path { p in
                p.move(to:CGPoint(x:0.8,y:0.8)); p.addLine(to:CGPoint(x:5.8,y:5))
                p.addLine(to:CGPoint(x:0.8,y:9.2))
            }.stroke(LinearGradient(colors:[Color(rgb:0xc4ffde),tint],startPoint:.top,endPoint:.bottom),
                     style:StrokeStyle(lineWidth:1.6,lineCap:.round,lineJoin:.round))
            Capsule().fill(tint).frame(width:5.8,height:1.6)
        }.frame(width:14,height:10)
    }
    private var coffee:some View {
        ZStack {
            Path { p in
                p.move(to:CGPoint(x:10.4,y:5.6))
                p.addCurve(to:CGPoint(x:9.9,y:9.1),control1:CGPoint(x:15.5,y:4.2),control2:CGPoint(x:14.1,y:9.2))
            }.stroke(tint,lineWidth:1.1)
            Path { p in
                p.move(to:CGPoint(x:1,y:5)); p.addLine(to:CGPoint(x:11.5,y:5))
                p.addCurve(to:CGPoint(x:8,y:11),control1:CGPoint(x:11.4,y:8),control2:CGPoint(x:10.4,y:10.2))
                p.addLine(to:CGPoint(x:4.5,y:11))
                p.addCurve(to:CGPoint(x:1,y:5),control1:CGPoint(x:2,y:10.2),control2:CGPoint(x:1,y:8))
            }.fill(LinearGradient(colors:[Color(rgb:0xffebbd),tint,Color(rgb:0xe39254)],
                                  startPoint:.topLeading,endPoint:.bottomTrailing))
            Path { p in
                p.move(to:CGPoint(x:1,y:12.7)); p.addLine(to:CGPoint(x:11.6,y:12.7))
                for x:CGFloat in [4.6,7.8] {
                    p.move(to:CGPoint(x:x,y:0))
                    p.addCurve(to:CGPoint(x:x,y:3),control1:CGPoint(x:x-1.4,y:1),control2:CGPoint(x:x+1,y:2))
                }
            }.stroke(Color(rgb:0xffdda7),style:StrokeStyle(lineWidth:1,lineCap:.round))
        }.frame(width:14,height:13)
    }
    @ViewBuilder private var glyph:some View {
        switch symbol {
        case "studio.workspace": workspace
        case "terminal": prompt
        case "Claude Code", "Codex": TerminalClientGlyph(kind:symbol, size:16, ink:tint)
        case "lock":
            ZStack(alignment:.bottom) {
                Path { p in
                    p.move(to:CGPoint(x:2,y:6))
                    p.addLine(to:CGPoint(x:2,y:4))
                    p.addCurve(to:CGPoint(x:10,y:4),control1:CGPoint(x:2,y:-0.7),control2:CGPoint(x:10,y:-0.7))
                    p.addLine(to:CGPoint(x:10,y:6))
                }.stroke(LinearGradient(colors:[.white,tint],startPoint:.topLeading,endPoint:.bottomTrailing),
                         style:StrokeStyle(lineWidth:1.45,lineCap:.round))
                RoundedRectangle(cornerRadius:2.2,style:.continuous)
                    .fill(LinearGradient(colors:[Color(rgb:0xc3eaff),tint,Color(rgb:0x61a2ea)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .frame(width:12,height:7.5)
                    .overlay(Capsule().fill(Color(rgb:0x1a344e)).frame(width:1.7,height:3.2))
            }.frame(width:12,height:13)
        case "cup.and.saucer.fill": coffee
        case "chevron.left.forwardslash.chevron.right":
            Path { p in
                p.move(to:CGPoint(x:4,y:1.5));p.addLine(to:CGPoint(x:0.5,y:5));p.addLine(to:CGPoint(x:4,y:8.5))
                p.move(to:CGPoint(x:11,y:1.5));p.addLine(to:CGPoint(x:14.5,y:5));p.addLine(to:CGPoint(x:11,y:8.5))
                p.move(to:CGPoint(x:6.25,y:10));p.addLine(to:CGPoint(x:8.75,y:0))
            }.stroke(tint,style:StrokeStyle(lineWidth:1.45,lineCap:.round,lineJoin:.round)).frame(width:15,height:10)
        default:
            Image(systemName:symbol).font(.system(size:12,weight:.medium)).symbolRenderingMode(.hierarchical)
                .foregroundStyle(tint)
        }
    }
    var body:some View {
        ZStack {
            keycap
                .overlay(tile.strokeBorder(tint.opacity(grip ? 0.44 : 0),lineWidth:0.75))
                .shadow(color:.black.opacity(dragging ? 0.24 : 0),radius:2,y:1.5)
            glyph.scaleEffect(0.86).id(symbol)
                .transition(reduced ? .identity : .scale(scale:0.84).combined(with:.opacity))
                .shadow(color:.black.opacity(0.38),radius:0.35,y:0.6)
                .opacity(grip ? 0 : 1)
                .offset(y:grip && !reduced ? -3 : 0)
                .scaleEffect(grip && !reduced ? 0.75 : 1)
            ForEach([-1,1],id:\.self) { direction in
                Path { path in
                    path.move(to:CGPoint(x:3.5,y:0.6))
                    path.addLine(to:CGPoint(x:0.5,y:4))
                    path.addLine(to:CGPoint(x:3.5,y:7.4))
                    path.move(to:CGPoint(x:0.7,y:4))
                    path.addLine(to:CGPoint(x:7.2,y:4))
                }.stroke(tint,style:StrokeStyle(lineWidth:1.4,lineCap:.round,lineJoin:.round))
                    .frame(width:7.5,height:8)
                    .scaleEffect(x:CGFloat(-direction),y:1)
                    .offset(x:CGFloat(direction)*(grip || reduced ? (dragging ? 4.5 : 3.6) : 1))
                    .opacity(grip ? 1 : 0)
            }
        }.frame(width:22,height:17)
            .opacity(active || grip ? 1 : 0.88)
            .offset(y:grip && !reduced ? -0.8 : 0)
            .scaleEffect(dragging && !reduced ? 1.055 : 1)
            .animation(reduced ? nil : .smooth(duration:0.17),value:grip)
            .animation(reduced ? nil : .snappy(duration:0.21,extraBounce:0.025),value:dragging)
            .animation(reduced ? nil : .smooth(duration:0.18),value:symbol)
            .accessibilityHidden(true)
    }
}
