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
    @AppStorage("compactPrompt") private var compact = true
    @AppStorage("studioPersonalProfile") private var personal = false
    @AppStorage("studioRecentHints") private var recentHints = false
    @AppStorage("terminalSuggestions") private var suggestions = true
    @Environment(\.dismiss) private var dismiss
    private let themes = ["Workspace","Slate","Carbon","Porcelain","Midnight","Graphite","Lagoon","Forest","Ember","Ink","Clean","Paper"]
    private let fonts = ["Automatic","Menlo","Monaco","SF Mono","JetBrains Mono","Hack Nerd Font"]
    private var style:String { theme == "Workspace" ? Appearance.shared.theme.rawValue : theme }
    private var settings:[String] { [theme,String(size),font,String(height),cursor,String(blink),String(lines)] }
    @State private var behavior = false
    private var sample:some View {
        let showStudio = !personal && (studio || behavior)
        let light = ["Clean","Paper","Porcelain"].contains(style)
        let bg:[String:Int] = ["Carbon":0x101216,"Porcelain":0xffffff,"Slate":0x10141a,"Midnight":0x10131b,"Graphite":0x111313,"Lagoon":0x0b171c,"Forest":0x0d1c19,
                              "Ember":0x1d1816,"Ink":0x08090b,"Clean":0xffffff,"Paper":0xfaf8f2]
        let rgb = bg[style] ?? 0x10131b
        let paper = Color(red:Double(rgb >> 16)/255,green:Double(rgb >> 8 & 255)/255,blue:Double(rgb & 255)/255)
        let accent = style == "Carbon" ? Color(rgb:0x89b9ff) : style == "Porcelain" ? Color(rgb:0x344fc3) : style == "Slate" ? Color(red:0.40,green:0.62,blue:1.0) : light ? Color(red:0.07,green:0.4,blue:0.29) : Color(red:0.42,green:0.88,blue:0.72)
        let pt = CGFloat(min(size,21))
        let sampleFont = font == "Hack Nerd Font" ? "HackNerdFontMono-Regular" : font
        let face = sampleFont == "Automatic" || NSFont(name:sampleFont,size:pt) == nil ? "Menlo" : sampleFont
        return VStack(alignment:.leading,spacing:pt * (height-1)) {
            if showStudio && !compact {
                HStack { Text("~/Projects/studio").foregroundStyle(light ? Color.blue : Color.cyan); Text("git:main").foregroundStyle(accent) }
            }
            HStack(spacing:0) {
                if !showStudio { Text("local % ") }
                else { Text("❯ ").foregroundStyle(accent) }
                Text("git").foregroundStyle(showStudio && suggestions ? (light ? Color(rgb:0x14634f) : Color(rgb:0xa6d499)) : (light ? Color.black : Color.white))
                Text(" st")
                Rectangle().fill(accent).frame(width:cursor == "bar" ? 2 : pt*0.56,height:cursor == "underline" ? 2 : pt)
                    .offset(y:cursor == "underline" ? pt*0.45 : 0)
                if showStudio && suggestions { Text("atus").opacity(0.55) }
            }
        }.font(.custom(face,size:pt))
            .foregroundStyle(light ? Color.black : Color.white).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal,18).frame(maxWidth:.infinity,minHeight:80,alignment:.leading).surface(12,color:paper)
    }
    private var usingSlate:Bool {
        theme == "Slate" && font == "Hack Nerd Font" && size == 14 && height == 1.1 && cursor == "block" && !blink
    }
    @ViewBuilder private var appearanceOptions:some View {
        HStack {
            Text("Tight spacing, Hack Nerd Font and a steady cursor.")
                .foregroundStyle(Ink.quiet).font(.callout)
            Spacer()
            Button(usingSlate ? "Slate applied" : "Use Slate preset") {
                theme = "Slate"; font = "Hack Nerd Font"; size = 14; height = 1.1
                cursor = "block"; blink = false
            }.disabled(usingSlate).help("Use Slate with Hack Nerd Font, 14 px and compact spacing. Leaves shell and paste settings unchanged.")
        }
        Grid(alignment:.leading,horizontalSpacing:18,verticalSpacing:12) {
            GridRow {
                Text("Theme")
                Picker("Theme",selection:$theme) {
                    ForEach(themes,id:\.self) { Text($0) }
                }.labelsHidden()
                Stepper("\(size) px",value:$size,in:10...32).help("Text size").accessibilityLabel("Text size")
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
    }
    @ViewBuilder private var shellOptions:some View {
        Text("SSH").font(.headline)
        Toggle("Confirm multiline pastes on production hosts",isOn:$confirmProductionPaste)
        Text("Tab and history use the server’s shell. Press ⌘J to compose locally. Remote folders appear when the shell reports its path for this host (OSC 7).").font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        Divider()
        Toggle("Studio for new local shells",isOn:$studio).toggleStyle(.switch).font(.headline)
        Picker("Studio profile",selection:$personal) {
            Text("Built-in").tag(false)
            Text("My zsh").tag(true)
        }.pickerStyle(.segmented)
        Text(personal ? "New Studio tabs load your login files, plugins and history. Your shell controls suggestions, timing and command navigation." : "⌥⌘T opens native Studio. The built-in profile keeps history in memory for each shell.")
            .fixedSize(horizontal:false,vertical:true).foregroundStyle(Ink.quiet).font(.callout)
        if !personal {
            studioOptions
        }
    }
    @ViewBuilder private var studioOptions:some View {
        Text("Tab completes · ⇧Tab goes back · → accepts a hint")
            .fixedSize(horizontal:false,vertical:true).foregroundStyle(Ink.quiet).font(.callout)
        Picker("Prompt",selection:$compact) {
            Text("Two lines · Git").tag(false)
            Text("One line").tag(true)
        }.pickerStyle(.segmented)
        Toggle("Inline command hints · press → to accept",isOn:$suggestions)
        Toggle("Include recent commands from this session",isOn:$recentHints).disabled(!suggestions)
        Text("Recent hints can show sensitive arguments. Start a command with a space to exclude it from hints.")
            .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        Text("↑ ↓ match a prefix · ⌃R searches history · ⌃X then ⌃R finds fuzzy matches")
            .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Picker("Terminal settings",selection:$behavior) {
                Text("Appearance").tag(false)
                Text("Studio & SSH").tag(true)
            }.labelsHidden().pickerStyle(.segmented)
            sample.accessibilityLabel(behavior ? "Studio preview" : "Terminal preview")
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    if behavior {
                        shellOptions
                    } else {
                        appearanceOptions
                    }
                }.padding(.trailing,6).padding(.vertical,3)
            }.scrollBounceBehavior(.basedOnSize).id(behavior)
            Divider()
            HStack {
                Button("Reset defaults") {
                    theme = "Workspace"; size = 16; font = "Automatic"; height = 1.25
                    cursor = "block"; blink = true; lines = 5000; studio = false; personal = false; compact = true; suggestions = true; recentHints = false; confirmProductionPaste = true
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:510,height:526).background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.accent)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
            .onChange(of:settings) { _,_ in NotificationCenter.default.post(name:.terminalSettingsChanged,object:nil) }
    }
}
