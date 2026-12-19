#if OLONGHON_WORKSPACE
import SwiftUI

// Keep the same client symbols in tabs, settings, history and the access bar.
struct ClientMark: View {
    let kind: InvestigationClient.Kind
    var size: CGFloat = 22
    var body: some View {
        let light = Appearance.shared.theme.isLight
        Group {
            switch kind {
            case .claude:
                Canvas { context, bounds in
                    let radius = bounds.width / 2
                    context.translateBy(x:radius,y:radius)
                    let ink = light ? Color(red:0.79,green:0.30,blue:0.14) : Color(red:1,green:0.59,blue:0.40)
                    for i in 0..<12 {
                        let length = radius * (i.isMultiple(of:3) ? 1.0 : 0.91)
                        let rect = CGRect(x:-radius*0.105,y:-length,width:radius*0.21,height:length+0.1)
                        context.fill(Path(roundedRect:rect,cornerRadius:radius*0.055),with:.color(ink))
                        context.rotate(by:.degrees(30))
                    }
                }
            case .codex:
                Canvas { context, bounds in
                    let unit = bounds.width / 24
                    context.scaleBy(x:unit,y:unit)
                    let tint = light ? Color(red:0.10,green:0.35,blue:0.76) : Color(red:0.44,green:0.74,blue:1)
                    var shell = Path()
                    shell.move(to:CGPoint(x:7,y:19.5))
                    shell.addCurve(to:CGPoint(x:6.3,y:7.2),control1:CGPoint(x:-0.1,y:19.4),control2:CGPoint(x:-0.6,y:9.4))
                    shell.addCurve(to:CGPoint(x:20.1,y:9.5),control1:CGPoint(x:9.4,y:0.1),control2:CGPoint(x:19.0,y:2.4))
                    shell.addCurve(to:CGPoint(x:17.5,y:19.5),control1:CGPoint(x:25,y:12.4),control2:CGPoint(x:23.1,y:19.6))
                    shell.closeSubpath()
                    context.stroke(shell,with:.color(tint),style:StrokeStyle(lineWidth:1.95,lineJoin:.round))
                    var prompt = Path()
                    prompt.move(to:CGPoint(x:7.8,y:10.3))
                    prompt.addLine(to:CGPoint(x:10.1,y:12.6))
                    prompt.addLine(to:CGPoint(x:7.8,y:14.9))
                    prompt.move(to:CGPoint(x:12.6,y:14.9))
                    prompt.addLine(to:CGPoint(x:16.2,y:14.9))
                    context.stroke(prompt,with:.color(tint),style:StrokeStyle(lineWidth:1.85,lineCap:.round,lineJoin:.round))
                }
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}

struct AgentButtonStyle: ButtonStyle {
    var quiet = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:7,style:.continuous)
        let over = enabled && hovered
        return configuration.label
            .font(.system(size:13,weight:.medium))
            .foregroundStyle(quiet && !over ? Ink.quiet : Ink.white)
            .padding(.horizontal,quiet ? 7 : 12).frame(minHeight:31)
            .background(configuration.isPressed ? Ink.highlight : over ? Ink.subtle : quiet ? Color.clear : Ink.panel,in:shape)
            .overlay(shape.strokeBorder(quiet ? Color.clear : Ink.white.opacity(over ? 0.26 : 0.14)))
            .contentShape(shape).opacity(enabled ? 1 : 0.52)
            .onHover { hovered = $0 }
    }
}

struct AgentTabs: View {
    @Binding var selection: InvestigationClient.Kind
    var body: some View {
        HStack(spacing:24) {
            ForEach(InvestigationClient.Kind.allCases,id:\.self) { kind in
                let selected = selection == kind
                Button { selection = kind } label: {
                    HStack(spacing:8) {
                        ClientMark(kind:kind)
                        Text(kind.title).font(.system(size:14,weight:.semibold))
                            .foregroundStyle(selected ? Ink.white : Ink.quiet)
                    }.padding(.horizontal,3).frame(height:49)
                        .overlay(alignment:.bottom) {
                            if selected { Capsule().fill(Ink.mint).frame(height:2) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("agent.client." + kind.rawValue)
                    .help("Use \(kind.title) for this project")
            }
        }.fixedSize().accessibilityElement(children:.contain).accessibilityLabel("Agent")
    }
}

// A selected rule has both a checkmark and a tint. All three choices stay
// directly accessible without opening a menu or expanding the inspector.
struct AgentRulePicker: View {
    let title: String
    @Binding var rule: InvestigationRule
    @Environment(\.isEnabled) private var enabled
    @State private var hover: InvestigationRule?
    private func tint(_ option: InvestigationRule) -> Color {
        switch option {
        case .allow: return Ink.live
        case .ask: return Ink.mint
        case .block: return Appearance.shared.theme.isLight ? Color(red:0.68,green:0.16,blue:0.18) : Color(red:1,green:0.61,blue:0.59)
        }
    }
    private func hint(_ option: InvestigationRule) -> String {
        switch option {
        case .allow: return "Allow without asking"
        case .ask: return "Ask for approval each run"
        case .block: return "Never allow this action"
        }
    }
    var body: some View {
        HStack(spacing:2) {
            ForEach(InvestigationRule.allCases,id:\.self) { option in
                let chosen = rule == option
                let over = hover == option && enabled
                Button { rule = option } label: {
                    HStack(spacing:4) {
                        if chosen { Image(systemName:"checkmark").font(.system(size:10,weight:.bold)) }
                        Text(option.rawValue).font(.system(size:12,weight:chosen ? .semibold : .medium))
                    }.lineLimit(1).frame(maxWidth:.infinity).frame(height:26)
                        .foregroundStyle(chosen ? tint(option) : over ? Ink.white : Ink.quiet)
                        .background(chosen ? tint(option).opacity(0.15) : over ? Ink.subtle : Color.clear,
                                    in:RoundedRectangle(cornerRadius:5,style:.continuous))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { hover = $0 ? option : nil }
                    .accessibilityLabel(title + ", " + option.rawValue)
                    .accessibilityAddTraits(chosen ? .isSelected : []).help(hint(option))
            }
        }.padding(3).background(Ink.field,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(Ink.line))
            .accessibilityElement(children:.contain).accessibilityLabel(title)
    }
}

// Inactive macOS windows desaturate the standard switches. Keep position
// and a check visible even when the user is looking at a different client.
struct AgentSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        return Button { configuration.isOn.toggle() } label: {
            ZStack(alignment:on ? .trailing : .leading) {
                Capsule().fill(on ? Ink.primary : Ink.subtle)
                    .overlay(Capsule().strokeBorder(Ink.white.opacity(0.16)))
                if on {
                    Image(systemName:"checkmark").font(.system(size:9,weight:.bold))
                        .foregroundStyle(Ink.onPrimary).padding(.trailing,23)
                }
                Circle().fill(on ? Ink.onPrimary : Ink.quiet)
                    .frame(width:16,height:16).padding(3)
            }.frame(width:39,height:22).clipShape(Capsule()).padding(.vertical,4)
                .contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
                .animation(reduceMotion ? nil : .easeOut(duration:0.12),value:on)
        }.buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn:configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}
#endif
