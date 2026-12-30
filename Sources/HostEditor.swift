import SwiftUI

struct SaveCopyActions:View {
    var startTitle = "Save & Connect"
    let commit:(Bool)->Void

    var body:some View {
        Button(startTitle) { commit(true) }.buttonStyle(ActionStyle(primary:false))
        Button("Save copy") { commit(false) }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
    }
}

struct HostEditor:View {
    @AppStorage("dismissedProductionHint") private var dismissedProductionHint = false
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var tabs:Tabs
    @State var draft:Host
    let existing:Bool
    let copying:Bool
    var usedPorts:Set<UInt16> = []
    let groups:[String]
    var agentRepair = false
    let save:(Host)throws->Void
    @State private var username = ""
    @State private var server = ""
    @State private var expanded = false
    @State private var filesPath = ""
    @State private var terminalPath = ""
    @State private var issue = ""
    @FocusState private var focus:Field?
    enum Field:Hashable { case name, server, user, port, group, files, terminal }
    private var active:Bool { tabs.sessions.contains { $0.host?.id == draft.id && !$0.closed } }

    private func field(_ title:String,_ hint:String,_ binding:Binding<String>,_ id:Field) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).font(.system(size:13,weight:.medium)).foregroundStyle(Ink.quiet)
            TextField(hint,text:binding).focused($focus,equals:id).accessibilityLabel(title)
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(focus == id ? Ink.mint : .clear).allowsHitTesting(false))
        }
    }
    private func commit(_ connect:Bool) {
        do {
            var updated = draft
            updated.name = updated.name.trimmingCharacters(in:.whitespacesAndNewlines)
            updated.group = HostDirectory.groupName(updated.group,among:groups)
            try updated.setEndpoint(server,username:username,port:draft.port)
            if updated.endpointID != draft.endpointID { updated.system = nil }
            updated.filesFolder = try Host.startingFolder(filesPath)
            updated.terminalFolder = try Host.startingFolder(terminalPath)
            _ = try updated.terminalArguments()
            try save(updated)
            dismiss()
            if connect { DispatchQueue.main.async { tabs.connect(updated) } }
        } catch { issue = error.localizedDescription }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                ConnectionMark(kind:.ssh)
                VStack(alignment:.leading,spacing:4) {
                    Text(copying ? "Duplicate SSH connection" : draft.forwarding != nil ? "SSH port forwarding" : existing ? "Edit SSH connection" : "New SSH connection").font(.system(size:20,weight:.semibold)).tracking(-0.4)
                    if copying,let rule = draft.forwarding {
                        Text("This copy listens on port "+rule.listen+".").foregroundStyle(Ink.quiet)
                    } else {
                        Text(agentRepair ? "Update the saved host and this project’s SSH link. Other projects may need review." : active ? "Changes apply the next time you connect." : "Save a terminal connection on this Mac.").foregroundStyle(Ink.quiet)
                    }
                }
                Spacer()
                Button { draft.favorite.toggle() } label: {
                    Image(systemName:draft.favorite ? "star.fill" : "star").font(.system(size:17)).foregroundStyle(draft.favorite ? Ink.white : Ink.quiet)
                        .frame(width:36,height:36).surface(9)
                }.buttonStyle(.plain).help(draft.favorite ? "Remove from favorites" : "Add to favorites")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    if let rule = Binding($draft.forwarding) {
                        VStack(alignment:.leading,spacing:12) {
                            HStack {
                                Label("Port forwarding",systemImage:"arrow.left.arrow.right").font(.headline)
                                Spacer()
                                Button("Remove") { draft.forwarding = nil }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                            }
                            ForwardEditor(rule:rule)
                            PortAdvice(rule:rule,used:usedPorts)
                        }.padding(14).surface()
                    }
                    HStack(spacing:14) {
                        field("Display name","Production API",$draft.name,.name)
                        VStack(alignment:.leading,spacing:6) {
                            Text("Group").font(.system(size:13,weight:.medium)).foregroundStyle(Ink.quiet)
                            HostGroupField(name:$draft.group,groups:groups)
                        }.frame(width:202)
                    }
                    VStack(alignment:.leading,spacing:10) {
                        HStack {
                            Label("Connection",systemImage:"network").font(.headline)
                            Spacer()
                            Picker("Environment",selection:$draft.environment) {
                                Text("Unspecified").tag(nil as SessionEnvironment?)
                                ForEach(SessionEnvironment.allCases.filter { $0 != .local || draft.environment == .local },id:\.self) { item in
                                    Text(item.rawValue).tag(Optional(item))
                                }
                            }.fixedSize()
                        }
                        if !dismissedProductionHint {
                            HStack(alignment:.top,spacing:8) {
                                Image(systemName:"shield.lefthalf.filled").foregroundStyle(Ink.accent)
                                Text("Choose Production for live servers. By default, Shurongo asks before pasting multiple lines.")
                                    .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                                Spacer(minLength:0)
                                Button { dismissedProductionHint = true } label: { Image(systemName:"xmark") }
                                    .buttonStyle(.plain).accessibilityLabel("Dismiss Production tip")
                            }
                        }
                        HStack(spacing:12) {
                            field("Hostname or IP address","server.example.com or SSH alias",$server,.server)
                            field("Port","22",$draft.port,.port).frame(width:94)
                        }
                        field("Username","Default SSH user",$username,.user)
                        Text(agentRepair ? "Use the actual hostname and login. Agents ignore SSH configuration aliases." : "Blank fields use your SSH configuration.").font(.callout).foregroundStyle(Ink.quiet)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14).surface()
                    VStack(alignment:.leading,spacing:12) {
                        Label("Authentication",systemImage:"key.horizontal").font(.headline)
                        IdentityPicker(selected:$draft.identityID,fallback:draft.keyPath.map { ($0 as NSString).lastPathComponent } ?? (agentRepair ? "Choose a key…" : "SSH configuration"))
                            .onChange(of:draft.identityID) { _,id in if id != nil { draft.keyPath = nil } }
                        Text(agentRepair ? "Choose a key that works without a prompt. Use + to add a key." : draft.identityID == nil && draft.keyPath == nil ? "Use your SSH agent or enter a password in the terminal. Add a key with +." : "OpenSSH will prompt for a passphrase if needed.").font(.callout).foregroundStyle(Ink.quiet)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14).surface()
                    VStack(alignment:.leading,spacing:10) {
                        Label("Starting folders",systemImage:"folder").font(.headline)
                        HStack(spacing:12) {
                            field("Files · SFTP","Home",$filesPath,.files)
                            field("Terminal · SSH","Home",$terminalPath,.terminal)
                        }
                        Text("Use a path like /srv/app. Leave blank for home. Terminal folders require a Unix shell.")
                            .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                    }.padding(14).surface()
                    DisclosureGroup("Advanced options",isExpanded:$expanded) {
                        if !agentRepair && draft.forwarding == nil {
                            Button("Add port forwarding") { draft.forwarding = Forward() }.padding(.top,10)
                        }
                        ConnectionOptions(host:$draft).padding(.top,12)
                    }.padding(.horizontal,4)
                }.padding(1)
            }.frame(height:expanded ? 480 : 470)
            if !issue.isEmpty { Label(issue,systemImage:"exclamationmark.circle").foregroundStyle(Ink.warning).lineLimit(3) }
            HStack(spacing:10) {
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                TestConnectionButton {
                    var host = draft
                    try host.setEndpoint(server,username:username,port:draft.port)
                    return .ssh(host)
                }
                Spacer()
                if agentRepair {
                    Button("Save & Update Project") { commit(false) }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                } else if copying {
                    SaveCopyActions(commit:commit)
                } else {
                    Button("Save") { commit(false) }.buttonStyle(ActionStyle(primary:active))
                    if !active {
                        Button("Save & Connect") { commit(true) }.buttonStyle(ActionStyle()).keyboardShortcut("s",modifiers:[.command,.shift])
                    }
                }
            }
        }.padding(24).frame(width:556).formSurface()
        .onAppear {
            filesPath = draft.filesFolder ?? ""
            terminalPath = draft.terminalFolder ?? ""
            username = draft.username; server = draft.hostname; expanded = false
            if copying { focus = .name }
            else if draft.forwarding == nil { focus = existing ? .name : .server }
        }
        .onChange(of:server) { old,text in
            if text.count > old.count+1 && (text.contains("@") || text.contains(":")) {
                var parsed = draft
                if (try? parsed.setEndpoint(text,username:username,port:draft.port)) != nil {
                    username = parsed.username; server = parsed.hostname; draft.port = parsed.port
                }
            }
        }
    }
}

extension Session {
    var canEndSSH:Bool { host != nil && (phase == .connected || phase == .connecting) }
}

// Attach confirmation to the exact session. If it exits while the alert is
// open, the replacement in that slot must never receive the disconnect.
struct EndSSHButton:View {
    @ObservedObject var session:Session
    @State private var confirming = false
    var body:some View {
        let connecting = session.phase == .connecting
        RowAction((connecting ? "Cancel connection to " : "Disconnect from ")+session.title,
                  connecting ? "xmark" : "power",size:26) {
            if connecting { session.stop() } else { confirming = true }
        }.foregroundStyle(Ink.quiet)
            .alert("Disconnect from \(session.title)?",isPresented:$confirming) {
                Button("Keep session",role:.cancel) {}
                Button("Disconnect",role:.destructive) { session.stop() }
            } message: {
                Text("This ends the SSH session and any ports forwarded by it. Running commands may be interrupted. The tab stays available for reconnecting.")
            }
    }
}

struct ReconnectControl:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var session:Session
    var body:some View {
        if session.lostConnection {
            RowAction("Reconnect to "+session.title+" in a new shell","arrow.clockwise",size:25) {
                tabs.restart(session,focus:true)
            }.foregroundStyle(Ink.mint)
            if let path = session.lastLoginFolder {
                RowAction("Reconnect in "+path.safeDisplay,"folder.badge.arrow.up",size:25) {
                    tabs.restart(session,focus:true,reuseFolder:true)
                }
            }
        } else if let path = session.lastLoginFolder {
            Menu {
                Button("Reconnect normally") { tabs.restart(session,focus:true) }
                Button("Reconnect in " + path.safeDisplay) { tabs.restart(session,focus:true,reuseFolder:true) }
            } label: { Image(systemName:"arrow.clockwise").frame(width:24,height:24) }
                .menuStyle(.borderlessButton).fixedSize().help("Reconnect to "+session.title)
        } else {
            RowAction("Reconnect to "+session.title,"arrow.clockwise",size:24) { tabs.restart(session,focus:true) }.foregroundStyle(Ink.mint)
        }
    }
}

struct SessionControls:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var session:Session
    var body:some View {
        HStack(spacing:8) {
            if session.phase == .disconnecting || session.phase == .connecting {
                ProgressView().controlSize(.small)
            } else { Circle().fill(session.phase.color).frame(width:7,height:7) }
            Text(session.label).foregroundStyle(session.phase.color).lineLimit(1)
            Spacer(minLength:4)
            if session.closed {
                ReconnectControl(session:session)
            } else if session.canEndSSH {
                EndSSHButton(session:session)
            }
        }.font(.system(size:13,weight:.medium))
    }
}

struct FileLoginForm:View {
    @Binding var login:FileLogin
    @Binding var location:Location
    var saving = false
    var stored = false
    var copying = false
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                labeled("Address",login.usePassword ? "sftp.example.com" : "Server or SSH alias",$login.server)
                labeled("Port","22",$login.port).frame(width:86)
            }
            ChoiceStrip("Authentication",$login.usePassword,[true,false]) { $0 ? "Password" : "SSH key or agent" }
            HStack(alignment:.top,spacing:12) {
                labeled("Username",login.usePassword ? "Server account" : "Default SSH user",$login.username)
                if login.usePassword {
                    VStack(alignment:.leading,spacing:6) {
                        caption("Password")
                        SecureField(stored && login.remember ? "Saved in Keychain" : "Ask when connecting",text:$login.password)
                            .accessibilityLabel("SFTP password")
                    }
                }
            }
            if login.usePassword {
                if login.passwordCleared {
                    Text("The destination changed. Enter the password for this account.")
                        .font(.callout).foregroundStyle(Ink.warning)
                }
                if saving {
                    Toggle("Remember password in macOS Keychain",isOn:$login.remember)
                    if copying && login.password.isEmpty {
                        Text("Enter a password for this copy or leave it blank to be asked later.")
                            .font(.callout).foregroundStyle(Ink.quiet)
                    } else if stored && !login.remember {
                        Text("Saving removes the stored password.").font(.callout).foregroundStyle(Ink.warning)
                    } else if !login.password.isEmpty && !login.remember {
                        Text("The password will only be used for Save & Connect.").font(.callout).foregroundStyle(Ink.quiet)
                    }
                } else {
                    Text("One-time login. To remember your password, save an SFTP connection in Connections and enable Remember password.")
                        .font(.callout).foregroundStyle(Ink.quiet)
                }
            } else {
                IdentityPicker(selected:$location.identityID)
                if stored { Text("Saving removes the stored password.").font(.callout).foregroundStyle(Ink.warning) }
            }
            Divider()
            HStack(alignment:.bottom,spacing:10) {
                labeled("Remote folder","Server home",$location.path)
                if saving {
                    labeled("Local folder","Keep current folder",$login.localFolder)
                    Button {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.allowsMultipleSelection = false
                        if panel.runModal() == .OK,let url = panel.url { login.localFolder = url.path }
                    } label: { Image(systemName:"folder").frame(width:26,height:26) }
                        .help("Choose a folder on this Mac").accessibilityLabel("Choose local folder")
                }
            }
        }.padding(14).surface()
    }
    private func caption(_ title:String) -> some View {
        Text(title).font(.system(size:13,weight:.medium)).foregroundStyle(Ink.quiet)
    }
    private func labeled(_ title:String,_ hint:String,_ text:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:6) {
            caption(title)
            TextField(hint,text:text).accessibilityLabel(title)
        }
    }
}
