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

    enum Action:String {
        case start = "play.fill", stop = "stop.fill", retry = "arrow.clockwise"
        case open = "person.crop.circle", stopping = "ellipsis"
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

    private var rows:some View {
        VStack(spacing:0) {
            ForEach(state.entries) { tunnel in
                if state.entries.first?.id != tunnel.id { Divider().padding(.horizontal,12) }
                TunnelShortcut(tunnel:tunnel,state:state,expanded:$expanded,show:show)
            }
        }
    }
    var body:some View {
        let connected = state.manager.runs.values.filter { $0.running }.count
        VStack(spacing:0) {
            HStack(spacing:8) {
                Text("Port forwarding").font(.system(size:14,weight:.semibold))
                Text("\(connected) connected").font(.caption).foregroundStyle(Ink.quiet)
                Spacer()
                TunnelAlertMenu()
            }.padding(.horizontal,15).padding(.vertical,8)
            if !alerts.warning.isEmpty {
                Text(alerts.warning).font(.callout).foregroundStyle(Ink.warning)
                    .fixedSize(horizontal:false,vertical:true).padding(.horizontal,14).padding(.bottom,10)
            }
            Divider()
            ViewThatFits(in:.vertical) {
                rows.fixedSize(horizontal:false,vertical:true)
                ScrollView { rows }.frame(height:360)
            }.frame(maxHeight:360).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack(spacing:8) {
                Button { show(nil) } label: {
                    Label("Manage tunnels",systemImage:"macwindow").font(.callout.weight(.medium))
                }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                Spacer()
                RowAction("Quit Shurongo","power",size:26) { NSApp.terminate(nil) }.foregroundStyle(Ink.quiet)
            }.padding(.horizontal,15).padding(.vertical,8)
        }.frame(width:366).foregroundStyle(Ink.white).background(Ink.bar)
            .environment(\.colorScheme,Appearance.shared.theme.isLight ? .light : .dark)
    }
}

private struct TunnelShortcut:View {
    let tunnel:Tunnel
    let state:TunnelPanelState
    @Binding var expanded:UUID?
    let show:(UUID?)->Void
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
                RowAction(primary.title(title),primary.rawValue,size:32) {
                    state.perform(primary,tunnel:tunnel,run:run,show:show)
                }.foregroundStyle(issue ? Ink.warning : primary == .stop ? Ink.white : Ink.mint)
                    .background(primary == .stop ? Ink.subtle : Ink.highlight,in:Circle())
                    .disabled(primary == .stopping)
            }.frame(height:40)
            if isOpen { details(run) }
        }.padding(.horizontal,14).padding(.vertical,9)
    }

    private func summary(_ status:String,color:Color) -> some View {
        let label = [title,tunnel.listenerLabel,status].joined(separator:" · ")
        return Button { expanded = isOpen ? nil : tunnel.id } label: {
            HStack(spacing:9) {
                Image(systemName:isOpen ? "chevron.down" : "chevron.right")
                    .font(.system(size:10,weight:.semibold)).frame(width:12).foregroundStyle(Ink.quiet)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).font(.system(size:13,weight:.medium)).truncationMode(.middle)
                    HStack(spacing:5) {
                        Circle().fill(color).frame(width:6,height:6)
                        Text(status).foregroundStyle(color)
                        Text("·  "+(remote ? "Server " : "")+tunnel.listenerLabel)
                            .monospacedDigit().foregroundStyle(Ink.quiet)
                    }.font(.system(size:11.5))
                }.lineLimit(1)
            }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help(title+" · "+(isOpen ? "Hide details" : "Show details"))
            .accessibilityLabel(label)
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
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
                Button("Show in app") { show(tunnel.id) }
                Spacer(minLength:0)
                if let run,run.running {
                    if tunnel.checksMySQL {
                        Button(run.checking ? "Checking…" : "Check MySQL") { state.manager.check(tunnel.id) }
                            .disabled(run.checking)
                    } else if let url = TunnelPanelState.webURL(tunnel) {
                        Button("Open in browser") {
                            guard state.manager.runs[tunnel.id] === run,run.running else { return }
                            NSWorkspace.shared.open(url)
                        }.help(url.absoluteString)
                    }
                }
            }.controlSize(.small)
        }.font(.callout).padding(11).frame(maxWidth:.infinity,alignment:.leading).surface(10,color:Ink.field)
    }
}
