#if OLONGHON_WORKSPACE
import SwiftUI

// Selection is explicit per project. Older previews had implicit switches,
// so keep actual links and saved rules, never the mere presence of a CLI.
enum ProjectMCP {
    typealias Kind = InvestigationClient.Kind

    static func key(_ project: UUID, _ client: Kind) -> String {
        "olonghon.mcp.v1.\(project.uuidString).\(client.rawValue)"
    }

    static func linked(_ project: UUID, _ client: Kind) -> Bool {
        (try? ChatLink.all(client).contains { $0.project == project }) == true
    }

    private static func state(_ project: UUID, _ client: Kind) -> String? {
        let defaults = UserDefaults.standard
        if let saved = defaults.object(forKey:key(project,client)) {
            return (saved as? String) ?? "disabled"
        }
        if linked(project,client) || defaults.object(forKey:InvestigationPolicy.key(project,client)) != nil {
            return "enabled"
        }
        return nil
    }

    static func clients(_ project: UUID) -> [Kind] {
        Kind.allCases.filter {
            guard let value = state(project,$0) else { return false }
            return value != "removed"
        }
    }

    static func enabled(_ project: UUID, _ client: Kind) -> Bool {
        state(project,client) == "enabled"
    }
}

private struct AgentSetupHelp:View {
    let kind:InvestigationClient.Kind
    let installation:InvestigationTransport.Installation?
    @State private var showing=false
    @State private var checking=false
    @State private var status:String?
    private var guide:URL {
        URL(string:kind == .codex ? "https://developers.openai.com/codex/cli/" : "https://code.claude.com/docs/en/quickstart")!
    }
    var body:some View {
        Button("Setup help") { showing=true }.font(.callout).buttonStyle(.link)
            .accessibilityLabel("Setup help for "+kind.title)
            .popover(isPresented:$showing) {
                VStack(alignment:.leading,spacing:12) {
                    Text("Set up "+kind.title).font(.headline)
                    Text("1. Install the signed command-line app on this Mac. You only need the agent you use.")
                    Link("Open the official installation guide",destination:guide)
                    if installation != .verified {
                        Text("Shurongo looks in ~/.local/bin, /opt/homebrew/bin and /usr/local/bin. Scripts and unsigned wrappers won’t pass the signature check.").foregroundStyle(Ink.quiet)
                    }
                    Text("2. Open Terminal, run the following command and follow the sign-in prompts.")
                    Text(verbatim:kind.rawValue).font(.body.monospaced()).textSelection(.enabled)
                        .padding(8).frame(maxWidth:.infinity,alignment:.leading).background(Ink.subtle,in:RoundedRectangle(cornerRadius:6))
                    Text("3. Check the installation again, enable this agent for the project, then open Access to choose which hosts it can use.")
                    Text("Your questions and authorized results go to the provider. No separate MCP install is needed.")
                        .font(.callout).foregroundStyle(Ink.quiet)
                    Button(checking ? "Checking…" : "Check sign-in") {
                        checking=true
                        Task {
                            let result=await Task.detached(priority:.userInitiated) { [kind] in
                                InvestigationTransport.loginStatus(kind)
                            }.value
                            checking=false
                            status=result
                        }
                    }.disabled(checking)
                    if let status { Text(status).font(.callout).textSelection(.enabled) }
                }.fixedSize(horizontal:false,vertical:true).padding(18).frame(width:362)
            }
    }
}

struct AgentSetup: View {
    let project: UUID
    let choices: [InvestigationClient.Kind]
    var didAdd: () -> Void = {}
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @ObservedObject private var journal = AgentAudit.shared
    @State private var checks: [InvestigationClient.Kind:InvestigationTransport.Installation] = [:]
    @State private var refresh = 0

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(alignment:.leading,spacing:7) {
                Text(choices.count > 1 ? "Choose your agent" : "Add another agent")
                    .font(.system(size:21,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Text(choices.count > 1 ? "Pick the one you use for this project. You can add another later." :
                        "Each agent has its own permissions and chat folder.")
                    .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            }
            VStack(spacing:0) {
                ForEach(choices,id:\.self) { kind in
                    if kind != choices.first { DirectoryDivider() }
                    HStack(spacing:14) {
                        ClientMark(kind:kind,size:28)
                        VStack(alignment:.leading,spacing:4) {
                            Text(kind.title).font(.system(size:15,weight:.semibold))
                            Text(checks[kind]?.rawValue ?? "Checking installation…")
                                .font(.callout).foregroundStyle(Ink.quiet)
                            AgentSetupHelp(kind:kind,installation:checks[kind])
                        }
                        Spacer()
                        Button("Use " + kind.title) {
                            model.setMCP(true,project:project,client:kind)
                            if ProjectMCP.enabled(project,kind) { didAdd() }
                        }.buttonStyle(AgentButtonStyle())
                            .accessibilityIdentifier("agents.add." + kind.rawValue)
                            .disabled(checks[kind] != .verified || journal.warning != nil || model.busy)
                    }.padding(16)
                }
            }.directoryPanel()
            if let warning = journal.warning {
                Text(warning).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
            }
            Text("Install and sign in to your chosen command-line app on this Mac. Shurongo uses that sign-in.")
                .lineSpacing(2).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            Button { refresh += 1 } label: {
                Label("Check installation",systemImage:"arrow.clockwise")
            }.buttonStyle(AgentButtonStyle(quiet:true)).disabled(checks.isEmpty)
        }
        .task(id:refresh) {
            checks = [:]
            // An absent or slow second client must never delay the first.
            await withTaskGroup(of:(InvestigationClient.Kind,InvestigationTransport.Installation).self) { group in
                for kind in choices {
                    group.addTask(priority:.userInitiated) { (kind,InvestigationTransport.installation(kind)) }
                }
                for await (kind,status) in group {
                    if Task.isCancelled { return }
                    checks[kind] = status
                }
            }
            #if OLONGHON_DIALOG_TEST
            if !Task.isCancelled { WorkspaceTest.setupChecked = checks.count == choices.count }
            #endif
        }
    }
}

enum MCPStatus: String {
    case off = "Off", idle = "Idle", starting = "Connecting", approval = "Awaiting approval"
    case active = "Active", stopping = "Disconnecting", ended = "Disconnected", unavailable = "Unavailable"

    var color: Color {
        switch self {
        case .active: return Ink.live
        case .starting, .approval, .stopping: return Ink.mint
        case .unavailable: return Ink.warning
        default: return Ink.quiet
        }
    }
}

struct MCPIndicator: View {
    let status: MCPStatus
    var showName = true
    var body: some View {
        HStack(spacing:6) {
            if status == .idle || status == .off {
                Image(systemName:status == .off ? "power" : "circle").font(.system(size:10,weight:.semibold)).foregroundStyle(Ink.quiet)
            } else {
                Circle().fill(status.color).frame(width:7,height:7)
            }
            if showName { Text("MCP").font(.system(size:13,weight:.semibold)) }
            Text(status.rawValue).font(.system(size:12,weight:.medium)).foregroundStyle(status.color)
        }.fixedSize().accessibilityElement(children:.combine)
    }
}

struct MCPSettings: View {
    let project: Project
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @ObservedObject private var journal = AgentAudit.shared
    @ObservedObject private var discovery = ProjectDiscovery.shared
    @State private var checks: [InvestigationClient.Kind:InvestigationTransport.Installation] = [:]
    @State private var refresh = 0
    @ObservedObject private var links = ChatLinks.shared

    @State private var adding = false
    @State private var removing: InvestigationClient.Kind?
    private var clients: [InvestigationClient.Kind] { ProjectMCP.clients(project.id) }
    private var remaining: [InvestigationClient.Kind] { InvestigationClient.Kind.allCases.filter { !clients.contains($0) } }
    private var choosing: Bool { clients.isEmpty || (adding && !remaining.isEmpty) }
    private var hasRun: Bool { model.busy && model.lastProject == project.id }

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(alignment:.leading,spacing:6) {
                Text("MCP settings").font(.system(size:21,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Text(project.name).font(.system(size:13)).foregroundStyle(Ink.quiet).lineLimit(1)
            }
            if choosing {
                AgentSetup(project:project.id,choices:remaining) { adding = false }
                    .id(remaining)
            } else {
                settings
            }
            Rectangle().fill(Ink.line).frame(height:1)
            HStack {
                if !choosing {
                    if !remaining.isEmpty {
                        Button { adding = true } label: {
                            Label("Add agent…",systemImage:"plus")
                        }.buttonStyle(AgentButtonStyle(quiet:true)).disabled(links.busy || model.busy)
                    }
                    Button { refresh += 1 } label: {
                        Image(systemName:"arrow.clockwise")
                    }.help("Check installation").accessibilityLabel("Check installation")
                        .buttonStyle(AgentButtonStyle(quiet:true)).disabled(checks.isEmpty)
                }
                Spacer()
                Button(adding ? "Back" : "Done") {
                    if adding { adding = false } else { dismiss() }
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width:530).background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.accent)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
            .onAppear { links.message = nil }
            .alert("Remove agent from this project?",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),presenting:removing) { kind in
                Button("Remove",role:.destructive) {
                    model.removeClient(project:project.id,client:kind)
                    links.message = nil
                }
                Button("Cancel",role:.cancel) {}
            } message: { kind in
                Text("This stops access for " + kind.title + ". Saved rules and activity will be kept if you add it again.")
            }
    }

    private var settings: some View {
        VStack(alignment:.leading,spacing:18) {
            VStack(spacing:0) {
                ForEach(clients,id:\.self) { kind in
                    if kind != clients.first { DirectoryDivider() }
                    clientRow(kind)
                }
            }.directoryPanel()
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Project tool server").fontWeight(.medium)
                    if let provider = ProjectProvider.selected(project.id) {
                        Text(provider.title).foregroundStyle(Ink.quiet).lineLimit(1)
                    } else { Text("No server connected").foregroundStyle(Ink.quiet) }
                }
                Spacer()
                if ProjectProvider.selected(project.id)?.Checksum.isEmpty == false {
                    Button("Disconnect") { discovery.change(project.id,disconnect:true) }
                }
                Button("Connect…") { discovery.change(project.id) }
            }.disabled(model.busy || discovery.scanning.contains(project.id))
            if let warning = journal.warning {
                Text(warning).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
            }
            if hasRun, let plan = model.plan {
                VStack(alignment:.leading,spacing:7) {
                    HStack {
                        Text(model.clientName + " · " + plan.operation.rawValue).font(.headline)
                        Spacer()
                        if model.canStop {
                            Button(model.expires == nil ? "Cancel" : "Revoke access",role:.destructive) {
                                model.revoke(reason:"Stopped by operator")
                            }
                        }
                    }
                    Text(model.state).foregroundStyle(Ink.quiet)
                    if model.canStop, let end = model.expires {
                        Text(plan.operation == .workflow ? "Project tools active" : (plan.operation == .custom ? "Available on request · " : "") + plan.sources.map(\.title).joined(separator:" · ")).font(.callout)
                        HStack {
                            Text("Access expires").foregroundStyle(Ink.quiet)
                            Text(end,style:.time)
                        }.font(.callout)
                    }
                }.padding(14).directoryPanel()
            }
            VStack(alignment:.leading,spacing:9) {
                Text("Use in existing chats").font(.headline)
                Text("Choose the folder where you start your agent. In PhpStorm, use the Terminal tab in that folder. Shurongo applies project rules even when closed.")
                    .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                ForEach(clients,id:\.self) { kind in chatRow(kind) }
                if let message = links.message {
                    Text(message).foregroundStyle(Ink.quiet).font(.callout).fixedSize(horizontal:false,vertical:true)
                }
            }
            .disabled(links.busy || model.busy)
        }
            .id(clients)
            .task(id:refresh) {
                checks = [:]
                let configured = clients
                let results = await Task.detached(priority:.userInitiated) {
                    Dictionary(uniqueKeysWithValues:configured.map {
                        ($0,InvestigationTransport.installation($0))
                    })
                }.value
                if !Task.isCancelled {
                    checks = results
                    #if OLONGHON_DIALOG_TEST
                    WorkspaceTest.installationChecked = results.count == configured.count
                    #endif
                }
            }
    }

    private func chatRow(_ kind:InvestigationClient.Kind)->some View {
        let link = (try? ChatLink.all(kind))?.first { $0.project == project.id }
        let reason:String? = {
            if journal.warning != nil { return "Resolve the Activity log warning first." }
            if !ProjectMCP.enabled(project.id,kind) { return "Turn on this agent above." }
            if checks[kind] == nil { return "Checking installation…" }
            if checks[kind] != .verified { return "Use Setup help to install the signed client." }
            if ProjectProvider.selected(project.id) == nil { return "Add a project SSH host in Agents → Access or connect a tool server above." }
            if let link, !link.matches(URL(fileURLWithPath:link.folder)) { return "This folder changed. Choose the folder again." }
            return nil
        }()
        return VStack(alignment:.leading,spacing:4) {
            HStack(spacing:8) {
                if clients.count > 1 { ClientMark(kind:kind,size:18) }
                if let link {
                    Text(link.folder).font(.callout).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Ink.quiet).help(link.folder)
                    Spacer(minLength:0)
                    Button("Open Terminal") { links.openTerminal(link,kind) }
                        .buttonStyle(AgentButtonStyle()).disabled(reason != nil)
                    Button { links.link(project,kind) } label: { Image(systemName:"folder") }
                        .buttonStyle(AgentButtonStyle(quiet:true)).help("Change or relink folder")
                        .disabled(!ProjectMCP.enabled(project.id,kind) || journal.warning != nil || checks[kind] != .verified)
                    Button("Unlink") { links.configure(project.id,kind,link:nil) }.buttonStyle(AgentButtonStyle(quiet:true))
                } else {
                    Text(kind.title).fontWeight(.medium)
                    Spacer()
                    Button("Link folder…") { links.link(project,kind) }.buttonStyle(AgentButtonStyle())
                        .disabled(reason != nil)
                }
            }.frame(minHeight:30)
            if let reason {
                Text(reason).font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            } else if link != nil && links.message == nil {
                Text("Run "+kind.rawValue+" here, then enter /mcp to check for shurongo.").font(.callout).foregroundStyle(Ink.quiet).textSelection(.enabled)
            }
        }
    }

    private func clientRow(_ kind: InvestigationClient.Kind) -> some View {
        let enabled = Binding(get:{ ProjectMCP.enabled(project.id,kind) },set:{
            model.setMCP($0,project:project.id,client:kind)
        })
        let state = model.mcpStatus(project.id,kind)
        let unavailable = checks[kind] != nil && checks[kind] != .verified
        let status = state == .idle && unavailable ? MCPStatus.unavailable : state
        return HStack(spacing:14) {
            ClientMark(kind:kind,size:29)
            VStack(alignment:.leading,spacing:4) {
                Text(kind.title).font(.system(size:15,weight:.semibold))
                Text(checks[kind]?.rawValue ?? "Checking installation…")
                    .font(.callout).foregroundStyle(unavailable ? Ink.warning : Ink.quiet)
                AgentSetupHelp(kind:kind,installation:checks[kind])
            }
            Spacer()
            MCPIndicator(status:status,showName:false)
            Toggle("Enable MCP for " + kind.title,isOn:enabled)
                .toggleStyle(AgentSwitchStyle()).accessibilityIdentifier("mcp." + kind.rawValue)
                .disabled(journal.warning != nil && !enabled.wrappedValue)
            Menu {
                if ProjectMCP.linked(project.id,kind) {
                    Text("Unlink the folder before removing this agent.")
                } else {
                    Button("Remove from project…",role:.destructive) { removing = kind }
                }
            } label: { Image(systemName:"ellipsis") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Manage " + kind.title).disabled(links.busy || model.busy)
        }.padding(.horizontal,16).padding(.vertical,14)
    }
}
#endif
