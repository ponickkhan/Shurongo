import SwiftUI

// Compiled into both the main workspace and Studio. Each reads its host palette.
struct TerminalTabColors {
    let light, carbon: Bool
    let text, panel, subtle, highlight: Color
}

struct TerminalTabTrack: View {
    var height: CGFloat = 34
    var body: some View {
        let colors = TerminalTabColors.current
        Capsule().fill(colors.carbon ? Color(rgb:0x1e2022)
                       : colors.light ? colors.text.opacity(0.06) : colors.subtle)
            .frame(height:height)
    }
}

// Shared selection surface for the tab track, sidebar and tunnel details.
struct WorkspaceSelection:View {
    var radius:CGFloat = 16
    var lifted = false
    @Environment(\.colorSchemeContrast) private var contrast
    var body:some View {
        let shape = RoundedRectangle(cornerRadius:radius,style:.continuous)
        let colors = TerminalTabColors.current
        let light = colors.light
        let fill = light ? colors.panel : colors.carbon ? Color(rgb:0x2b2f32) : colors.highlight
        shape.fill(fill)
            .overlay(shape.strokeBorder(colors.text.opacity(contrast == .increased ? 0.5 : lifted ? 0.28 : 0.12),lineWidth:0.75))
            .shadow(color:.black.opacity(lifted ? 0.24 : light ? 0.08 : 0.13),radius:lifted ? 4 : 1,y:lifted ? 2 : 1)
    }
}

struct TerminalClientGlyph: View {
    let kind: String
    var size: CGFloat = 22
    let ink: Color
    var body: some View {
        Group {
            switch kind {
            case "Claude Code":
                Canvas { context, bounds in
                    let radius = bounds.width / 2
                    context.translateBy(x:radius,y:radius)
                    for i in 0..<12 {
                        let length = radius * (i.isMultiple(of:3) ? 1.0 : 0.91)
                        let rect = CGRect(x:-radius*0.105,y:-length,width:radius*0.21,height:length+0.1)
                        context.fill(Path(roundedRect:rect,cornerRadius:radius*0.055),with:.color(ink))
                        context.rotate(by:.degrees(30))
                    }
                }
            default:
                Canvas { context, bounds in
                    let unit = bounds.width / 24
                    context.scaleBy(x:unit,y:unit)
                    var shell = Path()
                    shell.move(to:CGPoint(x:7,y:19.5))
                    shell.addCurve(to:CGPoint(x:6.3,y:7.2),control1:CGPoint(x:-0.1,y:19.4),control2:CGPoint(x:-0.6,y:9.4))
                    shell.addCurve(to:CGPoint(x:20.1,y:9.5),control1:CGPoint(x:9.4,y:0.1),control2:CGPoint(x:19.0,y:2.4))
                    shell.addCurve(to:CGPoint(x:17.5,y:19.5),control1:CGPoint(x:25,y:12.4),control2:CGPoint(x:23.1,y:19.6))
                    shell.closeSubpath()
                    context.stroke(shell,with:.color(ink),style:StrokeStyle(lineWidth:1.95,lineJoin:.round))
                    var prompt = Path()
                    prompt.move(to:CGPoint(x:7.8,y:10.3))
                    prompt.addLine(to:CGPoint(x:10.1,y:12.6))
                    prompt.addLine(to:CGPoint(x:7.8,y:14.9))
                    prompt.move(to:CGPoint(x:12.6,y:14.9))
                    prompt.addLine(to:CGPoint(x:16.2,y:14.9))
                    context.stroke(prompt,with:.color(ink),style:StrokeStyle(lineWidth:1.85,lineCap:.round,lineJoin:.round))
                }
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

// Start from the pointer's position inside the original slot. Crossing an edge
// counts even for a short drag by the icon. A centered grab also moves when
// the tab itself has travelled halfway, whichever happens first.
enum TabReorder {
    static func steps(grab:CGFloat, distance:CGFloat, stride:CGFloat) -> Int {
        guard stride > 0, abs(distance) >= 8 else { return 0 }
        let x = max(0,min(grab,stride))
        let edge = distance < 0 ? x : stride - x
        let first = min(stride / 2,edge)
        guard abs(distance) >= first else { return 0 }
        let count = 1 + Int((abs(distance) - first) / stride)
        return distance < 0 ? -count : count
    }
}
