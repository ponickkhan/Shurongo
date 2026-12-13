import SwiftUI

private extension Color {
    init(rgb:Int) {
        self.init(.sRGB,red:Double((rgb >> 16) & 255)/255,green:Double((rgb >> 8) & 255)/255,blue:Double(rgb & 255)/255)
    }
}

enum WorkspaceTheme:String,CaseIterable {
    case midnight = "Midnight", lagoon = "Lagoon", graphite = "Graphite", clean = "Clean"
    var palette:Palette {
        switch self {
        case .clean: return Palette(canvas:0xf5f7f9,bar:0xffffff,rail:0xeaf0f3,panel:0xffffff,field:0xf2f5f7,subtle:0xe4ebef,highlight:0xccece7,quiet:0x506173,accent:0x007368,mint:0x00695f)
        case .midnight: return Palette(canvas:0x10131b,bar:0x191e2a,rail:0x272e41,panel:0x1f2634,field:0x141925,subtle:0x2e3648,highlight:0x305254,quiet:0xa8b8cc,accent:0x20a494,mint:0x6be8d1)
        case .lagoon: return Palette(canvas:0x0b171c,bar:0x10232a,rail:0x18363d,panel:0x162c33,field:0x0e2026,subtle:0x24434c,highlight:0x204e60,quiet:0xa3bec6,accent:0x3199bc,mint:0x87dcff)
        case .graphite: return Palette(canvas:0x141517,bar:0x1c1d20,rail:0x28292d,panel:0x232428,field:0x17181c,subtle:0x36373e,highlight:0x524331,quiet:0xb9b8b4,accent:0xc7904d,mint:0xffd298)
        }
    }
}
struct Palette {
    let canvas,bar,rail,panel,field,subtle,highlight,quiet,accent,mint:Int
}
@Observable final class Appearance {
    static let shared = Appearance()
    var theme = WorkspaceTheme(rawValue:UserDefaults.standard.string(forKey:"workspace.theme") ?? "") ?? .midnight {
        didSet { UserDefaults.standard.set(theme.rawValue,forKey:"workspace.theme") }
    }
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
    static var mint:Color { Color(rgb:palette.mint) }
    static var white:Color { Color(rgb:Appearance.shared.theme == .clean ? 0x192c39 : 0xe8edf7) }
    static var line:Color { quiet.opacity(0.17) }
}

struct AppearancePicker:View {
    @State private var visible = false
    var body:some View {
        Button { visible.toggle() } label: {
            HStack(spacing:10) {
                Image(systemName:"paintpalette").frame(width:20)
                Text("Theme").foregroundStyle(Ink.white)
                Spacer()
                Text(Appearance.shared.theme.rawValue).font(.system(size:12))
                Image(systemName:"chevron.up.chevron.down").font(.caption2)
            }.font(.system(size:14)).foregroundStyle(Ink.quiet).padding(.horizontal,12)
                .frame(height:36).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).help("Workspace theme")
        .popover(isPresented:$visible,arrowEdge:.trailing) {
            VStack(alignment:.leading,spacing:12) {
                Text("Workspace theme").font(.headline)
                ForEach(WorkspaceTheme.allCases,id:\.self) { theme in
                    let colors = theme.palette
                    Button { Appearance.shared.theme = theme } label: {
                        HStack(spacing:12) {
                            HStack(spacing:0) {
                                Color(rgb:colors.rail).frame(width:18)
                                VStack(alignment:.leading,spacing:5) {
                                    Capsule().fill(Color(rgb:colors.mint)).frame(width:24,height:4)
                                    Capsule().fill(Color(rgb:colors.quiet)).frame(width:32,height:3)
                                }.padding(8).frame(maxHeight:.infinity).background(Color(rgb:colors.canvas))
                            }.frame(height:39).clipShape(RoundedRectangle(cornerRadius:7))
                            Text(theme.rawValue)
                            Spacer()
                            if Appearance.shared.theme == theme { Image(systemName:"checkmark").foregroundStyle(Ink.mint) }
                        }.padding(6).contentShape(Rectangle())
                    }.buttonStyle(SidebarStyle())
                }
                Divider()
                Text("Press ⌘, to change terminal colors separately.").font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            }.padding(18).frame(width:260).formSurface()
        }
    }
}

extension View {
    func surface(_ radius:CGFloat = 12, color:Color = Ink.panel) -> some View {
        background(RoundedRectangle(cornerRadius:radius).fill(color))
            .overlay(RoundedRectangle(cornerRadius:radius).strokeBorder(Ink.line).allowsHitTesting(false))
    }
    func pageTitle() -> some View {
        font(.system(size:26,weight:.semibold)).tracking(-0.55).foregroundStyle(Ink.white)
    }
    func overline() -> some View {
        font(.system(size:10,weight:.bold)).tracking(1.35).foregroundStyle(Ink.quiet)
    }
}

struct ActionStyle:ButtonStyle {
    var primary = true
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.font(.system(size:14,weight:.medium)).padding(.horizontal,15).frame(height:36)
            .foregroundStyle(primary ? Ink.canvas : Ink.white).surface(9,color:primary ? Ink.mint : Ink.subtle)
            .brightness(configuration.isPressed ? -0.09 : 0).opacity(enabled ? 1 : 0.46)
    }
}
struct SearchBox: View {
    @Binding var text:String
    var hint:String
    var body:some View {
        HStack(spacing:8) {
            Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
            TextField(hint,text:$text).textFieldStyle(.plain)
            if !text.isEmpty { Button { text = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
        }.padding(.horizontal,11).frame(width:202,height:36).surface(9,color:Ink.field)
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
            }.font(.system(size:15,weight:.regular)).padding(.horizontal,13).frame(height:38).contentShape(Rectangle())
        }.help(session.label).buttonStyle(SidebarStyle()).background(active ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:11))
    }
}

// Each drawing uses a 20-point grid. Keep the small highlights at least one point wide.
struct WorkspaceGlyph:View {
    enum Kind { case hosts, keychain, tunnel, files, share, activity }
    let kind:Kind
    let selected:Bool
    var body:some View {
        let face = selected ? Ink.mint : Ink.quiet
        let shadow = selected ? Ink.highlight : Ink.rail
        Canvas { context,_ in
            func fill(_ path:Path,_ opacity:Double = 1) {
                context.fill(path,with:.color(face.opacity(opacity)))
            }
            func line(_ points:[CGPoint],_ color:Color,_ weight:CGFloat = 1.5) {
                var stroke = Path()
                stroke.addLines(points)
                context.stroke(stroke,with:.color(color),style:StrokeStyle(lineWidth:weight,lineCap:.round,lineJoin:.round))
            }
            func dot(_ x:CGFloat,_ y:CGFloat,_ radius:CGFloat,_ color:Color) {
                context.fill(Path(ellipseIn:CGRect(x:x-radius,y:y-radius,width:2*radius,height:2*radius)),with:.color(color))
            }
            switch kind {
            case .hosts:
                for y:CGFloat in [2,11] {
                    fill(Path(roundedRect:CGRect(x:1,y:y,width:18,height:7),cornerRadius:2.5),y == 2 ? 1 : 0.78)
                    dot(4.5,y+3.5,1.25,shadow)
                    line([CGPoint(x:12,y:y+3.5),CGPoint(x:15.5,y:y+3.5)],shadow)
                }
            case .keychain:
                var key = Path()
                key.addEllipse(in:CGRect(x:8,y:1,width:11,height:11))
                key.move(to:CGPoint(x:9,y:7))
                for point in [CGPoint(x:1.5,y:14.5),CGPoint(x:1.5,y:18.5),CGPoint(x:6,y:18.5),
                              CGPoint(x:6,y:16),CGPoint(x:8.5,y:16),CGPoint(x:8.5,y:13.5),CGPoint(x:12,y:10)] {
                    key.addLine(to:point)
                }
                key.closeSubpath()
                fill(key)
                dot(14.5,5.5,1.9,shadow)
                line([CGPoint(x:4,y:15),CGPoint(x:8,y:11)],shadow.opacity(0.55),1)
            case .tunnel:
                var arch = Path()
                arch.move(to:CGPoint(x:2,y:16))
                arch.addLine(to:CGPoint(x:2,y:10))
                arch.addCurve(to:CGPoint(x:18,y:10),control1:CGPoint(x:2,y:-0.5),control2:CGPoint(x:18,y:-0.5))
                arch.addLine(to:CGPoint(x:18,y:16))
                context.stroke(arch,with:.color(face),style:StrokeStyle(lineWidth:2.5,lineCap:.round))
                line([CGPoint(x:6,y:12),CGPoint(x:14,y:12)],face,1.8)
                line([CGPoint(x:11,y:9),CGPoint(x:14,y:12),CGPoint(x:11,y:15)],face,1.8)
            case .files:
                fill(Path(roundedRect:CGRect(x:1,y:3,width:9,height:9),cornerRadius:2),0.72)
                fill(Path(roundedRect:CGRect(x:1,y:5,width:18,height:12),cornerRadius:2.5),0.62)
                line([CGPoint(x:4,y:7),CGPoint(x:16,y:7)],shadow.opacity(0.85),1.5)
                fill(Path(roundedRect:CGRect(x:1,y:8,width:18,height:10),cornerRadius:2.5))
            case .share:
                line([CGPoint(x:5,y:10),CGPoint(x:15,y:4)],face)
                line([CGPoint(x:5,y:10),CGPoint(x:15,y:16)],face)
                for center in [CGPoint(x:5,y:10),CGPoint(x:15,y:4),CGPoint(x:15,y:16)] {
                    dot(center.x,center.y,3.4,face)
                    dot(center.x,center.y,1.8,shadow)
                }
            case .activity:
                fill(Path(roundedRect:CGRect(x:1,y:2,width:18,height:16),cornerRadius:4),0.22)
                line([CGPoint(x:2,y:11),CGPoint(x:6,y:11),CGPoint(x:9,y:5),CGPoint(x:12,y:15),
                      CGPoint(x:14.5,y:9),CGPoint(x:18,y:9)],face,1.8)
            }
        }.frame(width:20,height:20).accessibilityHidden(true)
    }
}

struct SiteRail:View {
    @EnvironmentObject var tabs:Tabs
    @FocusState private var focused:Bool
    func link(_ title:String,_ icon:WorkspaceGlyph.Kind) -> some View {
        let on = tabs.selected == title
        return Button { tabs.selected = title } label: {
            HStack(spacing:13) {
                WorkspaceGlyph(kind:icon,selected:on)
                Text(title).font(.system(size:14,weight:on ? .medium : .regular))
                Spacer()
                if title == "Share" { ShareBadge(share:tabs.sharing) }
                if title == "Port forwarding" {
                    let active = tabs.tunnels.values.filter { $0.phase.active }
                    if active.contains(where:{ $0.needsReply }) {
                        Image(systemName:"exclamationmark.circle.fill").foregroundStyle(Ink.warning)
                    } else if !active.isEmpty {
                        Text(String(active.count)).font(.caption.bold()).foregroundStyle(Ink.mint)
                    }
                }
            }.padding(.horizontal,13).frame(height:38).contentShape(Rectangle())
        }.buttonStyle(SidebarStyle()).foregroundStyle(on ? Ink.white : Ink.white.opacity(0.87))
        .background(on ? Ink.highlight.opacity(0.76) : .clear,in:RoundedRectangle(cornerRadius:9))
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Spacer()
                Button { tabs.railVisible = false } label: { Image(systemName:"sidebar.left").font(.system(size:16)).frame(width:30,height:30).contentShape(Rectangle()) }
                    .buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Hide sidebar")
            }.padding(.trailing,4).frame(height:54)
            HStack(spacing:9) {
                Image(systemName:"magnifyingglass")
                TextField("Search hosts",text:$tabs.hostSearch).textFieldStyle(.plain).focused($focused)
                    .onSubmit { tabs.selected = "Hosts" }
                    .onChange(of:tabs.searching) { _,searching in if searching { focused = false } }
                    .onChange(of:tabs.hostSearch) { _,_ in if focused { tabs.selected = "Hosts" } }
                if !tabs.hostSearch.isEmpty { Button { tabs.hostSearch = "" } label: { Image(systemName:"xmark.circle.fill") }.buttonStyle(.plain) }
            }.foregroundStyle(Ink.quiet).font(.system(size:14)).padding(.horizontal,11).frame(height:35)
                .surface(10,color:Ink.field).padding(.horizontal,2).padding(.bottom,15)
            ScrollView(showsIndicators:false) {
                VStack(alignment:.leading,spacing:2) {
                    link("Hosts",.hosts)
                    link("Keychain",.keychain)
                    link("Port forwarding",.tunnel)
                    link("Files",.files)
                    link("Share",.share)
                    link("Activity log",.activity)
                    TransferShortcut()
                    HStack {
                        Text("Sessions").font(.system(size:12,weight:.semibold))
                        Spacer()
                        NewTabButton()
                    }.foregroundStyle(Ink.quiet).padding(.horizontal,12).padding(.top,16).padding(.bottom,7)
                    if tabs.sessions.isEmpty {
                        Button { tabs.open() } label: { HStack(spacing:13) { Image(systemName:"terminal").frame(width:20).foregroundStyle(Ink.quiet); Text("Local shell"); Spacer() }.font(.system(size:14)).padding(.horizontal,13).frame(height:36).contentShape(Rectangle()) }.buttonStyle(SidebarStyle())
                    }
                    ForEach(tabs.sessions) { session in SessionLink(session:session) }
                    if !tabs.recent.isEmpty { HistoryMenu().padding(.horizontal,12).padding(.top,9) }
                }
            }
            UpdateNotice()
            Divider().padding(.horizontal,5).padding(.vertical,12)
            AppearancePicker().padding(.bottom,10)
        }.padding(.horizontal,13).frame(width:236).background(LinearGradient(colors:[Ink.rail,Ink.bar],startPoint:.topLeading,endPoint:.bottomTrailing))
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
