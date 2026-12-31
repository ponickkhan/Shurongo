#if OLONGHON_WORKSPACE
import SwiftUI

// Keep the same client symbols in tabs, settings, history and the access bar.
struct ClientMark: View {
    let kind: InvestigationClient.Kind
    var size: CGFloat = 22
    var body: some View {
        TerminalClientGlyph(kind:kind == .claude ? "Claude Code" : "Codex", size:size, ink:Ink.symbol)
    }
}

struct AgentButtonStyle: ButtonStyle {
    var quiet = false
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:6,style:.continuous)
        let over = enabled && hovered
        return configuration.label
            .font(.system(size:13,weight:.medium))
            .foregroundStyle(quiet && !over ? Ink.quiet : Ink.white)
            .padding(.horizontal,quiet ? 7 : 12).frame(minHeight:29)
            .background(configuration.isPressed ? Ink.highlight : over ? Ink.subtle : quiet ? Color.clear : Ink.panel,in:shape)
            .overlay(shape.strokeBorder(quiet ? Color.clear : Ink.white.opacity(over ? 0.28 : 0.16)))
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
                        ClientMark(kind:kind,size:20).opacity(selected ? 1 : 0.75)
                        Text(kind.title).font(.system(size:14,weight:.semibold))
                            .foregroundStyle(selected ? Ink.white : Ink.quiet)
                    }.padding(.horizontal,3).frame(height:49)
                        .overlay(alignment:.bottom) {
                            if selected { Capsule().fill(Ink.white).frame(height:2) }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("agent.client." + kind.rawValue)
                    .help("Use \(kind.title) for this project")
            }
        }.fixedSize().accessibilityElement(children:.contain).accessibilityLabel("Agent")
    }
}

// Use the same column widths for headers and hit targets. The entire cell is
// clickable, and VoiceOver announces both the tool name and the rule.
struct AgentRulePicker: View {
    static let columnWidth: CGFloat = 46
    let title: String
    @Binding var rule: InvestigationRule
    var permits:(InvestigationRule)->Bool = { _ in true }
    @Environment(\.isEnabled) private var enabled
    @State private var hover: InvestigationRule?

    private func hint(_ option: InvestigationRule) -> String {
        switch option {
        case .allow: return "Allow without asking"
        case .ask: return "Ask for approval each run"
        case .block: return "Never allow this action"
        }
    }

    var body: some View {
        HStack(spacing:0) {
            ForEach(InvestigationRule.allCases,id:\.self) { option in
                let chosen = rule == option
                let over = hover == option && enabled && permits(option)
                Button { rule = option } label: {
                    ZStack {
                        if over { Circle().fill(Ink.subtle).frame(width:29,height:29) }
                        if chosen {
                            Circle().fill(Ink.white).frame(width:16,height:16)
                            Image(systemName:"checkmark").font(.system(size:10,weight:.bold))
                                .foregroundStyle(Ink.canvas)
                        } else {
                            Circle().strokeBorder(over ? Ink.white : Ink.quiet.opacity(0.65),lineWidth:1.2)
                                .frame(width:14,height:14)
                        }
                    }.frame(width:Self.columnWidth,height:38).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { hover = $0 ? option : nil }
                    .accessibilityLabel(title + ", " + option.rawValue)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                    .disabled(!permits(option))
                    .opacity(permits(option) ? 1 : 0.35)
                    .help(permits(option) ? title + " · " + hint(option) : "Restricted by the environment policy or Docker listing rule")
            }
        }.accessibilityElement(children:.contain).accessibilityLabel(title)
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
