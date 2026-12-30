import SwiftUI

@MainActor @Observable final class TunnelPanelState {
    let manager:TunnelManager
    private(set) var entries:[Tunnel] = []
    init(_ manager:TunnelManager) { self.manager = manager }

    func reload(keepOrder:Bool = false) {
        let saved = manager.saved()
        let ids = Set(saved.map(\.id))
        let visible = saved.filter { $0.pinned == true || manager.runs[$0.id] != nil }
        let extra = manager.runs.values.map(\.tunnel).filter { !ids.contains($0.id) }
        // Honor the directory's order when opening, but don't move a button
        // under the pointer when a successful start updates recent usage.
        var layout = ConnectionArrangement.decode(UserDefaults.standard.data(forKey:ConnectionArrangement.tunnelStorage))
        var order = UserDefaults.standard.string(forKey:"tunnels.order.v1").flatMap(ConnectionOrder.init(rawValue:)) ?? .manual
        if keepOrder {
            layout.manual = entries.map(\.id)
            order = .manual
        }
        let next = layout.sorted(visible + extra,by:order,title:\.title)
        if entries != next { entries = next }
    }

    enum Action {
        case start, stop, retry, open, stopping
        var switchValue:Bool? {
            switch self {
            case .start: return false
            case .stop: return true
            case .open,.retry,.stopping: return nil
            }
        }
        func title(_ name:String) -> String {
            switch self {
            case .start: return "Start "+name+" until quit"
            case .stop: return "Stop "+name
            case .retry: return "Retry "+name+" until quit"
            case .open: return "Review "+name+" in Port forwarding"
            case .stopping: return "Stopping "+name
            }
        }
    }
    static func action(_ run:TunnelRun?) -> Action {
        guard let run else { return .start }
        if run.isStopping { return .stopping }
        if run.needsReply || run.attention == .login || run.attention == .trust || run.attention == .changed || run.attention == .missing {
            return .open
        }
        if run.active { return .stop }
        return .retry
    }
    func perform(_ action:Action,tunnel:Tunnel,run:TunnelRun?,show:(UUID)->Void) {
        let id = tunnel.id
        guard manager.runs[id] === run,Self.action(run) == action else { return }
        switch action {
        case .stop: manager.stop(id)
        case .start,.retry: manager.start(tunnel,owner:nil,untilQuit:true)
        case .open: show(id)
        case .stopping: break
        }
    }

    // Only offer a browser for common web destinations. Never interpolate
    // a remote hostname or arbitrary saved text into the URL.
    static func webURL(_ tunnel:Tunnel) -> URL? {
        let rule = tunnel.rule
        guard !tunnel.database,!tunnel.checksMySQL,rule.kind == .local,
              let local = UInt16(rule.listen),local > 0 else { return nil }
        let scheme:String
        switch rule.port {
        case "80","3000","5173","8000","8080": scheme = "http"
        case "443","8443": scheme = "https"
        default: return nil
        }
        return URL(string:scheme+"://127.0.0.1:"+String(local)+"/")
    }
}

struct TunnelPanel:View {
    let state:TunnelPanelState
    let show:(UUID?)->Void
    @State private var expanded:UUID?
    @ObservedObject private var alerts = TunnelAlerts.shared

    @State private var query = ""
    private var filtered:[Tunnel] {
        let term = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !term.isEmpty else { return state.entries }
        let hosts = state.manager.hosts()
        return state.entries.filter { tunnel in
            tunnel.matches(term,host:tunnel.server ?? hosts.first { $0.id == tunnel.hostID })
        }
    }
    private var rows:some View {
        let items = filtered
        return VStack(spacing:0) {
            if items.isEmpty {
                Text("No matching tunnels").foregroundStyle(Ink.quiet).padding(.vertical,22)
            }
            ForEach(items) { tunnel in
                if items.first?.id != tunnel.id { Divider().padding(.leading,56).padding(.trailing,16) }
                TunnelShortcut(tunnel:tunnel,state:state,expanded:$expanded,show:show)
            }
        }.frame(maxWidth:.infinity)
    }
    var body:some View {
        let connected = state.manager.runs.values.filter { $0.running }.count
        let attention = state.manager.runs.values.filter { $0.attention != nil || $0.needsReply }.count
        VStack(spacing:0) {
            HStack(spacing:9) {
                WorkspaceGlyph(name:"arrow.left.arrow.right",size:18,selected:true)
                Text("Tunnels").font(.system(size:14,weight:.semibold))
                Text("\(connected) connected").monospacedDigit().foregroundStyle(connected > 0 ? Ink.live : Ink.quiet).lineLimit(1).layoutPriority(1)
                if attention > 0 {
                    Label(String(attention),systemImage:"exclamationmark.triangle").fixedSize()
                        .foregroundStyle(Ink.warning).accessibilityLabel("\(attention) need attention")
                }
                Spacer()
                RowAction("Manage tunnels","arrow.up.forward.app",size:28) { show(nil) }
                TunnelAlertMenu()
                Menu {
                    Button("Quit Shurongo") { NSApp.terminate(nil) }
                } label: { Image(systemName:"ellipsis").frame(width:26,height:26) }
                    .rowOptions("Tunnels")
            }.font(.callout).padding(.horizontal,16).padding(.vertical,10)
            if !alerts.warning.isEmpty {
                Text(alerts.warning).font(.callout).foregroundStyle(Ink.warning)
                    .fixedSize(horizontal:false,vertical:true).padding(.horizontal,14).padding(.bottom,10)
            }
            if state.entries.count > 5 || !query.isEmpty {
                HStack(spacing:7) {
                    Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
                    TextField("Find by name, host or port",text:$query).textFieldStyle(.plain)
                    if !query.isEmpty { RowAction("Clear search","xmark.circle.fill",size:22) { query = "" } }
                }.padding(.horizontal,10).frame(height:31).surface(8,color:Ink.field)
                    .padding(.horizontal,13).padding(.bottom,10)
            }
            Divider()
            ViewThatFits(in:.vertical) {
                rows.fixedSize(horizontal:false,vertical:true)
                ScrollView { rows }.frame(height:376)
            }.frame(maxHeight:376).fixedSize(horizontal:false,vertical:true)
            Color.clear.frame(height:5)
        }.frame(width:394).foregroundStyle(Ink.white).background(Ink.bar)
            .environment(\.colorScheme,Appearance.shared.theme.isLight ? .light : .dark)
    }
}

private struct TunnelShortcut:View {
    let tunnel:Tunnel
    let state:TunnelPanelState
    @Binding var expanded:UUID?
    let show:(UUID?)->Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var hovered = false
    private var isOpen:Bool { expanded == tunnel.id }
    private var remote:Bool { tunnel.rule.kind == .remote }
    private var title:String { tunnel.title.safeDisplay }

    var body:some View {
        let run = state.manager.runs[tunnel.id]
        let primary = TunnelPanelState.action(run)
        let issue = run?.attention != nil || run?.needsReply == true
        let color = issue ? Ink.warning : run?.running == true ? Ink.live : Ink.quiet
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:6) {
                summary(run?.status ?? "Stopped",color:color)
                if !remote { CopyValueButton(value:tunnel.endpoint,label:"Copy "+tunnel.endpoint,iconOnly:true) }
                TunnelControl(operation:primary,hint:primary.title(title)) {
                    state.perform(primary,tunnel:tunnel,run:run,show:show)
                }.disabled(primary == .stopping)
            }.frame(height:42)
            if isOpen { details(run).transition(reduced ? .identity : .opacity.combined(with:.move(edge:.top))) }
        }.padding(.horizontal,8).padding(.vertical,Ink.carbon ? 6 : 9)
            .background {
                if isOpen { WorkspaceSelection(radius:12) }
                else { RoundedRectangle(cornerRadius:12).fill(Ink.white.opacity(hovered ? 0.05 : 0)) }
            }
            .onHover { hovered = $0 }
            .animation(reduced ? nil : .easeOut(duration:0.12),value:hovered)
            .padding(.horizontal,6).padding(.vertical,1)
    }

    private func summary(_ status:String,color:Color) -> some View {
        let label = [title,tunnel.listenerLabel,status].joined(separator:" · ")
        return Button {
            withAnimation(reduced ? nil : .easeInOut(duration:0.16)) { expanded = isOpen ? nil : tunnel.id }
        } label: {
            HStack(spacing:10) {
                TunnelGlyph(tunnel:tunnel,connected:state.manager.runs[tunnel.id]?.running == true)
                VStack(alignment:.leading,spacing:4) {
                    HStack(spacing:5) {
                        Text(verbatim:title).font(.system(size:13,weight:.semibold)).truncationMode(.middle)
                        Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold))
                            .foregroundStyle(Ink.quiet).rotationEffect(.degrees(isOpen ? 90 : 0))
                    }
                    HStack(spacing:5) {
                        Circle().fill(status == "Stopped" ? .clear : color).frame(width:6,height:6)
                            .overlay(Circle().strokeBorder(color,lineWidth:1))
                        Text(status).foregroundStyle(color).fixedSize().padding(.trailing,3)
                        Text((remote ? "Server " : "")+tunnel.listenerLabel).monospaced()
                            .monospacedDigit().foregroundStyle(Ink.quiet).truncationMode(.middle)
                    }.font(.system(size:11.5))
                }.lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title+" · "+(isOpen ? "Hide details" : "Show details"))
            .accessibilityLabel(label).accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }

    private func details(_ run:TunnelRun?) -> some View {
        let via = tunnel.server ?? state.manager.hosts().first { $0.id == tunnel.hostID }
        return VStack(alignment:.leading,spacing:8) {
            Grid(alignment:.leading,horizontalSpacing:12,verticalSpacing:6) {
                GridRow {
                    Text("Via").foregroundStyle(Ink.quiet)
                    Text(via?.title.safeDisplay ?? "Missing SSH host").lineLimit(1).truncationMode(.middle)
                        .help(via?.title.safeDisplay ?? "Missing SSH host")
                }
                GridRow {
                    Text(remote ? "On Mac" : "Target").foregroundStyle(Ink.quiet)
                    Text(tunnel.destinationLabel.safeDisplay).monospaced().lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled).help(tunnel.destinationLabel.safeDisplay)
                }
            }
            if let detail = run?.detail { Text(detail).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true) }
            if let report = run?.report {
                Text(report.label+" · "+report.date.formatted(date:.abbreviated,time:.standard))
                    .foregroundStyle(report.result == .greeting ? Ink.live : Ink.warning)
            }
            if run?.active == true {
                Text(run?.owner == nil || tunnel.keepRunning == true ? "Runs until stopped or Shurongo quits." : "Stops with its workspace.")
                    .foregroundStyle(Ink.quiet)
            } else { Text("Start here to keep it running until stopped or quit.").foregroundStyle(Ink.quiet) }
            HStack(spacing:10) {
                RowAction("Show in Port forwarding","arrow.up.forward.app",size:26) { show(tunnel.id) }
                Spacer(minLength:0)
                if let run,run.running {
                    if tunnel.checksMySQL {
                        RowAction(run.checking ? "Checking…" : "Check MySQL greeting","waveform.path.ecg",size:26) { state.manager.check(tunnel.id) }
                            .disabled(run.checking)
                    } else if let url = TunnelPanelState.webURL(tunnel) {
                        RowAction("Open in browser","safari",size:26) {
                            guard state.manager.runs[tunnel.id] === run,run.running else { return }
                            NSWorkspace.shared.open(url)
                        }.help(url.absoluteString)
                    }
                }
            }.controlSize(.small)
        }.font(.callout).padding(11).frame(maxWidth:.infinity,alignment:.leading).surface(10,color:Ink.field)
    }
}
