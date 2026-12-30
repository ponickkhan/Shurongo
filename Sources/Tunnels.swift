import SwiftUI

struct TunnelEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State var draft:Tunnel
    let hosts:[Host]
    let usedPorts:Set<UInt16>
    let existing:Bool
    let copying:Bool
    @FocusState private var nameFocused:Bool
    let save:(Tunnel,Bool)throws->Void
    @State private var issue = ""
    @State private var manual = false
    @State private var address = ""
    @State private var user = ""
    @State private var port = ""
    @State private var identity:UUID?
    private var selected:Host? { hosts.first { $0.id == draft.hostID } }
    private var service:Binding<String> {
        Binding(get:{ draft.database ? "Database" : "Custom" },set:{ mode in
            draft.database = mode == "Database"
            if draft.database { draft.rule.kind = .local }
        })
    }
    private func preset(_ title:String,_ port:String) -> some View {
        Button {
            if draft.rule.listen.isEmpty || draft.rule.listen == Tunnel.suggestedPort(for:draft.rule.port,excluding:usedPorts) {
                draft.rule.listen = Tunnel.suggestedPort(for:port,excluding:usedPorts)
            }
            draft.rule.port = port
            if port != "3306" { draft.check = nil }
        } label: {
            Text(title).font(.system(size:12,weight:.medium))
                .padding(.horizontal,10).frame(height:28)
                .foregroundStyle(draft.rule.port == port ? Ink.mint : Ink.quiet)
                .background(draft.rule.port == port ? Ink.highlight : Ink.subtle,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(draft.rule.port == port ? .isSelected : [])
    }
    private var database:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                preset("PostgreSQL","5432")
                preset("MySQL","3306")
                preset("SQL Server","1433")
                preset("Redis","6379")
            }
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:6) {
                    Text("Mac port")
                    TextField("15432",text:$draft.rule.listen)
                }.frame(width:85)
                Image(systemName:"arrow.right").foregroundStyle(Ink.quiet).padding(.top,21)
                VStack(alignment:.leading,spacing:6) {
                    Text("Database host")
                    TextField("db.internal",text:$draft.rule.destination)
                }
                VStack(alignment:.leading,spacing:6) {
                    Text("Database port")
                    TextField("5432",text:$draft.rule.port)
                }.frame(width:112)
            }
            Text("Use localhost for a database on the SSH server, or enter its private address.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)

        }
    }
    private func option(_ key:WritableKeyPath<Tunnel,Bool?>) -> Binding<Bool> {
        Binding(get:{ draft[keyPath:key] == true },set:{ draft[keyPath:key] = $0 })
    }
    private var behavior:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("While Shurongo is open").font(.headline)
                Spacer()
                Toggle("Pin to menu bar",isOn:option(\.pinned)).help("Show this tunnel in the menu bar even when stopped")
            }
            Toggle("Keep running after window closes",isOn:option(\.keepRunning))
            Toggle("Reconnect after network loss",isOn:option(\.reconnect))
                .help("Try the same port up to five times. Sign-in may still be required.")
            if draft.rule.kind == .local {
                Divider()
                Picker("Manual destination check",selection:Binding(get:{ draft.check },set:{ draft.check = $0 })) {
                    Text("None").tag(Tunnel.Check?.none)
                    Text("MySQL").tag(Tunnel.Check?.some(.mysql))
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.toggleStyle(.checkbox).padding(13).surface(10,color:Ink.field)
    }
    private var serverForm:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Label("SSH server",systemImage:"server.rack").font(.headline)
                Spacer()
                if !hosts.isEmpty {
                    ChoiceStrip("SSH server",$manual,[false,true]) { $0 ? "Enter address" : "Saved host" }.frame(width:238)
                }
            }
            if manual {
                HStack(spacing:10) {
                    TextField("Hostname, IP or SSH alias",text:$address).accessibilityLabel("SSH server address")
                    TextField("User",text:$user).accessibilityLabel("SSH username").frame(width:112)
                    TextField("Port",text:$port).accessibilityLabel("SSH server port").frame(width:72)
                }
                IdentityPicker(selected:$identity,fallback:"Use SSH configuration or password")
                Text("Only saved with this tunnel. Blank user and port use your SSH defaults.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            } else {
                Picker("SSH host",selection:$draft.hostID) {
                    if selected == nil { Text("Choose a host").tag(draft.hostID) }
                    ForEach(hosts) { host in
                        Text(host.name.isEmpty ? host.address : host.title+" · "+host.address).tag(host.id)
                    }
                }.labelsHidden().controlSize(.large).frame(maxWidth:.infinity,alignment:.leading)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(copying ? "Duplicate tunnel" : existing ? "Edit tunnel" : "New tunnel").font(.system(size:21,weight:.semibold))
                Spacer()
                ChoiceStrip("Tunnel type",service,["Database","Custom"]) { $0 }.frame(width:192)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:11) {
                    TextField("Tunnel name (optional)",text:$draft.name).accessibilityLabel("Tunnel name").focused($nameFocused)
                    serverForm
                    Divider()
                    if draft.database { database }
                    else { ForwardEditor(rule:$draft.rule) }
                    behavior
                }.padding(2)
            }.frame(maxHeight:manual ? 510 : 444).scrollBounceBehavior(.basedOnSize)
            PortAdvice(rule:$draft.rule,used:usedPorts)
            HStack(spacing:9) {
                Text(draft.listenerLabel)
                Image(systemName:"arrow.right").accessibilityHidden(true)
                Text(draft.destinationLabel).truncationMode(.middle)
            }.font(.system(size:12,design:.monospaced)).lineLimit(1).foregroundStyle(Ink.quiet)
            if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Spacer()
                if copying {
                    SaveCopyActions(startTitle:"Save & Start",commit:commit)
                } else {
                    Button("Save") { commit(false) }.buttonStyle(ActionStyle(primary:false))
                    Button("Save & Start") { commit(true) }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width:568).formSurface()
        .onAppear {
            if copying { nameFocused = true }
            manual = draft.server != nil || hosts.isEmpty
            if let server = draft.server {
                address = server.hostname
                user = server.username
                port = server.port
                identity = server.identityID
            }
        }
    }
    private func commit(_ start:Bool) {
        do {
            var updated = draft
            if updated.rule.kind != .local { updated.check = nil }
            updated.name = updated.name.trimmingCharacters(in:.whitespacesAndNewlines)
            updated.rule.destination = updated.rule.destination.trimmingCharacters(in:.whitespacesAndNewlines)
            if manual {
                var server = draft.server ?? Host()
                if server.identityID != identity { server.keyPath = nil; server.keychain = nil }
                server.identityID = identity
                try server.setEndpoint(address,username:user,port:port)
                updated.server = server
                updated.hostID = server.id
            } else { updated.server = nil }
            try save(updated,start)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct TunnelWelcome:View {
    let database:()->Void
    let custom:()->Void
    var body:some View {
        VStack(spacing:16) {
            HStack(spacing:14) {
                Image(systemName:"laptopcomputer")
                Image(systemName:"arrow.right").font(.callout).foregroundStyle(Ink.quiet)
                Image(systemName:"server.rack")
                Image(systemName:"arrow.right").font(.callout).foregroundStyle(Ink.quiet)
                Image(systemName:"cylinder.split.1x2")
            }.font(.system(size:23)).foregroundStyle(Ink.symbol).accessibilityHidden(true)
            Text("Create your first tunnel").font(.system(size:20,weight:.semibold))
            Text("Reach a database or private service through SSH. Choose a saved connection or enter a server address.")
                .foregroundStyle(Ink.quiet).lineSpacing(3).frame(maxWidth:380).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {
                Button("Database tunnel",action:database).buttonStyle(ActionStyle())
                Button("Custom tunnel",action:custom).buttonStyle(ActionStyle(primary:false))
            }.padding(.top,4)
        }.centeredPlaceholder()
    }
}

// Shared by the project list, the tunnel directory and the status item.
struct TunnelGlyph: View {
    let tunnel:Tunnel
    var size:CGFloat = 32
    private var symbol:String {
        if tunnel.rule.kind == .dynamic { return "network" }
        if tunnel.rule.kind == .remote { return "arrow.up.right.square" }
        if tunnel.database { return "cylinder.split.1x2" }
        return TunnelPanelState.webURL(tunnel) == nil ? "arrow.left.arrow.right" : "globe"
    }
    var connected = false
    var body:some View {
        let tile = RoundedRectangle(cornerRadius:size*0.31,style:.continuous)
        WorkspaceGlyph(name:symbol,size:size*0.64,selected:connected)
            .frame(width:size,height:size)
            .background(tile.fill(connected ? Ink.mint.opacity(0.10) : Ink.white.opacity(0.04)))
            .overlay(tile.strokeBorder(connected ? Ink.mint.opacity(0.22) : Ink.line,lineWidth:0.65))
            .accessibilityHidden(true)
    }
}

// The manager owns the state. A confirmation, denied login or late callback
// must never leave an optimistic local switch showing a connection.
struct TunnelControl:View {
    let operation:TunnelPanelState.Action
    let hint:String
    let action:()->Void

    var body:some View {
        Group {
            if let current = operation.switchValue {
                Toggle(hint,isOn:Binding(get:{ current },set:{ next in
                    if next != current { action() }
                })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Ink.live)
                    .accessibilityLabel(hint)
            } else if operation == .stopping {
                ProgressView().controlSize(.small).accessibilityLabel(hint)
            } else {
                RowAction(hint,operation == .retry ? "arrow.clockwise" : "person.crop.circle",action:action)
                    .foregroundStyle(Ink.warning)
            }
        }.frame(width:36,height:34).help(hint)
    }
}

private struct TunnelRoute:View {
    let tunnel:Tunnel
    private var remote:Bool { tunnel.rule.kind == .remote }
    var body:some View {
        VStack(alignment:.leading,spacing:3) {
            HStack(spacing:5) {
                Image(systemName:remote ? "server.rack" : "laptopcomputer").frame(width:16)
                    .foregroundStyle(Ink.quiet).accessibilityLabel(remote ? "On server" : "On this Mac")
                Text(verbatim:tunnel.listenerLabel.safeDisplay).monospaced().textSelection(.enabled)
                if !remote { CopyValueButton(value:tunnel.endpoint,label:"Copy local address",iconOnly:true) }
            }.frame(height:21)
            HStack(spacing:5) {
                Image(systemName:"arrow.turn.down.right").frame(width:16).accessibilityHidden(true)
                Text(verbatim:(remote ? "Mac · " : "")+tunnel.destinationLabel.safeDisplay)
                    .monospaced().textSelection(.enabled).help(tunnel.destinationLabel.safeDisplay)
            }.foregroundStyle(Ink.quiet)
        }.lineLimit(1).truncationMode(.middle).font(.system(size:12.5)).frame(maxWidth:.infinity,alignment:.leading)
    }
}

// Keep the listening address, direction and target in reading order. Use
// the two-line route on narrow windows, cards and project overview rows.
private struct InlineTunnelRoute:View {
    let tunnel:Tunnel
    private var remote:Bool { tunnel.rule.kind == .remote }
    var body:some View {
        HStack(spacing:6) {
            HStack(spacing:2) {
                Text(verbatim:(remote ? "Server " : "")+tunnel.listenerLabel.safeDisplay)
                    .textSelection(.enabled).fixedSize()
                if !remote { CopyValueButton(value:tunnel.endpoint,label:"Copy local address",iconOnly:true) }
            }.frame(width:145,alignment:.leading)
            Image(systemName:"arrow.right").font(.system(size:11)).foregroundStyle(Ink.quiet)
            Text(verbatim:(remote ? "Mac · " : "")+tunnel.destinationLabel.safeDisplay)
                .truncationMode(.middle).foregroundStyle(Ink.quiet).help(tunnel.destinationLabel.safeDisplay)
        }.font(.system(size:12,design:.monospaced)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct TunnelRow:View {
    let tunnel:Tunnel
    let host:Host?
    let edit:()->Void
    enum Context {
        case directory(duplicate:()->Void,remove:()->Void)
        case project(ProjectLink)
    }
    let context:Context
    var card = false
    @State private var stoppingShared:TunnelRun?
    @State private var showingRoute = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var tabs:Tabs
    private var run:TunnelRun? { TunnelManager.shared.runs[tunnel.id] }
    private var status:String {
        if run?.needsReply == true { return "Sign in" }
        if host == nil && run?.active != true { return "Missing host" }
        return run?.status ?? "Stopped"
    }
    private var stateColor:Color {
        if run?.needsReply == true || run?.attention != nil || host == nil { return Ink.warning }
        return run?.running == true ? Ink.live : Ink.quiet
    }
    @ViewBuilder private var actions:some View {
        if run?.attention != nil {
            Button("Dismiss issue") { TunnelManager.shared.clearInactive(tunnel.id) }
        }
        switch context {
        case .directory(let duplicate,let remove):
            Button("Edit tunnel…",action:edit).disabled(run?.active == true)
            Button("Duplicate tunnel…",action:duplicate)
            Button("Delete saved tunnel…",role:.destructive,action:remove)
        case .project:
            Button("Show in Port forwarding") { tabs.showTunnel(tunnel.id) }
            Button("Edit project tunnels…",action:edit)
        }
    }
    private var control:some View {
        HStack(spacing:8) {
            if let run,run.active {
                let verb = run.isStopping ? "Stopping " : run.running ? "Stop tunnel " : "Cancel connection to "
                TunnelControl(operation:run.isStopping ? .stopping : .stop,hint:verb+tunnel.title) {
                    guard self.run === run,run.active,!run.isStopping else { return }
                    if run.owner != tabs.workspaceID { stoppingShared = run }
                    else { TunnelManager.shared.stop(tunnel.id) }
                }
            } else if host == nil {
                RowAction("Edit tunnel "+tunnel.title,"pencil",size:34,action:edit)
            } else {
                let retry = run?.attention != nil
                TunnelControl(operation:retry ? .retry : .start,
                              hint:(retry ? "Retry tunnel " : "Start tunnel ")+tunnel.title) {
                    guard run?.active != true else { return }
                    if case .project(let link) = context {
                        guard tabs.projectTunnels.contains(link),let latest = ProjectCatalog.current().tunnel(link) else {
                            tabs.issue = "The saved tunnel changed. Review it in Edit project tunnels."
                            return
                        }
                        tabs.startTunnel(latest)
                    } else { tabs.startTunnel(tunnel) }
                }.foregroundStyle(Ink.mint)
            }
            Menu { actions } label: { Image(systemName:"ellipsis").frame(width:26,height:26) }
                .rowOptions(tunnel.title)
        }.fixedSize()
    }
    private var identity:some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { showingRoute.toggle() }
        } label: {
            service.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .help(showingRoute ? "Hide route" : "Show full route for "+tunnel.title.safeDisplay)
            .accessibilityValue(showingRoute ? "Expanded" : "Collapsed")
    }
    private var service:some View {
        HStack(spacing:10) {
            Image(systemName:"chevron.right").font(.system(size:9,weight:.semibold))
                .foregroundStyle(Ink.quiet).rotationEffect(.degrees(showingRoute ? 90 : 0))
                .accessibilityHidden(true)
            TunnelGlyph(tunnel:tunnel,size:Ink.carbon ? 27 : 31,connected:run?.running == true)
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:5) {
                    Text(verbatim:tunnel.title.safeDisplay).font(.system(size:Ink.carbon ? 13 : 14,weight:.semibold)).help(tunnel.title.safeDisplay)
                    if tunnel.pinned == true { marker("pin.fill","Pinned to menu bar") }
                    if tunnel.keepRunning == true { marker("macwindow","Keep running") }
                    if tunnel.reconnect == true { marker("arrow.clockwise","Auto reconnect") }
                }
                Text(host.map { "Via "+$0.title.safeDisplay } ?? "Choose an SSH host")
                    .font(.system(size:12.5)).foregroundStyle(host == nil ? Ink.warning : Ink.quiet)
                    .help(host?.address ?? "Edit the tunnel to choose a server.")
            }.lineLimit(1).truncationMode(.middle)
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
    private func marker(_ symbol:String,_ title:String) -> some View {
        Image(systemName:symbol).font(.system(size:11)).foregroundStyle(Ink.quiet)
            .fixedSize().help(title).accessibilityLabel(title)
    }
    private var state:some View {
        HStack(spacing:6) {
            if run?.needsReply == true || run?.attention != nil || host == nil {
                Image(systemName:"exclamationmark.circle").foregroundStyle(stateColor)
            } else if run?.active == true && run?.running != true {
                ProgressView().controlSize(.mini)
            } else {
                Circle().fill(run?.running == true ? stateColor : .clear).frame(width:6,height:6)
                    .overlay(Circle().strokeBorder(stateColor,lineWidth:1))
            }
            Text(status).font(.system(size:12,weight:.medium)).foregroundStyle(stateColor).help(status)
        }.fixedSize(horizontal:true,vertical:false).accessibilityElement(children:.ignore)
            .accessibilityLabel(run?.running == true ? status : "SSH "+status)
    }
    private var compact:some View {
        VStack(alignment:.leading,spacing:10) {
            identity
            TunnelRoute(tunnel:tunnel)
            HStack { state; Spacer(minLength:4); control }
        }
    }
    private var routeDetails:some View {
        let remote = tunnel.rule.kind == .remote
        return VStack(alignment:.leading,spacing:8) {
            DetailLine(label:remote ? "On server" : "On this Mac",value:tunnel.listenerLabel.safeDisplay,monospaced:true)
            DetailLine(label:"SSH host",value:host?.title.safeDisplay ?? "Missing SSH host")
            DetailLine(label:remote ? "On this Mac" : "Destination",value:tunnel.destinationLabel.safeDisplay,monospaced:true)
            if let run,run.active {
                Text(run.owner == nil || tunnel.keepRunning == true ? "Runs until stopped or Shurongo quits." : "Stops with its workspace.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            }
        }.padding(12).background { WorkspaceSelection(radius:12) }
    }
    @ViewBuilder private var summary:some View {
        if card { compact }
        else {
            ViewThatFits(in:.horizontal) {
                if Ink.studio {
                    HStack(spacing:12) {
                        identity.frame(width:228,alignment:.leading)
                        InlineTunnelRoute(tunnel:tunnel).frame(minWidth:330)
                        state.frame(minWidth:112,alignment:.leading)
                        control
                    }.frame(height:Ink.carbon ? 40 : 48)
                }
                HStack(spacing:14) {
                    identity.frame(minWidth:192)
                    TunnelRoute(tunnel:tunnel).frame(minWidth:184)
                    state.frame(minWidth:105,alignment:.leading)
                    control
                }.frame(height:48)
                compact
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            summary.contentShape(Rectangle()).contextMenu { actions }
            if showingRoute { routeDetails.transition(.opacity) }
            if let run,run.active,run.owner != tabs.workspaceID {
                Text(run.owner == nil ? "Running in the menu bar" : "Shared with another workspace")
                    .font(.callout).foregroundStyle(Ink.quiet)
            }
            if let run,let child = run.child,child.phase == .starting,!run.recovering {
                SSHStatus(run:child,compact:true).id(child.id).padding(.leading,card ? 0 : 45)
            }
            if let detail = run?.detail {
                Label(detail,systemImage:run?.attention != nil ? "exclamationmark.circle" : "clock")
                    .foregroundStyle(run?.attention != nil ? Ink.warning : Ink.quiet)
                    .font(.callout).fixedSize(horizontal:false,vertical:true).padding(.leading,card ? 0 : 45)
            }
            if tunnel.checksMySQL,run?.running == true || run?.report != nil {
                HStack {
                    VStack(alignment:.leading,spacing:3) {
                        if let report = run?.report {
                            Text(report.label).foregroundStyle(report.result == .greeting ? Ink.live : Ink.warning)
                            Text(report.date.formatted(date:.abbreviated,time:.standard)).foregroundStyle(Ink.quiet)
                        } else {
                            Text(run?.checking == true ? "Waiting for MySQL…" : "MySQL · Not checked").foregroundStyle(Ink.quiet)
                        }
                    }
                    Spacer()
                    RowAction("Check MySQL for "+tunnel.title+" · Read the server greeting once without signing in. The server may log this connection.","waveform.path.ecg") {
                        TunnelManager.shared.check(tunnel.id)
                    }.disabled(run?.running != true || run?.checking == true)
                }.font(.system(size:12.5)).padding(.leading,card ? 0 : 45)
            }
        }.padding(.horizontal,Ink.carbon && !card ? 10 : 16)
            .padding(.vertical,Ink.carbon && !card ? 10 : 14).modifier(DirectoryHover())
        .alert("Stop shared tunnel?",isPresented:Binding(get:{ stoppingShared != nil },set:{ if !$0 { stoppingShared = nil } }),presenting:stoppingShared) { pending in
            Button("Cancel",role:.cancel) {}
            Button("Stop tunnel",role:.destructive) {
                if run === pending { TunnelManager.shared.stop(tunnel.id) }
            }
        } message: { _ in Text("Stopping “"+tunnel.title+"” disconnects everyone using this tunnel on this Mac. The saved rule stays available.") }
    }
}

struct SSHStatus:View {
    let run:SSHRun
    var compact = false
    @State private var response = ""
    @State private var updateSaved = false
    private var color:Color {
        if run.needsReply || run.phase == .failed { return Ink.warning }
        return run.phase == .running ? Ink.mint : Ink.quiet
    }
    private func submit() {
        run.reply(response,updateSaved:updateSaved)
        updateSaved = false
        response = ""
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            if run.confirmHost {
                Label("Verify server identity",systemImage:"checkmark.shield")
                    .font(.headline)
                if run.passwordPendingTrust {
                    Text("Shurongo will use your password after you trust this server.")
                        .font(.callout)
                }
                Text("Compare the fingerprint below with the one from your server administrator. Cancel if it differs or you’re unsure.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            } else if !compact {
                HStack(spacing:8) {
                    Circle().fill(color).frame(width:7,height:7)
                    Text(run.needsReply ? "SSH needs your response" : run.phase.rawValue).foregroundStyle(color)
                    if run.phase == .starting && !run.needsReply { ConnectionBar().frame(maxWidth:200) }
                }.font(.system(size:13,weight:.medium))
            } else if run.phase == .starting && !run.needsReply {
                ConnectionBar().frame(maxWidth:220)
            }
            if !run.message.isEmpty && (run.phase == .starting || run.phase == .failed) {
                Text(run.message.trimmingCharacters(in:.whitespacesAndNewlines)).font(.system(size:12,design:.monospaced))
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            if run.confirmHost {
                HStack {
                    Button("Cancel") { run.stop() }
                    Button("Trust host") { run.reply("yes") }
                        .help("Trust this server key and continue signing in")
                }
            } else if run.secretPrompt {
                if !run.passwordIssue.isEmpty { Text(run.passwordIssue).foregroundStyle(Ink.warning).font(.callout) }
                HStack {
                    SecureField(run.passwordPrompt ? "Password" : "SSH response",text:$response).onSubmit(submit).textFieldStyle(FormInput())
                    Button("Continue",action:submit).buttonStyle(ActionStyle())
                }
                if run.canReplacePassword {
                    Toggle("Update saved password after sign-in",isOn:$updateSaved)
                        .font(.callout)
                }
            }
        }.onChange(of:run.secretPrompt) { _,_ in response = ""; updateSaved = false }
    }
}

struct PortAdvice:View {
    @Binding var rule:Forward
    let used:Set<UInt16>
    @State private var message = ""
    @State private var suggestion:UInt16?
    @Environment(\.scenePhase) private var scene
    var body:some View {
        VStack(spacing:0) {
            if !message.isEmpty {
                HStack(spacing:8) {
                    Image(systemName:"exclamationmark.circle").foregroundStyle(Ink.warning)
                    Text(message).foregroundStyle(Ink.quiet)
                    Spacer(minLength:0)
                    if let suggestion {
                        Button("Use "+String(suggestion)) { rule.listen = String(suggestion) }
                            .buttonStyle(.plain).foregroundStyle(Ink.mint).fixedSize()
                    }
                }.font(.callout)
            } else { Color.clear.frame(height:0) }
        }.task(id:rule.kind.rawValue+rule.listen) {
            message = ""
            suggestion = nil
            guard rule.kind != .remote, let port = UInt16(rule.listen),port > 0 else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for:.milliseconds(200)) } catch { return }
                if scene != .background {
                    let state = LocalPort.status(port)
                    message = state == .busy ? "Port \(port) is in use on this Mac." :
                        used.contains(port) ? "Another saved rule uses port \(port)." :
                        state == .unknown ? "Couldn’t verify port \(port) on this Mac." : ""
                    suggestion = message.isEmpty ? nil : LocalPort.suggestion(after:port,excluding:used)
                }
                do { try await Task.sleep(for:.seconds(2)) } catch { return }
            }
        }
    }
}
