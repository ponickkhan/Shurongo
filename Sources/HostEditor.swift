import SwiftUI

struct HostEditor:View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var tabs:Tabs
    @State var draft:Host
    let existing:Bool
    let groups:[String]
    let save:(Host)->Void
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
            save(updated)
            dismiss()
            if connect { DispatchQueue.main.async { tabs.connect(updated) } }
        } catch { issue = error.localizedDescription }
    }

    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:14) {
                Image(systemName:"terminal").font(.system(size:22)).foregroundStyle(Ink.mint).frame(width:46,height:46).surface(12,color:Ink.highlight)
                VStack(alignment:.leading,spacing:4) {
                    Text(draft.forwarding != nil ? "SSH port forwarding" : existing ? "Edit SSH host" : "New SSH host").font(.system(size:21,weight:.semibold))
                    Text(active ? "Changes apply the next time you connect." : "Save a terminal connection on this Mac.").foregroundStyle(Ink.quiet)
                }
                Spacer()
                Button { draft.favorite.toggle() } label: {
                    Image(systemName:draft.favorite ? "star.fill" : "star").font(.system(size:17)).foregroundStyle(draft.favorite ? Ink.mint : Ink.quiet)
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
                        Label("Connection",systemImage:"network").font(.headline)
                        HStack(spacing:12) {
                            field("Hostname or IP address","server.example.com or SSH alias",$server,.server)
                            field("Port","22",$draft.port,.port).frame(width:94)
                        }
                        field("Username","Default SSH user",$username,.user)
                        Text("Blank fields use your SSH configuration.").font(.callout).foregroundStyle(Ink.quiet)
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(14).surface()
                    VStack(alignment:.leading,spacing:12) {
                        Label("Authentication",systemImage:"key.horizontal").font(.headline)
                        IdentityPicker(selected:$draft.identityID,fallback:draft.keyPath.map { ($0 as NSString).lastPathComponent } ?? "SSH configuration")
                            .onChange(of:draft.identityID) { _,id in if id != nil { draft.keyPath = nil } }
                        Text(draft.identityID == nil && draft.keyPath == nil ? "Use your SSH agent or enter a password in the terminal. Add a key with +." : "OpenSSH will prompt for a passphrase if needed.").font(.callout).foregroundStyle(Ink.quiet)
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
                        if draft.forwarding == nil {
                            Button("Add port forwarding") { draft.forwarding = Forward() }.padding(.top,10)
                        }
                        ConnectionOptions(host:$draft).padding(.top,12)
                    }.padding(.horizontal,4)
                }.padding(1)
            }.frame(height:expanded ? 480 : 470)
            if !issue.isEmpty { Label(issue,systemImage:"exclamationmark.circle").foregroundStyle(Ink.warning).lineLimit(3) }
            HStack(spacing:10) {
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") { commit(false) }.buttonStyle(ActionStyle(primary:active))
                if !active {
                    Button("Save & Connect") { commit(true) }.buttonStyle(ActionStyle()).keyboardShortcut("s",modifiers:[.command,.shift])
                }
            }
        }.padding(24).frame(width:556).formSurface()
        .onAppear {
            filesPath = draft.filesFolder ?? ""
            terminalPath = draft.terminalFolder ?? ""
            username = draft.username; server = draft.hostname; expanded = false
            if draft.forwarding == nil { focus = existing ? .name : .server }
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

struct SessionControls:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var session:Session
    @State private var confirming = false
    var body:some View {
        HStack(spacing:8) {
            if session.phase == .disconnecting || session.phase == .connecting {
                ProgressView().controlSize(.small)
            } else { Circle().fill(session.phase.color).frame(width:7,height:7) }
            Text(session.label).foregroundStyle(session.phase.color).lineLimit(1)
            Spacer(minLength:4)
            if session.closed {
                Button("Reconnect") { tabs.restart(session,focus:true) }.foregroundStyle(Ink.mint)
            } else if session.phase != .disconnecting {
                Button(session.phase == .connecting ? "Cancel" : "Disconnect") {
                    if session.phase == .connecting { session.stop() } else { confirming = true }
                }.foregroundStyle(Ink.white)
            }
        }.font(.system(size:13,weight:.medium)).buttonStyle(.plain)
            .alert("Disconnect from \(session.title)?",isPresented:$confirming) {
                Button("Keep session",role:.cancel) {}
                Button("Disconnect",role:.destructive) { session.stop() }
            } message: { Text("Running commands may be interrupted. The terminal will remain available for reconnecting.") }
    }
}

struct FileLogin {
    var server = ""
    var username = ""
    var port = ""
    mutating func load(_ location:Location) {
        let host = Host(address:location.account)
        server = host.hostname
        username = host.username
        port = location.sftpPort.map(String.init) ?? ""
    }
    func resolve(_ location:Location) throws -> Location {
        var host = Host()
        try host.setEndpoint(server,username:username,port:port)
        var result = location
        result.fileLink = nil
        result.account = host.address
        result.sftpPort = UInt16(host.port)
        guard !result.path.isEmpty else { throw Failure("Enter a starting folder or . for home.") }
        return result
    }
}

struct FileLoginForm:View {
    @Binding var login:FileLogin
    @Binding var location:Location
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                labeled("Hostname or IP address","Server or SSH alias",$login.server)
                labeled("Port","22",$login.port).frame(width:90)
            }
            HStack {
                labeled("Username","Default SSH user",$login.username)
                labeled("Starting folder",".",$location.path)
            }
            IdentityPicker(selected:$location.identityID)
            Text("Verify new hosts over SSH first. For encrypted keys, use an unlocked SSH agent or a saved passphrase.").font(.callout).foregroundStyle(Ink.quiet)
        }.padding(14).surface()
    }
    private func labeled(_ title:String,_ hint:String,_ text:Binding<String>) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).foregroundStyle(Ink.quiet)
            TextField(hint,text:text).accessibilityLabel(title)
        }
    }
}
