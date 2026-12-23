import SwiftUI

extension Notification.Name {
    static let terminalSettingsChanged = Notification.Name("Shurongo.terminalSettingsChanged")
}

struct TerminalSettings:View {
    @AppStorage("terminalTheme") private var theme = "Workspace"
    @AppStorage("terminalSize") private var size = 16
    @AppStorage("terminalFont") private var font = "Automatic"
    @AppStorage("terminalHeight") private var height = 1.25
    @AppStorage("terminalCursor") private var cursor = "block"
    @AppStorage("terminalBlink") private var blink = true
    @AppStorage("terminalLines") private var lines = 5000
    @AppStorage(SessionEnvironment.pasteKey) private var confirmProductionPaste = true
    @AppStorage("studioShell") private var studio = false
    @AppStorage("compactPrompt") private var compact = false
    @AppStorage("terminalSuggestions") private var suggestions = true
    @Environment(\.dismiss) private var dismiss
    private let themes = ["Workspace","Slate","Midnight","Graphite","Lagoon","Forest","Ember","Ink","Clean","Paper"]
    private let fonts = ["Automatic","Menlo","Monaco","SF Mono","JetBrains Mono","Hack Nerd Font"]
    private var style:String { theme == "Workspace" ? Appearance.shared.theme.rawValue : theme }
    private var settings:[String] { [theme,String(size),font,String(height),cursor,String(blink),String(lines)] }
    private var sample:some View {
        let light = ["Clean","Paper"].contains(style)
        let bg:[String:Int] = ["Slate":0x10141a,"Midnight":0x10131b,"Graphite":0x111313,"Lagoon":0x0b171c,"Forest":0x0d1c19,
                              "Ember":0x1d1816,"Ink":0x08090b,"Clean":0xffffff,"Paper":0xfaf8f2]
        let rgb = bg[style] ?? 0x10131b
        let paper = Color(red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
        let accent = style == "Slate" ? Color(red:0.40,green:0.62,blue:1.0) : light ? Color(red:0.07,green:0.4,blue:0.29) : Color(red:0.42,green:0.88,blue:0.72)
        let pt = CGFloat(min(size,21))
        let sampleFont = font == "Hack Nerd Font" ? "HackNerdFontMono-Regular" : font
        let face = sampleFont == "Automatic" || NSFont(name:sampleFont,size:pt) == nil ? "Menlo" : sampleFont
        return VStack(alignment:.leading,spacing:pt * (height-1)) {
            if studio && !compact {
                HStack { Text("~/Projects/studio").foregroundStyle(light ? Color.blue : Color.cyan); Text("git:main").foregroundStyle(accent) }
            }
            HStack(spacing:0) {
                if !studio { Text("studio % ") }
                else if compact { Text("studio ❯ ").foregroundStyle(accent) }
                else { Text("❯ ").foregroundStyle(accent) }
                Text("git st")
                Rectangle().fill(accent).frame(width:cursor == "bar" ? 2 : pt*0.56,height:cursor == "underline" ? 2 : pt)
                    .offset(y:cursor == "underline" ? pt*0.45 : 0)
                if studio && suggestions { Text("atus").opacity(0.55) }
            }
        }.font(.custom(face,size:pt))
            .foregroundStyle(light ? Color.black : Color.white).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal,18).frame(maxWidth:.infinity,minHeight:80,alignment:.leading).surface(12,color:paper)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            sample
            HStack {
                Text("Compact tabs, tight spacing and a steady cursor.")
                    .foregroundStyle(Ink.quiet).font(.callout)
                Spacer()
                Button("Use Slate preset") {
                    theme = "Slate"; font = "Hack Nerd Font"; size = 14; height = 1.1
                    cursor = "block"; blink = false
                }.help("Use Slate with Hack Nerd Font, 14 px and compact spacing. Leaves shell and paste settings unchanged.")
            }
            Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:12) {
                GridRow {
                    Text("Theme")
                    Picker("Theme",selection:$theme) {
                        ForEach(themes,id:\.self) { Text($0) }
                    }.labelsHidden()
                    Stepper("\(size) px",value:$size,in:10...32)
                }
                GridRow {
                    Text("Typeface")
                    Picker("Typeface",selection:$font) {
                        ForEach(fonts,id:\.self) { Text($0) }
                    }.labelsHidden()
                    Picker("Spacing",selection:$height) {
                        Text("Compact").tag(1.1)
                        Text("Regular").tag(1.25)
                        Text("Relaxed").tag(1.4)
                    }.labelsHidden().help("Line spacing")
                }
                GridRow {
                    Text("Cursor")
                    Picker("Cursor",selection:$cursor) {
                        Text("Block").tag("block")
                        Text("Bar").tag("bar")
                        Text("Underline").tag("underline")
                    }.labelsHidden()
                    Toggle("Blink",isOn:$blink)
                }
                GridRow {
                    Text("Scrollback")
                    Picker("Scrollback",selection:$lines) {
                        ForEach([1000,5000,10000,25000,50000],id:\.self) { Text("\($0) lines") }
                    }.labelsHidden()
                }
            }.frame(maxWidth:.infinity,alignment:.leading)
            Text("Applies to local and SSH tabs. Missing fonts fall back to Menlo.").font(.callout).foregroundStyle(Ink.quiet)
            Divider()
            Toggle("Confirm multiline pastes on production hosts",isOn:$confirmProductionPaste)
            Toggle("Studio for new local shells",isOn:$studio).toggleStyle(.switch).font(.headline)
            Text("Leave Studio off to use your own zsh prompt, including Powerlevel10k. Studio skips personal startup files and keeps history in memory. SSH uses the remote shell.")
                .fixedSize(horizontal:false,vertical:true).foregroundStyle(Ink.quiet).font(.callout)
            Picker("Prompt",selection:$compact) {
                Text("Two lines · Git").tag(false)
                Text("Compact").tag(true)
            }.pickerStyle(.segmented)
            Toggle("Inline command hints · press → to accept",isOn:$suggestions)
            HStack {
                Button("Reset defaults") {
                    theme = "Workspace"; size = 16; font = "Automatic"; height = 1.25
                    cursor = "block"; blink = true; lines = 5000; studio = false; compact = false; suggestions = true; confirmProductionPaste = true
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:480).background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.accent)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
            .onChange(of:settings) { _,_ in NotificationCenter.default.post(name:.terminalSettingsChanged,object:nil) }
    }
}
