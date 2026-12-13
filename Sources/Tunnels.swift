import SwiftUI

struct TunnelEditor:View {
    @Environment(\.dismiss) private var dismiss
    @State var draft:Tunnel
    let hosts:[Host]
    let usedPorts:Set<UInt16>
    let existing:Bool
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
        Button(title) {
            if draft.rule.listen.isEmpty || draft.rule.listen == Tunnel.suggestedPort(for:draft.rule.port,excluding:usedPorts) {
                draft.rule.listen = Tunnel.suggestedPort(for:port,excluding:usedPorts)
            }
            draft.rule.port = port
        }.buttonStyle(.plain).font(.system(size:12,weight:.medium))
            .padding(.horizontal,10).frame(height:28)
            .foregroundStyle(draft.rule.port == port ? Ink.mint : Ink.quiet)
            .surface(8,color:draft.rule.port == port ? Ink.highlight : Ink.field)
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
                    Text("Database host")
                    TextField("db.internal",text:$draft.rule.destination)
                }
                VStack(alignment:.leading,spacing:6) {
                    Text("Database port")
                    TextField("5432",text:$draft.rule.port)
                }.frame(width:112)
            }
            Text("Use localhost if the database runs on the SSH host. Otherwise, enter its private address as seen from that host.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            Divider()
            HStack {
                Text("Port on this Mac")
                Spacer()
                TextField("15432",text:$draft.rule.listen).frame(width:112)
            }
            Label("In your database app, connect to "+draft.endpoint,systemImage:"laptopcomputer")
                .font(.callout).foregroundStyle(Ink.mint).textSelection(.enabled)
        }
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
                    TextField("Hostname, IP or SSH alias",text:$address)
                    TextField("User",text:$user).frame(width:112)
                    TextField("Port",text:$port).frame(width:72)
                }
                IdentityPicker(selected:$identity,fallback:"Use SSH configuration or password")
                Text("Saved with this tunnel only. Leave user and port blank for SSH defaults.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            } else {
                Picker("SSH host",selection:$draft.hostID) {
                    if selected == nil { Text("Choose a host").tag(draft.hostID) }
                    ForEach(hosts) { host in
                        Text(host.name.isEmpty ? host.address : host.title+" · "+host.address).tag(host.id)
                    }
                }.labelsHidden().controlSize(.large)
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Text(existing ? "Edit tunnel" : "New tunnel").font(.system(size:21,weight:.semibold))
                Spacer()
                ChoiceStrip("Tunnel type",service,["Database","Custom"]) { $0 }.frame(width:192)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    TextField("Tunnel name (optional)",text:$draft.name)
                    serverForm
                    Group {
                        if draft.database { database }
                        else { ForwardEditor(rule:$draft.rule) }
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading).surface()
                    Text("Runs in the background while this window is open. Manage it in Port forwarding.")
                        .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                }.padding(2)
            }.frame(height:manual ? 455 : 400)
            if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true) }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { commit(false) }.buttonStyle(ActionStyle(primary:false))
                Button("Save & Start") { commit(true) }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:550).formSurface()
        .onAppear {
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
            updated.name = updated.name.trimmingCharacters(in:.whitespacesAndNewlines)
            updated.rule.destination = updated.rule.destination.trimmingCharacters(in:.whitespacesAndNewlines)
            if manual {
                var server = Host(identityID:identity)
                try server.setEndpoint(address,username:user,port:port)
                updated.server = server
                updated.hostID = server.id
            } else { updated.server = nil }
            try save(updated,start)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}

struct TunnelRow:View {
    let tunnel:Tunnel
    let host:Host?
    let edit:()->Void
    let remove:()->Void
    @EnvironmentObject private var tabs:Tabs
    @State private var copied = false
    private var run:SSHRun? { tabs.tunnels[tunnel.id] }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Image(systemName:tunnel.database ? "cylinder.split.1x2" : "arrow.left.arrow.right")
                    .foregroundStyle(Ink.mint).font(.title2).frame(width:40,height:40).surface(10,color:Ink.highlight)
                VStack(alignment:.leading,spacing:4) {
                    Text(tunnel.title).font(.headline)
                    Text(host.map { "Via "+$0.title } ?? "Choose another SSH host").foregroundStyle(host == nil ? Ink.warning : Ink.quiet)
                }.lineLimit(1)
                Spacer()
                if let run,run.phase.active {
                    Button(run.phase == .starting ? "Cancel" : run.phase == .stopping ? "Stopping…" : "Stop") {
                        run.stop()
                    }.buttonStyle(ActionStyle(primary:false)).disabled(run.phase == .stopping)
                } else {
                    Button(run?.phase == .failed ? "Retry" : "Start") {
                        tabs.startTunnel(tunnel)
                    }.buttonStyle(ActionStyle()).disabled(host == nil)
                }
                Menu {
                    Button("Edit tunnel",action:edit).disabled(run?.phase.active == true)
                    Button("Remove tunnel",role:.destructive,action:remove).disabled(run?.phase.active == true)
                } label: { Image(systemName:"ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:30)
            }
            HStack(spacing:10) {
                Text(tunnel.rule.kind == .remote ? "Server port "+tunnel.rule.listen : tunnel.endpoint)
                if tunnel.rule.kind != .remote {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(tunnel.endpoint,forType:.string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { copied = false }
                    } label: { Image(systemName:copied ? "checkmark" : "doc.on.doc") }.buttonStyle(.plain).foregroundStyle(Ink.mint).help("Copy local address")
                }
                Image(systemName:"arrow.right").foregroundStyle(Ink.quiet)
                Text(tunnel.target).lineLimit(1).truncationMode(.middle)
                Spacer()
            }.font(.system(size:13,design:.monospaced)).padding(12).surface(9,color:Ink.field)
            if let run { SSHStatus(run:run).id(run.id) }
        }.padding(18).surface()
    }
}

struct SSHStatus:View {
    let run:SSHRun
    @State private var response = ""
    private var color:Color {
        if run.needsReply || run.phase == .failed { return Ink.warning }
        return run.phase == .running ? Ink.mint : Ink.quiet
    }
    private func submit() {
        run.reply(response)
        response = ""
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Circle().fill(color).frame(width:7,height:7)
                Text(run.needsReply ? "SSH needs your response" : run.phase.rawValue).foregroundStyle(color)
                if run.phase == .starting && !run.needsReply { ConnectionBar().frame(maxWidth:200) }
            }.font(.system(size:13,weight:.medium))
            if !run.message.isEmpty && (run.phase == .starting || run.phase == .failed) {
                Text(run.message.trimmingCharacters(in:.whitespacesAndNewlines)).font(.system(size:12,design:.monospaced))
                    .textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            }
            if run.confirmHost {
                Text("Check the fingerprint with the server administrator before trusting this host.").font(.callout)
                HStack {
                    Button("Cancel") { run.stop() }
                    Button("Trust host") { run.reply("yes") }
                }
            } else if run.secretPrompt {
                HStack {
                    SecureField("SSH response",text:$response).onSubmit(submit).textFieldStyle(FormInput())
                    Button("Continue",action:submit).buttonStyle(ActionStyle())
                }
            }
        }.onChange(of:run.secretPrompt) { _,_ in response = "" }
    }
}
