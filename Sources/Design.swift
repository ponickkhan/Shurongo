import SwiftUI

extension Color {
    init(rgb:Int) {
        self.init(.sRGB,red:Double((rgb >> 16) & 255)/255,green:Double((rgb >> 8) & 255)/255,blue:Double(rgb & 255)/255)
    }
}

extension WorkspaceTheme {
    var palette:Palette {
        switch self {
        case .clean:
            return Palette(canvas:0xffffff,bar:0xfafafa,rail:0xf3f4f5,panel:0xffffff,field:0xf7f8f9,
                           subtle:0xeceef0,highlight:0xe2e5e8,text:0x202124,quiet:0x5e636a,
                           accent:0x35679a,link:0x305d88,button:0x305d88)
        case .paper:
            return Palette(canvas:0xf9f7f1,bar:0xfffdf9,rail:0xefede5,panel:0xfffefa,field:0xf6f3eb,
                           subtle:0xebe8de,highlight:0xdcebe4,text:0x272b27,quiet:0x5c645d,
                           accent:0x286654,link:0x195d4d,button:0x226453)
        case .carbon:
            return Palette(canvas:0x101216,bar:0x0c0e11,rail:0x0b0d10,panel:0x17191e,field:0x111419,
                           subtle:0x1a1d23,highlight:0x262b33,text:0xf0f2f5,quiet:0x9ca5b3,
                           accent:0x89b9ff,link:0xa3c7ff,button:0x2854ad)
        case .porcelain:
            return Palette(canvas:0xf6f7fa,bar:0xf0f2f6,rail:0xe9ecf2,panel:0xffffff,field:0xf3f5f8,
                           subtle:0xe9edf4,highlight:0xdfe5f5,text:0x181e2a,quiet:0x555f71,
                           accent:0x344fc3,link:0x3149a4,button:0x3149a4)
        case .midnight:
            return Palette(canvas:0x181a1d,bar:0x1d1f23,rail:0x1f2125,panel:0x23262b,field:0x191b1f,
                           subtle:0x2c3035,highlight:0x33383f,text:0xf1f2f4,quiet:0xa7acb4,
                           accent:0x80a8d0,link:0xb2cce6,button:0x386497)
        case .graphite:
            return Palette(canvas:0x161719,bar:0x1b1d1f,rail:0x1e1f21,panel:0x232528,field:0x191a1c,
                           subtle:0x313337,highlight:0x393c41,text:0xf3f4f6,quiet:0xb6bac1,
                           accent:0xaeb4bd,link:0xe1e5ec,button:0xe1e5ec)
        case .lagoon:
            return Palette(canvas:0x101a1e,bar:0x162226,rail:0x172529,panel:0x1d2c31,field:0x132025,
                           subtle:0x273b40,highlight:0x204740,text:0xecf4f3,quiet:0xa5bfc0,
                           accent:0x45a58e,link:0x8ddcca,button:0x216e5e)
        case .ember:
            return Palette(canvas:0x1d1918,bar:0x241e1c,rail:0x282220,panel:0x2d2522,field:0x211c1a,
                           subtle:0x39302c,highlight:0x52362a,text:0xf7eee7,quiet:0xc8b6ac,
                           accent:0xe58a58,link:0xffb689,button:0x9e4929)
        }
    }
}
struct Palette {
    let canvas,bar,rail,panel,field,subtle,highlight,text,quiet,accent,link,button:Int
}
// Terminal-only colors stay independent of the rest of the workspace.
enum SlateTerminal {
    static let background = Color(rgb:0x10141a)
    static let strip = Color(rgb:0x0b0e13)
    static let selected = Color(rgb:0x242930)
    static let hover = Color(rgb:0x191d23)
    static let text = Color(rgb:0xdfe5ed)
    static let muted = Color(rgb:0x9fa9b6)
    static let line = Color(rgb:0x303640)
    static let focus = Color(rgb:0x647990)
    static let coffee = Color(rgb:0xf4bf7f)
    static let accent = Color(rgb:0x80d9b5)
}
enum Ink {
    static var studio:Bool { Appearance.shared.theme.usesStudioLayout }
    static var carbon:Bool { Appearance.shared.theme == .carbon }
    static var porcelain:Bool { Appearance.shared.theme == .porcelain }
    private static var palette:Palette { Appearance.shared.theme.palette }
    static var field:Color { Color(rgb:palette.field) }
    static var subtle:Color { Color(rgb:palette.subtle) }
    static var warning:Color { Color(rgb:Appearance.shared.theme.isLight ? 0x984306 : 0xffb777) }
    static var canvas:Color { Color(rgb:palette.canvas) }
    static var bar:Color { Color(rgb:palette.bar) }
    static var rail:Color { Color(rgb:palette.rail) }
    static var panel:Color { Color(rgb:palette.panel) }
    static var highlight:Color { Color(rgb:palette.highlight) }
    static var quiet:Color { Color(rgb:palette.quiet) }
    static var accent:Color { Color(rgb:palette.accent) }
    static var mint:Color { Color(rgb:palette.link) }
    static var white:Color { Color(rgb:palette.text) }
    static var primary:Color { Color(rgb:palette.button) }
    static var onPrimary:Color { Appearance.shared.theme == .graphite ? Color.black : Color.white }
    static var symbol:Color { white.opacity(0.78) }
    static var live:Color { Color(rgb:Appearance.shared.theme.isLight ? 0x17714a : 0x79cca3) }
    static var line:Color { white.opacity(Appearance.shared.theme.isLight ? 0.12 : 0.10) }
}

extension TerminalTabColors {
    static var current: Self {
        Self(light: Appearance.shared.theme.isLight, carbon: Ink.carbon, text: Ink.white,
             panel: Ink.panel, subtle: Ink.subtle, highlight: Ink.highlight)
    }
}

// Keep the selector legible in inactive windows and align it with sidebar Search.
struct WorkspacePickerStyle:ButtonStyle {
    var open:Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    func makeBody(configuration:Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius:10,style:.continuous)
        let label = configuration.label.padding(.horizontal,11).frame(height:38)
            .background(configuration.isPressed || open ? Ink.highlight : Ink.studio ? .clear : Ink.panel,in:shape)
            .overlay(shape.strokeBorder(open ? Ink.mint : Ink.studio ? .clear : Ink.line))
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !opaque, !Ink.studio, contrast == .standard {
            label.glassEffect(.regular.interactive(),in:shape)
        } else { label }
        #else
        label
        #endif
    }
}

// Set the visual weight once for sidebar, navigation, and directory artwork.
// Use separate layers for the body and the detail, even at sidebar sizes.
struct WorkspaceGlyph:View {
    let name:String
    var size:CGFloat = 20
    var selected = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.colorSchemeContrast) private var contrast

    // Cache availability so changing selection never allocates a probe image.
    private static let supported:Set<String> = Set([
        "terminal.fill","curlybraces.square.fill","square.stack.3d.up.fill","square.grid.2x2.fill","folder.fill",
        "cpu.fill","checkmark.shield.fill","square.and.arrow.up.fill",
        "list.bullet.rectangle.fill","server.rack","person.crop.circle.fill",
        "cylinder.split.1x2.fill","globe.americas.fill"
    ].filter { NSImage(systemSymbolName:$0,accessibilityDescription:nil) != nil })
    private var artwork:String {
        switch name {
        case "terminal": return "terminal.fill"
        case "square.stack.3d.up","rectangle.stack": return "square.stack.3d.up.fill"
        case "rectangle.grid.2x2": return "square.grid.2x2.fill"
        case "folder": return "folder.fill"
        case "cpu": return "cpu.fill"
        case "checkmark.shield": return "checkmark.shield.fill"
        case "square.and.arrow.up": return "square.and.arrow.up.fill"
        case "list.bullet.rectangle": return "list.bullet.rectangle.fill"
        case "rectangle.connected.to.line.below": return "server.rack"
        case "person.crop.circle": return "person.crop.circle.fill"
        case "cylinder.split.1x2": return "cylinder.split.1x2.fill"
        case "globe": return "globe.americas.fill"
        default: return name
        }
    }
    private var detail:Color { selected ? Ink.mint : Ink.symbol }
    private var bodyTint:Color { selected ? Ink.accent : Ink.quiet }
    var body:some View {
        Group {
            if name == "curlybraces.square" {
                // Match each rail's weight and keep the braces legible at 20 pt.
                let filled = !Ink.studio && Self.supported.contains("curlybraces.square.fill")
                Image(systemName:filled ? "curlybraces.square.fill" : name)
                    .symbolRenderingMode(.monochrome).foregroundStyle(detail)
                    .font(.system(size:size*0.76,weight:contrast == .increased ? .semibold : .medium))
            } else if Ink.studio || name == "key" {
                WorkspaceMark(name:name,selected:selected,size:size)
            } else if name == "arrow.left.arrow.right" {
                // Two reciprocal paths with independent endpoints.
                ZStack {
                    ForEach(0...1,id:\.self) { i in
                        Path { p in
                            p.move(to:CGPoint(x:2,y:9))
                            p.addCurve(to:CGPoint(x:6,y:5.5),control1:CGPoint(x:2,y:6.8),control2:CGPoint(x:3.4,y:5.5))
                            p.addLine(to:CGPoint(x:17.5,y:5.5))
                            p.move(to:CGPoint(x:14.5,y:2.5))
                            p.addLine(to:CGPoint(x:17.5,y:5.5))
                            p.addLine(to:CGPoint(x:14.5,y:8.5))
                        }.stroke(i == 0 ? detail : bodyTint,style:StrokeStyle(lineWidth:1.75,lineCap:.round,lineJoin:.round))
                            .rotationEffect(.degrees(i == 0 ? 0 : 180))
                    }
                }.frame(width:20,height:20).scaleEffect(size/20)
            } else {
                Image(systemName:Self.supported.contains(artwork) ? artwork : name)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(detail,bodyTint.opacity(contrast == .increased ? 1 : 0.68),bodyTint.opacity(0.5))
                    .font(.system(size:size*0.76,weight:.medium))
            }
        }.frame(width:size,height:size)
            .scaleEffect(selected && !reduced ? 1.035 : 1)
            .animation(reduced ? nil : .smooth(duration:0.18),value:selected)
            .accessibilityHidden(true)
    }
}

struct PageHeading:View {
    let title:String
    let symbol:String
    init(_ title:String,_ symbol:String) { self.title = title; self.symbol = symbol }
    var body:some View {
        HStack(spacing:10) {
            if !Ink.carbon { WorkspaceGlyph(name:symbol,size:Ink.porcelain ? 23 : 28,selected:true) }
            Text(title).pageTitle().lineLimit(1)
        }.fixedSize().accessibilityAddTraits(.isHeader)
    }
}

extension View {
    func pageInsets() -> some View { padding(.horizontal,26).padding(.vertical,22) }
}

extension Appearance.Mode {
    static var displayOrder:[Self] { [.light,.dark,.automatic] }
    var symbol:String {
        switch self {
        case .light: return "sun.max"
        case .dark: return "moon"
        case .automatic: return "display"
        }
    }
    // Keep the stored "Auto" value compatible with existing preferences.
    var title:String { self == .automatic ? "System (Follow macOS)" : rawValue }
}

struct QuickControls:View {
    @Environment(\.openWindow) private var openWindow
    @State private var visible = false
    var body:some View {
        Button { visible.toggle() } label: {
            Image(systemName:Appearance.shared.mode.symbol).font(.system(size:16))
                .foregroundStyle(Ink.quiet).frame(width:32,height:32).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help("Appearance and quick controls · "+Appearance.shared.mode.title)
            .accessibilityLabel("Appearance and quick controls").accessibilityValue(Appearance.shared.mode.title)
            .popover(isPresented:$visible,arrowEdge:.trailing) {
                VStack(alignment:.leading,spacing:12) {
                    ThemeChoices()
                    Divider()
                    Button { visible = false; openWindow(id:"terminal-settings") } label: {
                        Label("Terminal settings…",systemImage:"slider.horizontal.3")
                    }
                    Button { visible = false; openWindow(id:"guide") } label: {
                        Label("Shurongo guide",systemImage:"book")
                    }
                }.buttonStyle(.plain).padding(18).frame(width:320).formSurface()
            }
    }
}

struct ThemeChoices:View {
    private var appearance:Appearance { .shared }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Appearance").font(.headline)
                Spacer()
                ChoiceStrip("Appearance",Binding(get:{ appearance.mode },set:{ appearance.setMode($0) }),
                            Appearance.Mode.displayOrder,symbol:{ $0.symbol }) { $0.title }
                    .frame(width:132)
            }
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:12) {
                ForEach([WorkspaceTheme.carbon,.porcelain] + WorkspaceTheme.allCases.filter { !$0.usesStudioLayout },id:\.self) { ThemeSample(theme:$0) }
            }
            HStack(spacing:12) {
                Text("System")
                Spacer(minLength:0)
                Label(appearance.lightTheme.rawValue,systemImage:Appearance.Mode.light.symbol)
                Label(appearance.darkTheme.rawValue,systemImage:Appearance.Mode.dark.symbol)
            }.foregroundStyle(Ink.quiet).font(.caption)
                .accessibilityElement(children:.ignore)
                .accessibilityLabel("System uses "+appearance.lightTheme.rawValue+" in light mode and "+appearance.darkTheme.rawValue+" in dark mode.")
        }
    }
}

private struct ThemeSample:View {
    let theme:WorkspaceTheme
    var body:some View {
        let colors = theme.palette
        let active = Appearance.shared.theme == theme
        Button { Appearance.shared.select(theme) } label: {
            VStack(spacing:7) {
                VStack(alignment:.leading,spacing:0) {
                    HStack(spacing:4) {
                        Image(systemName:"terminal").font(.system(size:10))
                        Text("zsh").fontWeight(.medium)
                        Text("~/app").foregroundStyle(Color(rgb:colors.quiet))
                    }.font(.system(size:10)).foregroundStyle(Color(rgb:colors.text))
                        .padding(.horizontal,6).frame(height:17)
                        .background(Color(rgb:theme == .porcelain ? colors.panel : colors.highlight),
                                    in:RoundedRectangle(cornerRadius:theme == .carbon ? 4 : 8))
                        .padding(4).frame(maxWidth:.infinity,alignment:.leading).background(Color(rgb:colors.bar))
                    HStack(spacing:4) {
                        Text("❯").foregroundStyle(Color(rgb:colors.link))
                        Text("git status").foregroundStyle(Color(rgb:colors.text))
                        Rectangle().fill(Color(rgb:colors.accent)).frame(width:5,height:10)
                    }.font(.system(size:10,design:.monospaced)).padding(.leading,9).frame(height:31)
                }.background(Color(rgb:colors.canvas)).clipShape(RoundedRectangle(cornerRadius:8))
                    .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(active ? Ink.mint : Ink.line,lineWidth:active ? 2 : 1))
                HStack(spacing:4) {
                    Text(theme.rawValue).font(.system(size:12,weight:active ? .semibold : .regular))
                    if active { Image(systemName:"checkmark").font(.caption.bold()).foregroundStyle(Ink.mint) }
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(theme.rawValue).accessibilityAddTraits(active ? .isSelected : [])
    }
}

extension View {
    func surface(_ radius:CGFloat = 12, color:Color = Ink.panel) -> some View {
        background(RoundedRectangle(cornerRadius:radius).fill(color))
            .overlay(RoundedRectangle(cornerRadius:radius).strokeBorder(Ink.line).allowsHitTesting(false))
    }
    func pageTitle() -> some View {
        font(.system(size:Ink.carbon ? 20 : Ink.porcelain ? 22 : 25,weight:.semibold,design:Ink.porcelain ? .rounded : .default)).tracking(-0.45).foregroundStyle(Ink.white)
    }
    func overline() -> some View {
        font(.system(size:10,weight:.bold)).tracking(1.35).foregroundStyle(Ink.quiet)
    }
}

// An icon can save space without shrinking the hit target or losing its verb.
private struct IconPressStyle:ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @State private var inside = false
    func makeBody(configuration:Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        let hover = inside && enabled
        return configuration.label
            .scaleEffect(reduced ? 1 : pressed ? 0.92 : hover ? 1.045 : 1)
            .background(Ink.white.opacity(pressed ? 0.12 : hover ? 0.065 : 0),
                        in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .onHover { inside = $0 }
            .animation(reduced ? nil : .smooth(duration:0.13),value:hover)
            .animation(reduced ? nil : .snappy(duration:0.16,extraBounce:0),value:pressed)
    }
}

struct RowAction:View {
    let title:String
    let symbol:String
    let size:CGFloat
    let action:()->Void
    @Environment(\.isEnabled) private var enabled
    init(_ title:String,_ symbol:String,size:CGFloat = 30,action:@escaping ()->Void) {
        self.title = title
        self.symbol = symbol
        self.size = size
        self.action = action
    }
    var body:some View {
        Button(action:action) {
            Image(systemName:symbol).font(.system(size:14,weight:.medium))
                .frame(width:size,height:size).contentShape(Rectangle())
        }.buttonStyle(IconPressStyle()).opacity(enabled ? 1 : 0.42)
            .accessibilityLabel(title).help(title)
    }
}

struct ActionStyle:ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) var enabled
    @Environment(\.accessibilityReduceMotion) private var reduced
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.semibold)).padding(.horizontal,14).frame(height:34)
            .foregroundStyle(primary ? Ink.onPrimary : Ink.white)
            .background(primary ? Ink.primary : Ink.subtle,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(Ink.line).allowsHitTesting(false))
            .brightness(configuration.isPressed ? -0.08 : 0).opacity(enabled ? 1 : 0.48)
            .scaleEffect(configuration.isPressed && !reduced ? 0.982 : 1)
            .animation(reduced ? nil : .easeOut(duration:0.12),value:configuration.isPressed)
    }
}
struct SearchBox: View {
    @Binding var text:String
    var hint:String
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
            TextField(hint,text:$text,prompt:Text(hint).foregroundColor(Ink.quiet)).textFieldStyle(.plain)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
        }.padding(.horizontal,11).frame(width:212,height:34).surface(8,color:Ink.panel)
    }
}

struct TransferShortcut:View {
    @EnvironmentObject var transfers:Transfers
    @EnvironmentObject var tabs:Tabs
    var body:some View {
        if transfers.busy && tabs.selected != "Files" {
            Button { tabs.selected = "Files" } label: {
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Image(systemName:transfers.paused ? "pause.circle" : "arrow.left.arrow.right")
                        Text(transfers.paused ? "Paused" : "Transferring").fontWeight(.medium)
                        Spacer()
                        Text(transfers.fraction,format:.percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    ProgressView(value:transfers.fraction).tint(Ink.mint)
                }.font(.caption).padding(10).surface(9)
            }.buttonStyle(.plain).help("Return to transfers")
        }
    }
}

struct SiteRail:View {
    @EnvironmentObject private var tabs:Tabs
    private var terminal:Session? {
        tabs.sessions.first { $0.id == tabs.lastTerminal } ?? tabs.sessions.first
    }
    private func link(_ title:String,_ icon:String,to destination:String? = nil) -> some View {
        let key = destination ?? title
        let on = tabs.selected == key
        let hint = Tabs.destinations.firstIndex(of:key).map { title + " · ⌘" + String($0+1) } ?? title
        return Button {
            #if SHURONGO_STUDIO
            if key == "Studio" { tabs.openStudio(); return }
            #endif
            tabs.selected = key
        } label: {
            HStack(spacing:10) {
                WorkspaceGlyph(name:icon,selected:on)
                Text(title).font(.system(size:Ink.studio ? 13 : 14,weight:on ? .semibold : .regular))
                Spacer()
                #if OLONGHON_WORKSPACE
                if title == "Security" { SecurityBadge(watch:tabs.security) }
                #endif
                if title == "Share" { ShareBadge(share:tabs.sharing) }
                if title == "Files" && tabs.fileTabs.count > 1 {
                    Text(String(tabs.fileTabs.count)).font(.caption).foregroundStyle(Ink.quiet)
                }
                if title == "Port forwarding" {
                    let active = TunnelManager.shared.runs.values.filter { $0.active }
                    if active.contains(where:{ $0.needsReply }) {
                        Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Ink.warning)
                    } else if !active.isEmpty {
                        Text(String(active.count)).font(.caption.bold()).foregroundStyle(Ink.mint)
                    }
                }
            }.padding(.horizontal,11).frame(height:Ink.carbon ? 31 : 35).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle(radius:16)).foregroundStyle(on ? Ink.white : Ink.white.opacity(0.87))
            .background { if on { WorkspaceSelection() } }
            .accessibilityAddTraits(on ? .isSelected : [])
            .help(hint)
    }
    private func railHeading(_ title:String) -> some View {
        Text(Ink.carbon ? title.uppercased() : title)
            .font(.system(size:Ink.carbon ? 10 : 11,weight:.medium,design:Ink.carbon ? .monospaced : .default))
            .tracking(Ink.carbon ? 1.1 : 0).foregroundStyle(Ink.quiet)
            .padding(.leading,12).padding(.vertical,6).accessibilityAddTraits(.isHeader)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Spacer()
                Button { tabs.railVisible = false } label: {
                    Image(systemName:"sidebar.left").font(.system(size:16)).frame(width:30,height:30).contentShape(Rectangle())
                }.buttonStyle(SidebarStyle()).foregroundStyle(Ink.quiet).help("Hide sidebar").accessibilityLabel("Hide sidebar")
            }.padding(.trailing,4).frame(height:50)
            if let projects = tabs.switcher {
                WorkspacePicker(projects:projects).padding(.bottom,9)
            }
            Button { tabs.palette = true } label: {
                HStack(spacing:8) {
                    Image(systemName:"magnifyingglass")
                    Text("Search")
                    Spacer(minLength:0)
                    Text("⌘K").font(.caption).fixedSize().padding(.horizontal,4).padding(.vertical,2).background(Ink.studio ? Ink.subtle : .clear,in:RoundedRectangle(cornerRadius:4))
                }.font(.system(size:13)).padding(.horizontal,12).frame(height:32)
                    .background(Ink.studio ? Ink.panel : Ink.field,in:RoundedRectangle(cornerRadius:8)).overlay(RoundedRectangle(cornerRadius:8).strokeBorder(Ink.line,lineWidth:0.6)).contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                .accessibilityLabel("Search projects, connections and commands")
                .help("Search projects, connections and commands · ⌘K").padding(.bottom,12)
            ScrollView {
                VStack(alignment:.leading,spacing:3) {
                    if Ink.studio { railHeading("Workspace") }
                    if tabs.projectID == nil {
                        link("Projects","rectangle.stack")
                    } else {
                        link("Overview","rectangle.grid.2x2",to:"Project details")
                        #if OLONGHON_WORKSPACE
                        link("Monitor","waveform.path.ecg")
                        link("Security","checkmark.shield")
                        link("Agents","cpu")
                        #endif
                    }
                    if let terminal {
                        HStack(spacing:1) {
                            link("Terminals","terminal",to:terminal.id.uuidString)
                            NewTabButton()
                        }
                    } else {
                        NewTabButton(labeled:true)
                    }
                    #if SHURONGO_STUDIO
                    link("Studio","curlybraces.square")
                    #endif
                    link("Files","folder")
                    link("Port forwarding","arrow.left.arrow.right")
                    link("Share","square.and.arrow.up")
                    TransferShortcut()
                    if Ink.studio { railHeading("Library").padding(.top,12) }
                    else { Divider().padding(.horizontal,10).padding(.vertical,12) }
                    link("Connections","rectangle.connected.to.line.below")
                    link("Keychain","key")
                    link("Activity log","list.bullet.rectangle")
                    if !tabs.recent.isEmpty { HistoryMenu().padding(.horizontal,12).padding(.top,9) }
                }
            }.scrollBounceBehavior(.basedOnSize)
            UpdateNotice()
            Divider().padding(.horizontal,5).padding(.vertical,10)
            HStack(spacing:4) {
                link("Account","person.crop.circle")
                    .accessibilityLabel("Account & backup").help("Account & backup · ⌘7")
                QuickControls()
            }.padding(.bottom,10)
        }.padding(.horizontal,12).frame(width:216).background {
            if Ink.studio {
                LinearGradient(colors:[Ink.bar,Ink.rail],startPoint:.top,endPoint:.bottom)
            } else { Ink.rail }
        }
    }
}

struct ChoiceStrip<Value:Hashable>:View {
    let title:String
    @Binding var selection:Value
    let options:[Value]
    let label:(Value)->String
    let symbol:((Value)->String)?
    init(_ title:String,_ selection:Binding<Value>,_ options:[Value],symbol:((Value)->String)? = nil,label:@escaping (Value)->String) {
        self.title = title; self._selection = selection; self.options = options; self.label = label
        self.symbol = symbol
    }
    var body:some View {
        HStack(spacing:3) {
            ForEach(options,id:\.self) { item in
                let selected = item == selection
                Button { selection = item } label: {
                    Group {
                        if let symbol {
                            Image(systemName:symbol(item)).font(.system(size:15,weight:.medium))
                                .accessibilityLabel(label(item))
                        } else {
                            Text(label(item)).font(.system(size:13,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        }
                    }
                        .foregroundStyle(selected ? Ink.mint : Ink.quiet)
                        .frame(maxWidth:.infinity).frame(height:28)
                        .background(selected ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                }.buttonStyle(SidebarStyle()).accessibilityAddTraits(selected ? .isSelected : []).help(label(item))
            }
        }.padding(3).surface(10,color:Ink.field).accessibilityElement(children:.contain).accessibilityLabel(title)
    }
}

struct FormInput:TextFieldStyle {
    func _body(configuration:TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain).font(.system(size:14)).foregroundStyle(Ink.white)
            .padding(.horizontal,11).frame(height:36).surface(9,color:Ink.field)
    }
}

extension View {
    func formSurface() -> some View {
        textFieldStyle(FormInput()).foregroundStyle(Ink.white).tint(Ink.accent).background(Ink.bar)
    }
}

extension View {
    func centeredPlaceholder() -> some View {
        multilineTextAlignment(.center)
            .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.center)
    }
}

struct HostGroupField:View {
    @Binding var name:String
    let groups:[String]
    var body:some View {
        HStack(spacing:0) {
            TextField("Type a group name",text:$name).textFieldStyle(.plain)
                .accessibilityLabel("Group").help("Type a new name or choose an existing group")
            if !groups.isEmpty {
                Menu {
                    Button("Ungrouped") { name = "" }
                    Divider()
                    ForEach(groups,id:\.self) { group in Button(group) { name = group } }
                } label: { Image(systemName:"chevron.down") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Choose an existing group").accessibilityLabel("Choose group")
            }
        }.font(.system(size:14)).padding(.horizontal,11).frame(height:36).surface(9,color:Ink.field)
    }
}

// A single service mark follows each connection from the chooser to the editor and directory.
enum ConnectionKind:String {
    case ssh = "SSH", sftp = "SFTP", s3 = "Amazon S3"
}
struct ConnectionMark:View {
    let kind:ConnectionKind
    var system:HostOS?
    var body:some View {
        let color = Ink.symbol
        ZStack {
            if kind == .ssh,let system {
                SystemBadge(system:system).font(.system(size:19)).foregroundStyle(color).scaleEffect(0.85)
            } else {
                Canvas { context,_ in
                    func stroke(_ path:Path) {
                        context.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:1.65,lineCap:.round,lineJoin:.round))
                    }
                    func line(_ points:[CGPoint]) {
                        var path = Path()
                        path.addLines(points)
                        stroke(path)
                    }
                    switch kind {
                    case .ssh:
                        stroke(Path(roundedRect:CGRect(x:2,y:4,width:20,height:16),cornerRadius:3.5))
                        line([CGPoint(x:6,y:9),CGPoint(x:9,y:12),CGPoint(x:6,y:15)])
                        line([CGPoint(x:12,y:15),CGPoint(x:17,y:15)])
                    case .sftp:
                        var folder = Path()
                        folder.move(to:CGPoint(x:4.5,y:5))
                        folder.addLine(to:CGPoint(x:9,y:5))
                        folder.addLine(to:CGPoint(x:11.5,y:7.5))
                        folder.addLine(to:CGPoint(x:19.5,y:7.5))
                        folder.addQuadCurve(to:CGPoint(x:22,y:10),control:CGPoint(x:22,y:7.5))
                        folder.addLine(to:CGPoint(x:22,y:17.5))
                        folder.addQuadCurve(to:CGPoint(x:19.5,y:20),control:CGPoint(x:22,y:20))
                        folder.addLine(to:CGPoint(x:4.5,y:20))
                        folder.addQuadCurve(to:CGPoint(x:2,y:17.5),control:CGPoint(x:2,y:20))
                        folder.addLine(to:CGPoint(x:2,y:7.5))
                        folder.addQuadCurve(to:CGPoint(x:4.5,y:5),control:CGPoint(x:2,y:5))
                        stroke(folder)
                        line([CGPoint(x:8,y:14),CGPoint(x:16,y:14)])
                        line([CGPoint(x:13.5,y:11.5),CGPoint(x:16,y:14),CGPoint(x:13.5,y:16.5)])
                    case .s3:
                        stroke(Path(ellipseIn:CGRect(x:3,y:3,width:18,height:5.5)))
                        var bucket = Path()
                        bucket.move(to:CGPoint(x:3,y:5.75))
                        bucket.addLine(to:CGPoint(x:5.5,y:19))
                        bucket.addCurve(to:CGPoint(x:18.5,y:19),control1:CGPoint(x:6,y:22),control2:CGPoint(x:18,y:22))
                        bucket.addLine(to:CGPoint(x:21,y:5.75))
                        stroke(bucket)
                        var band = Path()
                        band.move(to:CGPoint(x:4.5,y:13))
                        band.addQuadCurve(to:CGPoint(x:19.5,y:13),control:CGPoint(x:12,y:17))
                        stroke(band)
                    }
                }.frame(width:24,height:24)
            }
        }.frame(width:30,height:34).accessibilityHidden(true)
    }
}

struct ScopeButton:View {
    let title:String
    let count:Int
    let selected:Bool
    let action:()->Void
    init(_ title:String,_ count:Int,selected:Bool,action:@escaping ()->Void) {
        self.title = title
        self.count = count
        self.selected = selected
        self.action = action
    }
    var body:some View {
        Button(action:action) {
            HStack(spacing:6) {
                Text(title).font(.system(size:13,weight:.medium))
                Text(String(count)).monospacedDigit().font(.system(size:11,weight:.medium))
            }.padding(.horizontal,10).frame(height:30)
                .foregroundStyle(selected ? Ink.mint : Ink.quiet)
                .background(selected && !Ink.carbon ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                .overlay(alignment:.bottom) {
                    if Ink.carbon && selected { Capsule().fill(Ink.mint).frame(height:2).padding(.horizontal,8) }
                }
                .contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DirectoryHover:ViewModifier {
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    func body(content:Content) -> some View {
        content.background(Ink.white.opacity(hovering ? 0.045 : 0)
            .animation(reduced ? nil : .easeOut(duration:0.11),value:hovering))
            .onHover { hovering = $0 }
    }
}

extension View {
    func directoryPanel() -> some View {
        clipShape(RoundedRectangle(cornerRadius:Ink.carbon ? 7 : 12,style:.continuous))
            .surface(Ink.carbon ? 7 : 12)
            .shadow(color:.black.opacity(Ink.porcelain ? 0.045 : 0),radius:4,y:2)
    }
    func rowOptions(_ name:String) -> some View {
        menuStyle(.borderlessButton).menuIndicator(.hidden).tint(Ink.quiet).frame(width:28)
            .accessibilityLabel("Options for " + name).help("More options")
    }
}

struct DirectoryDivider:View {
    var body:some View { Rectangle().fill(Ink.line).frame(height:1).padding(.horizontal,16) }
}

struct EmptyResults:View {
    let title:String
    let reset:()->Void
    var body:some View {
        ContentUnavailableView {
            Label(title,systemImage:"magnifyingglass")
        } actions: {
            Button("Clear filters",action:reset).buttonStyle(ActionStyle(primary:false))
        }.centeredPlaceholder()
    }
}

struct DetailLine:View {
    let label:String
    let value:String
    var monospaced = false
    var body:some View {
        HStack(alignment:.firstTextBaseline,spacing:14) {
            Text(label).foregroundStyle(Ink.quiet).frame(width:105,alignment:.leading)
            Text(verbatim:value).font(.system(size:12.5,design:monospaced ? .monospaced : .default))
                .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading)
        }.font(.system(size:13))
    }
}

// Instantiate only with values intended for the clipboard, such as public keys and addresses.
struct CopyValueButton:View {
    let value:String
    let label:String
    var iconOnly = false
    @State private var copied = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    var body:some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(value,forType:.string)
        } label: {
            HStack(spacing:6) {
                Image(systemName:copied ? "checkmark" : "doc.on.doc")
                    .frame(width:16).contentTransition(.symbolEffect(.replace))
                    .animation(reduced ? nil : .smooth(duration:0.16),value:copied)
                if !iconOnly { Text(copied ? "Copied" : label) }
            }.font(.system(size:12.5,weight:.medium)).foregroundStyle(copied ? Ink.live : Ink.symbol)
                .padding(.horizontal,iconOnly ? 5 : 8).frame(height:28).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help(label).accessibilityLabel(copied ? "Copied" : label)
            .task(id:copied) {
                guard copied else { return }
                try? await Task.sleep(for:.seconds(1.6))
                if !Task.isCancelled { copied = false }
            }
    }
}

struct DirectoryLayout:View {
    @Binding var cards:Bool
    var body:some View {
        HStack(spacing:2) {
            layoutButton(false,"List","list.bullet")
            layoutButton(true,"Grid","square.grid.2x2")
        }.padding(3).background(Ink.subtle,in:RoundedRectangle(cornerRadius:8))
    }
    private func layoutButton(_ grid:Bool,_ title:String,_ symbol:String) -> some View {
        Button { cards = grid } label: {
            Image(systemName:symbol).font(.system(size:13,weight:.medium))
                .frame(width:31,height:27).foregroundStyle(cards == grid ? Ink.white : Ink.quiet)
                .background(cards == grid ? Ink.panel : .clear,in:RoundedRectangle(cornerRadius:6))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(title+" view").accessibilityLabel(title+" view")
            .accessibilityAddTraits(cards == grid ? .isSelected : [])
    }
}

struct DirectorySort:View {
    @Binding var order:ConnectionOrder
    @Binding var data:Data
    let grouped:Bool
    private var arrangement:ConnectionArrangement { .decode(data) }
    private func saveArrangement(_ value:ConnectionArrangement) {
        if let encoded = try? JSONEncoder().encode(value) { data = encoded }
    }
    var body:some View {
        Menu {
            Picker("Sort",selection:$order) {
                ForEach(ConnectionOrder.allCases.filter { grouped || $0 != .group },id:\.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.inline)
            Divider()
            Toggle("Remember usage on this Mac",isOn:Binding(get:{ arrangement.track },set:{ enabled in
                var next = arrangement
                next.track = enabled
                if !enabled { next.usage = [:] }
                saveArrangement(next)
            }))
            Button("Clear usage history") {
                var next = arrangement
                next.usage = [:]
                saveArrangement(next)
            }.disabled(arrangement.usage.isEmpty)
        } label: {
            Image(systemName:"arrow.up.arrow.down").font(.system(size:14,weight:.medium))
                .frame(width:30,height:30).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .foregroundStyle(order == .manual ? Ink.quiet : Ink.mint)
            .accessibilityLabel(grouped ? "Sort connections" : "Sort tunnels")
            .accessibilityValue(order.rawValue)
            .help((grouped ? "Sort connections" : "Sort tunnels")+" · "+order.rawValue)
    }
}

func directoryColumns(_ cards:Bool,minimum:CGFloat = 300) -> [GridItem] {
    [GridItem(cards ? .adaptive(minimum:minimum) : .flexible(),spacing:14,alignment:.top)]
}

private struct DirectoryFrames:PreferenceKey {
    static var defaultValue:[UUID:CGRect] { [:] }
    static func reduce(value:inout [UUID:CGRect],nextValue:()->[UUID:CGRect]) {
        value.merge(nextValue(),uniquingKeysWith:{ _,new in new })
    }
}

// Keep moves within the current directory. No connection or key goes to the pasteboard.
struct DirectoryItems<Item:Identifiable,Cell:View>:View where Item.ID == UUID {
    let items:[Item]
    let cards:Bool
    var framed = true
    let move:(UUID,UUID)->Void
    @ViewBuilder let cell:(Item)->Cell
    @State private var frames = [UUID:CGRect]()
    @GestureState private var drag:(source:UUID,target:UUID?)?
    private func item(_ entry:Item) -> some View {
        let gesture = DragGesture(minimumDistance:5,coordinateSpace:.global)
            .updating($drag) { value,state,_ in
                state = (entry.id,ConnectionArrangement.dropTarget(at:value.location,frames:frames,excluding:entry.id))
            }
            .onEnded { value in
                if let target = ConnectionArrangement.dropTarget(at:value.location,frames:frames,excluding:entry.id) {
                    move(entry.id,target)
                }
            }
        return cell(entry)
            .contentShape(Rectangle())
            .background {
                GeometryReader { proxy in
                    Color.clear.preference(key:DirectoryFrames.self,value:[entry.id:proxy.frame(in:.global)])
                }
            }
            .opacity(drag?.source == entry.id ? 0.5 : 1)
            .overlay {
                if let drag,drag.target == entry.id,
                   let from = items.firstIndex(where:{ $0.id == drag.source }),
                   let to = items.firstIndex(where:{ $0.id == entry.id }) {
                    if cards {
                        Capsule().fill(Ink.accent).frame(width:3).padding(.vertical,8)
                            .frame(maxWidth:.infinity,alignment:from < to ? .trailing : .leading)
                            .allowsHitTesting(false)
                    } else {
                        Rectangle().fill(Ink.accent).frame(height:2)
                            .frame(maxHeight:.infinity,alignment:from < to ? .bottom : .top)
                            .allowsHitTesting(false)
                    }
                }
            }
            .highPriorityGesture(gesture,including:items.count > 1 ? .all : .subviews)
            .id(entry.id)
    }
    private var rows:some View {
        LazyVStack(spacing:0) {
            ForEach(items) { entry in
                item(entry)
                if items.last?.id != entry.id { DirectoryDivider() }
            }
        }
    }
    var body:some View {
        Group {
            if cards {
                LazyVGrid(columns:directoryColumns(true),spacing:14) {
                    ForEach(items) { entry in
                        if framed { item(entry).directoryPanel() } else { item(entry) }
                    }
                }
            } else if framed { rows.directoryPanel() }
            else { rows }
        }.onPreferenceChange(DirectoryFrames.self) { frames = $0 }
    }
}
