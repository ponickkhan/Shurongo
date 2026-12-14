import SwiftUI

private extension Color {
    init(rgb:Int) {
        self.init(.sRGB,red:Double((rgb >> 16) & 255)/255,green:Double((rgb >> 8) & 255)/255,blue:Double(rgb & 255)/255)
    }
}

extension WorkspaceTheme {
    var palette:Palette {
        switch self {
        case .midnight:
            return Palette(canvas:0x15171b,bar:0x1c1f24,rail:0x1d2025,panel:0x202329,field:0x181a1f,
                           subtle:0x2b2f36,highlight:0x283952,text:0xf1f2f5,quiet:0xabb1bd,
                           accent:0x457ae1,link:0x94baff,button:0x3367cd)
        case .clean:
            return Palette(canvas:0xf9fafb,bar:0xffffff,rail:0xeff1f4,panel:0xffffff,field:0xf5f6f8,
                           subtle:0xe9ecf0,highlight:0xdde8f9,text:0x202328,quiet:0x606875,
                           accent:0x305fc2,link:0x2356b3,button:0x285cc4)
        case .graphite:
            return Palette(canvas:0x141414,bar:0x1c1c1c,rail:0x1a1a1a,panel:0x212121,field:0x171717,
                           subtle:0x303030,highlight:0x363636,text:0xf4f4f4,quiet:0xb1b1b1,
                           accent:0x858585,link:0xe6e6e6,button:0xeeeeee)
        case .lagoon:
            return Palette(canvas:0x121b1c,bar:0x182426,rail:0x192324,panel:0x1e2b2c,field:0x152021,
                           subtle:0x29393b,highlight:0x254440,text:0xeaf2ef,quiet:0xa4b8b5,
                           accent:0x358779,link:0x88caba,button:0x266f63)
        }
    }
}
struct Palette {
    let canvas,bar,rail,panel,field,subtle,highlight,text,quiet,accent,link,button:Int
}
enum Ink {
    private static var palette:Palette { Appearance.shared.theme.palette }
    static var field:Color { Color(rgb:palette.field) }
    static var subtle:Color { Color(rgb:palette.subtle) }
    static var warning:Color { Color(rgb:Appearance.shared.theme == .clean ? 0x984306 : 0xffb777) }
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
    static var live:Color { Color(rgb:Appearance.shared.theme == .clean ? 0x17714a : 0x79cca3) }
    static var line:Color { white.opacity(Appearance.shared.theme == .clean ? 0.12 : 0.10) }
}

struct AppearancePicker:View {
    @State private var visible = false
    private var appearance:Appearance { .shared }

    var body:some View {
        HStack(spacing:0) {
            Button { visible.toggle() } label: {
                HStack(spacing:6) {
                    Text("Theme").font(.system(size:13,weight:.medium)).fixedSize()
                    Image(systemName:"chevron.down").font(.system(size:10,weight:.medium)).foregroundStyle(Ink.quiet)
                }.padding(.horizontal,7).frame(height:32).contentShape(Rectangle())
            }.buttonStyle(SidebarStyle()).help("Choose a theme · "+appearance.theme.rawValue)
                .accessibilityValue(appearance.theme.rawValue)
                .popover(isPresented:$visible,arrowEdge:.trailing) { themes }
            Spacer(minLength:0)
            HStack(spacing:1) {
                ForEach(Appearance.Mode.allCases,id:\.self) { mode in
                    let active = mode == appearance.mode
                    Button { appearance.setMode(mode) } label: {
                        Group {
                            if mode == .automatic {
                                Text("Auto").font(.system(size:12,weight:.medium)).frame(width:44)
                            } else {
                                Image(systemName:mode == .light ? "sun.max" : "moon")
                                    .font(.system(size:13,weight:.medium)).frame(width:29)
                            }
                        }.frame(height:25).foregroundStyle(active ? Ink.white : Ink.quiet)
                            .background(active ? Ink.subtle : Color.clear,in:RoundedRectangle(cornerRadius:6))
                            .contentShape(Rectangle())
                    }.buttonStyle(SidebarStyle())
                        .help(mode == .automatic ? "Follow macOS appearance" : mode == .light ? "Light · Clean" : "Dark · "+appearance.darkTheme.rawValue)
                        .accessibilityLabel(mode == .automatic ? "Follow macOS appearance" : mode.rawValue)
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }.padding(3).surface(9,color:Ink.field)
        }.padding(.trailing,4).frame(height:36)
    }
    private var themes:some View {
        VStack(alignment:.leading,spacing:14) {
            Text("Workspace theme").font(.headline)
            LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:14) {
                ForEach(WorkspaceTheme.allCases,id:\.self) { theme in
                    ThemeSample(theme:theme)
                }
            }
            Divider()
            Text("Auto follows macOS using Clean and "+appearance.darkTheme.rawValue+". Choosing a theme turns off Auto.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }.padding(18).frame(width:296).formSurface()
    }
}

private struct ThemeSample:View {
    let theme:WorkspaceTheme
    var body:some View {
        let colors = theme.palette
        let active = Appearance.shared.theme == theme
        Button { Appearance.shared.select(theme) } label: {
            VStack(spacing:7) {
                HStack(spacing:0) {
                    VStack(spacing:5) {
                        RoundedRectangle(cornerRadius:2).fill(Color(rgb:colors.highlight)).frame(height:8)
                        ForEach(0..<3,id:\.self) { _ in
                            Capsule().fill(Color(rgb:colors.quiet).opacity(0.5)).frame(height:3)
                        }
                    }.padding(5).frame(width:33,height:69,alignment:.top).background(Color(rgb:colors.rail))
                    VStack(spacing:6) {
                        HStack {
                            Capsule().fill(Color(rgb:colors.text)).frame(width:30,height:4)
                            Spacer()
                            Capsule().fill(Color(rgb:colors.button)).frame(width:19,height:7)
                        }
                        ForEach(0..<3,id:\.self) { _ in
                            HStack(spacing:6) {
                                RoundedRectangle(cornerRadius:2).fill(Color(rgb:colors.link)).frame(width:8,height:8)
                                Capsule().fill(Color(rgb:colors.quiet).opacity(0.65)).frame(width:34,height:3)
                                Spacer()
                            }
                        }
                    }.padding(8)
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
        font(.system(size:25,weight:.semibold)).tracking(-0.6).foregroundStyle(Ink.white)
    }
    func overline() -> some View {
        font(.system(size:10,weight:.bold)).tracking(1.35).foregroundStyle(Ink.quiet)
    }
}

struct ActionStyle:ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:13,weight:.semibold)).padding(.horizontal,14).frame(height:34)
            .foregroundStyle(primary ? Ink.onPrimary : Ink.white)
            .background(primary ? Ink.primary : Ink.subtle,in:RoundedRectangle(cornerRadius:8,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:8,style:.continuous).strokeBorder(Ink.line).allowsHitTesting(false))
            .brightness(configuration.isPressed ? -0.10 : 0).opacity(enabled ? 1 : 0.48)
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

struct SessionLink:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var session:Session
    var body:some View {
        let active = tabs.selected == session.id.uuidString
        Button { tabs.selected = session.id.uuidString } label: {
            HStack(spacing:12) {
                Image(systemName:"terminal").font(.system(size:17,weight:.regular)).frame(width:20).foregroundStyle(active ? Ink.mint : Ink.quiet)
                Text(session.title).lineLimit(1)
                Spacer()
                Circle().fill(session.phase.color).frame(width:8,height:8)
            }.font(.system(size:15,weight:.regular)).padding(.horizontal,11).frame(height:35).contentShape(Rectangle())
        }.help(session.label).buttonStyle(SidebarStyle()).background(active ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:11))
    }
}

// SF Symbols use the same baseline and stroke weight as the surrounding controls.
private struct SidebarIcon:View {
    let name:String
    let selected:Bool
    var body:some View {
        Image(systemName:name)
            .font(.system(size:15,weight:selected ? .medium : .regular))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(selected ? Ink.mint : Ink.quiet)
            .frame(width:20,height:20).accessibilityHidden(true)
    }
}

struct SiteRail:View {
    @EnvironmentObject var tabs:Tabs
    @FocusState private var focused:Bool
    func link(_ title:String,_ icon:String) -> some View {
        let on = tabs.selected == title
        return Button { tabs.selected = title } label: {
            HStack(spacing:10) {
                SidebarIcon(name:icon,selected:on)
                Text(title).font(.system(size:14,weight:on ? .medium : .regular))
                Spacer()
                if title == "Share" { ShareBadge(share:tabs.sharing) }
                if title == "Port forwarding" {
                    let active = TunnelManager.shared.runs.values.filter { $0.active }
                    if active.contains(where:{ $0.needsReply }) {
                        Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Ink.warning)
                    } else if !active.isEmpty {
                        Text(String(active.count)).font(.caption.bold()).foregroundStyle(Ink.mint)
                    }
                }
            }.padding(.horizontal,11).frame(height:35).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).foregroundStyle(on ? Ink.white : Ink.white.opacity(0.87))
        .background(on ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:9))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Spacer()
                Button { tabs.palette = true } label: { Image(systemName:"command").font(.system(size:15)).frame(width:30,height:30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Command palette · ⌘K").accessibilityLabel("Command palette")
                Button { tabs.railVisible = false } label: { Image(systemName:"sidebar.left").font(.system(size:16)).frame(width:30,height:30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Hide sidebar")
            }.padding(.trailing,4).frame(height:54)
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass")
                TextField("Search connections",text:$tabs.hostSearch,prompt:Text("Search connections").foregroundColor(Ink.quiet)).textFieldStyle(.plain).focused($focused)
                    .onSubmit { tabs.selected = "Connections" }
                    .onChange(of:tabs.searching) { _,searching in if searching { focused = false } }
                    .onChange(of:tabs.hostSearch) { _,_ in if focused { tabs.selected = "Connections" } }
                if !tabs.hostSearch.isEmpty { Button { tabs.hostSearch = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
            }.foregroundStyle(Ink.quiet).font(.system(size:13)).padding(.horizontal,10).frame(height:32)
                .surface(8,color:Ink.field).padding(.horizontal,2).padding(.bottom,17)
            ScrollView(showsIndicators:false) {
                VStack(alignment:.leading,spacing:2) {
                    link("Connections","rectangle.connected.to.line.below")
                    link("Keychain","key")
                    link("Port forwarding","arrow.left.arrow.right")
                    link("Files","folder")
                    link("Share","square.and.arrow.up")
                    link("Activity log","list.bullet.rectangle")
                    link("Account","person.crop.circle")
                    TransferShortcut()
                    HStack {
                        Text("Sessions").font(.system(size:12,weight:.medium))
                        Spacer()
                        NewTabButton()
                    }.foregroundStyle(Ink.quiet).padding(.horizontal,12).padding(.top,16).padding(.bottom,7)
                    if tabs.sessions.isEmpty {
                        Button { tabs.open() } label: { HStack(spacing:10) { SidebarIcon(name:"terminal",selected:false); Text("Local shell"); Spacer() }.font(.system(size:13)).padding(.horizontal,10).frame(height:32).contentShape(Rectangle()) }.buttonStyle(SidebarStyle())
                    }
                    ForEach(tabs.sessions) { session in SessionLink(session:session) }
                    if !tabs.recent.isEmpty { HistoryMenu().padding(.horizontal,12).padding(.top,9) }
                }
            }
            UpdateNotice()
            Divider().padding(.horizontal,5).padding(.vertical,12)
            AppearancePicker().padding(.bottom,10)
        }.padding(.horizontal,12).frame(width:224).background(Ink.rail)
    }
}

struct ChoiceStrip<Value:Hashable>:View {
    let title:String
    @Binding var selection:Value
    let options:[Value]
    let label:(Value)->String
    init(_ title:String,_ selection:Binding<Value>,_ options:[Value],label:@escaping (Value)->String) {
        self.title = title; self._selection = selection; self.options = options; self.label = label
    }
    var body:some View {
        HStack(spacing:3) {
            ForEach(options,id:\.self) { item in
                let selected = item == selection
                Button { selection = item } label: {
                    Text(label(item)).font(.system(size:13,weight:.medium)).lineLimit(1).minimumScaleFactor(0.85)
                        .foregroundStyle(selected ? Ink.mint : Ink.quiet)
                        .frame(maxWidth:.infinity).frame(height:28)
                        .background(selected ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                        .contentShape(Rectangle())
                }.buttonStyle(SidebarStyle()).accessibilityAddTraits(selected ? .isSelected : [])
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
                .background(selected ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct DirectoryHover:ViewModifier {
    @State private var hovering = false
    func body(content:Content) -> some View {
        content.background(hovering ? Ink.white.opacity(0.04) : Color.clear)
            .onHover { hovering = $0 }
    }
}

extension View {
    func directoryPanel() -> some View {
        surface(12).clipShape(RoundedRectangle(cornerRadius:12,style:.continuous))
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
    var body:some View {
        Button {
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(value,forType:.string)
        } label: {
            HStack(spacing:6) {
                Image(systemName:copied ? "checkmark" : "doc.on.doc")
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
            Label(order.rawValue,systemImage:"arrow.up.arrow.down")
        }.menuStyle(.borderlessButton).fixedSize().foregroundStyle(Ink.quiet)
            .help("Sort connections · Drag a row or card to switch to Manual")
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
