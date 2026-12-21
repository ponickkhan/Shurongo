#if OLONGHON_WORKSPACE
import SwiftUI

private struct OlonghonMark: View {
    private static let mark = Bundle.main.url(forResource:"Olonghon",withExtension:"svg")
        .flatMap { NSImage(contentsOf:$0) }
    var body: some View {
        Group {
            if let mark = Self.mark { Image(nsImage:mark).resizable().scaledToFit() }
            else { Image(systemName:"shield.lefthalf.filled") }
        }.frame(width:21,height:21).accessibilityHidden(true)
    }
}

struct AgentsShortcut: View {
    let item: Project
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared

    private var detail: String {
        let count=model.sessions.values.filter{$0.owner==tabs.workspaceID}.count
        if count>0 {return count==1 ? "1 active chat" : "\(count) active chats"}
        if model.owner == tabs.workspaceID { return model.clientName + " · " + model.state }
        let configured = ProjectMCP.clients(item.id)
        if configured.isEmpty { return "Choose an agent for this project" }
        if let last = model.records.first(where:{ row in
            row.project == item.id && configured.contains(where:{ $0.title == row.client })
        }) {
            return "Last run · \(last.client) · \(last.outcome)"
        }
        return "Run operations or manage agent permissions"
    }

    var body: some View {
        Button { tabs.selected = "Agents" } label: {
            HStack(spacing:12) {
                OlonghonMark()
                VStack(alignment:.leading,spacing:4) {
                    Text("Agents").font(.headline)
                    Text(detail).font(.callout).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Label("Open",systemImage:"arrow.right").foregroundStyle(Ink.mint)
            }.padding(16).directoryPanel().contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("Open Agents. " + detail)
    }
}

private struct RequestLimitMenu:View {
    let client:InvestigationClient.Kind
    @AppStorage private var minutes:Int

    init(project:UUID,client:InvestigationClient.Kind) {
        self.client=client
        _minutes=AppStorage(wrappedValue:5,ToolAccessLimit.key(project,client))
    }

    var body:some View {
        let limit=ToolAccessLimit(rawValue:minutes) ?? .five
        Menu {
            Text("Tool access per request")
            Picker("Time limit",selection:Binding(get:{limit},set:{minutes=$0.rawValue})) {
                ForEach(ToolAccessLimit.allCases,id:\.self) { value in
                    Text(value == .one ? "1 minute" : "\(value.rawValue) minutes").tag(value)
                }
            }.pickerStyle(.inline).labelsHidden()
            Divider()
            Text("Future \(client.title) requests in this project")
            Text("Chat history stays available")
        } label:{
            Label("\(limit.rawValue) min tool access",systemImage:"timer")
        }.menuStyle(.borderlessButton).fixedSize()
            .help("Maximum tool access for each new message in this project. This does not change active requests or close your chat.")
    }
}

struct AgentsPage: View {
    let item: Project
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @ObservedObject private var journal = AgentAudit.shared
    @ObservedObject private var discovery = ProjectDiscovery.shared
    @State private var legacy = false
    private var inventory:ProjectInventory? { discovery.inventories[item.id] }
    private var workflow:Bool { !legacy }
    private var resources:ResourceCatalog { inventory?.catalog ?? ResourceCatalog.load(item.id) }
    private var action:AgentOperation { workflow ? .workflow : .custom }
    @State private var question = ""
    @FocusState private var enteringQuestion:Bool
    @State private var history = false
    @AppStorage("savedHosts.v1") private var savedHosts = Data()
    @AppStorage(SSHIdentity.storage) private var identities = Data()
    private struct DiscoveryInput:Equatable {
        let project:Project
        let hosts,keys:Data
    }
    @AppStorage("olonghon.preferredClient") private var preferred = InvestigationClient.Kind.claude
    private var clients: [InvestigationClient.Kind] { ProjectMCP.clients(item.id) }
    private var client: InvestigationClient.Kind {
        clients.contains(preferred) ? preferred : (clients.first ?? preferred)
    }
    private var enabled: Bool { ProjectMCP.enabled(item.id,client) }
    private var policy: InvestigationPolicy { .load(item.id,client) }
    private var running: Bool { model.owner == tabs.workspaceID }
    private var result: InvestigationRecord? {
        guard !model.busy, model.lastProject == item.id,
              let row = model.records.first, row.client == client.title else { return nil }
        return row
    }

    private var recent: [InvestigationRecord] {
        Array(model.records.lazy.filter { $0.project == item.id && $0.client == client.title }.prefix(3))
    }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            header
            if clients.isEmpty {
                ScrollView {
                    AgentSetup(project:item.id,choices:InvestigationClient.Kind.allCases)
                        .frame(maxWidth:480).padding(.top,65).padding(.bottom,30)
                }.scrollBounceBehavior(.basedOnSize).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                configuredPage
            }
        }.padding(.horizontal,30).padding(.top,26).frame(maxWidth:1100)
            .frame(maxWidth:.infinity).background(Ink.canvas)
        #if OLONGHON_DIALOG_TEST
        .onAppear { legacy = !WorkspaceTest.toolsOnly && CommandLine.arguments[1] != "--workspace-ui" }
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("test.openHistory"))) { _ in history = true }
        #endif
        .onChange(of:item.id) { _,_ in question = ""; legacy = false }
        .onChange(of:legacy) { _,_ in question = "" }
        .onChange(of:clients) { _,_ in question = "" }
        .onChange(of:client) { _,_ in question = "" }
        .sheet(isPresented:$history) { InvestigationHistory(project:item,workspace:tabs.workspaceID) }
    }

    private var scope:AgentChats.Scope { .init(project:item.id,client:client.title) }
    private var chatHint:String {
        if !enabled { return "Turn on MCP for this client in MCP settings." }
        if let warning=journal.warning {return warning}
        if discovery.scanning.contains(item.id){ return "Checking project connections…" }
        if discovery.errors[item.id] != nil {return "Check the tool server in MCP settings."}
        if inventory==nil {return resources.issues.isEmpty ? "Add an SSH host or connect a tool in MCP settings." : "Fix an SSH connection in Access. Your draft stays here."}
        if blocked {return "Enable a host or set a tool to Allow or Ask in Access."}
        return "Requests and results go to "+client.title+". Omit secrets."
    }
    @State private var inspecting=false
    private func draft(_ text:String) {
        if workflow,let chat=AgentChats.shared.current(scope) {
            if AgentChats.shared.drafts[chat.id,default:""].isEmpty { AgentChats.shared.drafts[chat.id]=text }
            else { AgentChats.shared.create(scope); if let id=AgentChats.shared.current(scope)?.id { AgentChats.shared.drafts[id]=text } }
        } else { question=text; enteringQuestion=true }
    }
    private var configuredPage: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:12) {
                if clients.count > 1 {
                    AgentTabs(selection:$preferred).disabled(model.owner != nil)
                } else {
                    ClientMark(kind:client,size:20)
                    Text(client.title).font(.system(size:14,weight:.semibold)).foregroundStyle(Ink.white)
                        .frame(height:49)
                }
                Spacer()
                #if OLONGHON_PREVIEW
                if item.id == WorkspaceInvestigation.sampleID {
                    Picker("Source",selection:$legacy) {
                        Text("Project tools").tag(false)
                        Text("Worker lab").tag(true)
                    }.labelsHidden().pickerStyle(.segmented).frame(width:193).disabled(model.busy)
                }
                Rectangle().fill(Ink.line).frame(width:1,height:13)
                #endif
                if workflow {
                    RequestLimitMenu(project:item.id,client:client).id(scope)
                } else {
                    Label("5 min tool access",systemImage:"timer")
                }
                if workflow {
                    Button { inspecting.toggle() } label:{
                        Label("Access",systemImage:"sidebar.right")
                    }.buttonStyle(AgentButtonStyle(quiet:true)).help("Connections and permissions")
                }
            }.font(.callout).foregroundStyle(Ink.quiet)
                .background(alignment:.bottom) { Rectangle().fill(Ink.line).frame(height:1) }
                .padding(.top,14)
            GeometryReader { area in
                if workflow {
                    HStack(alignment:.top,spacing:20) {
                        AgentChatView(scope:scope,client:client,blocked:blocked || !enabled || journal.warning != nil || discovery.scanning.contains(item.id),hint:chatHint,
                            starterHosts:resources.hosts.filter { policy[ResourceBinding(target:$0,action:.server_metrics).tool] != .block })
                        if inspecting && area.size.width>=740 {
                            Divider()
                            ScrollView { inspector }.frame(width:min(345,area.size.width*0.39))
                        }
                    }
                    .sheet(isPresented:Binding(get:{inspecting && area.size.width<740},set:{inspecting=$0})) {
                        VStack(alignment:.trailing) {
                            Button("Done"){ inspecting=false }.keyboardShortcut(.cancelAction)
                            ScrollView {inspector}
                        }.padding(22).frame(width:450,height:560)
                    }
                    .onChange(of:scope,initial:true){_,_ in inspecting = area.size.width>=740 && (blocked || !resources.issues.isEmpty) }
                    .onChange(of:resources.issues.isEmpty){_,ok in if !ok && area.size.width>=740 { inspecting=true } }
                } else {
                    ScrollView {
                        HStack(alignment:.top,spacing:24) {
                            VStack(alignment:.leading,spacing:0) {
                                composer.padding(.bottom,24)
                                Text("Shortcuts").font(.system(size:16,weight:.semibold)).frame(height:30)
                                ForEach(AgentOperation.allCases.filter { $0 != .custom && $0 != .workflow },id:\.self) { operation in
                                    operationRow(operation)
                                    Rectangle().fill(Ink.line).frame(height:1)
                                }
                                recentRuns.padding(.top,25)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                            permissions.frame(width:min(350,max(278,area.size.width*0.355)))
                        }.padding(.vertical,20)
                    }
                }
            }
        }
        .task(id:item.id) { await discovery.refresh(item.id) }
        .onChange(of:DiscoveryInput(project:item,hosts:savedHosts,keys:identities)) { old,new in
            if old.project.id == new.project.id { discovery.refreshConnections(item.id) }
        }
    }

    private var inspector:some View {
        VStack(alignment:.leading,spacing:20) {
            serverStatus
            Divider()
                            VStack(alignment:.leading,spacing:15) {
                                if workflow && !resources.hosts.isEmpty {
                                    AgentResourceView(project:item.id,client:client,catalog:resources,policy:policy)
                                    if let inventory, !inventory.external.isEmpty {
                                        DisclosureGroup("External tool permissions") { permissions.padding(.top,14) }
                                    }
                                } else if !workflow || inventory?.external.isEmpty == false {
                                    permissions
                                } else {
                                    Text("Action permissions").font(.system(size:16,weight:.semibold))
                                    Text("Once a host is ready, choose its environment here and enable access. An open terminal isn’t required.")
                                        .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                                }
                                HStack(alignment:.top,spacing:8) {
                                    Image(systemName:"lock").foregroundStyle(Ink.quiet)
                                    Group {
                                        if workflow {
                                            Text("[Olonghon](https://github.com/ponickkhan/olonghon) enforces these rules for Shurongo tools, including in linked chats. Direct connections have separate access.")
                                                .tint(Ink.mint)
                                        } else {
                                            Text("Only lab tools use these rules. Saved connections and other terminals stay outside this session.")
                                        }
                                    }.fixedSize(horizontal:false,vertical:true).lineSpacing(2)
                                }.font(.callout).foregroundStyle(Ink.quiet).padding(.horizontal,6)
                            }
            recentRuns
        }.padding(.vertical,18).padding(.horizontal,3)
    }

    private var blocked:Bool { workflow ? (inventory?.selection(policy).isEmpty ?? true) : InvestigationPlan(policy,includeAsk:true,operation:.custom).sources.isEmpty }
    private var canSend:Bool {
        enabled && !model.busy && journal.warning == nil && !blocked && InvestigationPlan.validQuestion(question)
    }

    private func submit() {
        guard canSend else { return }
        model.start(client,in:tabs,includeAsk:true,operation:action,question:question)
        question = ""
        enteringQuestion = false
    }

    private var composer:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(spacing:8) {
                Text("Ask \(client.title)").font(.system(size:16,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(workflow ? "Project session" : "Read only").font(.callout).foregroundStyle(Ink.quiet)
            }.frame(height:26)
            HStack(alignment:.bottom,spacing:8) {
                TextField("Project request",text:$question,
                          prompt:Text(workflow ? "What would you like to do?" : "Ask about the worker, sync log or jobs…").foregroundColor(Ink.quiet),
                          axis:.vertical)
                    .textFieldStyle(.plain).font(.system(size:14)).lineLimit(2...5)
                    .focused($enteringQuestion).onSubmit(submit)
                    .accessibilityLabel("Project request")
                    .accessibilityIdentifier("agents.question")
                Button(action:submit) {
                    Image(systemName:"arrow.up").font(.system(size:14,weight:.semibold))
                        .foregroundStyle(canSend ? Ink.canvas : Ink.quiet)
                        .frame(width:28,height:28).background(canSend ? Ink.white : Ink.subtle,in:Circle())
                }.buttonStyle(.plain).disabled(!canSend).keyboardShortcut(.return,modifiers:.command)
                    .accessibilityLabel("Send question").help("Send question (⌘Return)")
            }.padding(12).background(Ink.panel,in:RoundedRectangle(cornerRadius:9))
                .overlay { RoundedRectangle(cornerRadius:9).strokeBorder(enteringQuestion ? Ink.mint : Ink.line) }
            Group {
                if workflow && discovery.scanning.contains(item.id) { Text("Checking project connections…") }
                else if workflow && discovery.errors[item.id] != nil { Text("Check the tool server in MCP settings.") }
                else if workflow && inventory == nil && !resources.issues.isEmpty { Text("Fix one SSH connection below to continue. Your question will stay here.") }
                else if workflow && inventory == nil { Text("Edit the project to add an SSH host, or choose a tool server in MCP settings.") }
                else if blocked && workflow && !resources.hosts.isEmpty { Text("In Action permissions, enable access and set the actions you need to Allow or Ask.") }
                else if blocked { Text("Set a tool to Allow or Ask to send a request.") }
                else if question.utf8.count > 1000 { Text("Shorten your question to 1,000 bytes or less.") }
                else if running && model.plan?.operation == action { Text(model.state) }
                else if workflow { Text("Your request and tool results go to \(client.title). Omit secrets.") }
                else { Text("Your question and filtered results go to \(client.title). Omit secrets.") }
            }.font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            if let result, result.operation == action {
                runResult(result)
            }
        }
    }

    private var serverStatus:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                let sshOnly = inventory?.provider.builtIn ?? (discovery.errors[item.id] == nil)
                Text(sshOnly ? "SSH connections" : "Connected tools").font(.system(size:16,weight:.semibold))
                Spacer()
                if sshOnly {
                    Button("Edit project…") { tabs.editingProject = item }.buttonStyle(AgentButtonStyle(quiet:true)).disabled(model.busy)
                } else {
                    Button("Manage tools…") { tabs.showMCPSettings = true }.buttonStyle(AgentButtonStyle(quiet:true))
                }
            }
            if let error = discovery.errors[item.id] {
                Text(error).foregroundStyle(Ink.warning)
            } else if discovery.scanning.contains(item.id) {
                ProgressView().controlSize(.small)
            } else if let inventory {
                HStack(spacing:12) {
                    Image(systemName:"server.rack").font(.system(size:18)).foregroundStyle(Ink.symbol)
                    VStack(alignment:.leading,spacing:4) {
                        Text(inventory.provider.title).fontWeight(.medium)
                        Text("\(inventory.tools.count) discovered · \(inventory.selection(policy).count) available to \(client.title)").foregroundStyle(Ink.quiet).font(.callout)
                    }
                    Spacer()
                    Button { Task { await discovery.refresh(item.id) } } label: { Image(systemName:"arrow.clockwise") }
                        .buttonStyle(AgentButtonStyle(quiet:true)).disabled(model.busy).help("Refresh tools")
                }
                if inventory.provider.builtIn {
                    Button("Try a request") { draft("Check uptime and disk usage for the available hosts.") }
                        .buttonStyle(.plain).foregroundStyle(Ink.mint).font(.callout)
                } else if inventory.provider.Checksum.isEmpty {
                    Button("Try a request") { draft("How many messages are in the mail queue and how many API builds failed?") }
                        .buttonStyle(.plain).foregroundStyle(Ink.mint).font(.callout)
                }
            }
            if resources.hosts.isEmpty && resources.issues.isEmpty {
                Text("Add a saved SSH host with an environment and a key to this project to enable action permissions.").font(.callout).foregroundStyle(Ink.quiet)
                if inventory?.provider.builtIn == false || discovery.errors[item.id] != nil {
                    Button("Edit project…") { tabs.editingProject = item }.buttonStyle(AgentButtonStyle(quiet:true)).disabled(model.busy)
                }
            }
            if !resources.issues.isEmpty {
                AgentSSHRepairs(project:item,problems:resources.issues)
            }
            if resources.files + resources.tunnels > 0 {
                let files = resources.files == 1 ? "1 file connection" : "\(resources.files) file connections"
                let tunnels = resources.tunnels == 1 ? "1 tunnel" : "\(resources.tunnels) tunnels"
                Text(files+" · "+tunnels+" · Listed only").foregroundStyle(Ink.quiet).font(.callout)
                if resources.tunnels > 0 {
                    Text("Start saved tunnels in Port forwarding. Agents can’t start or stop them.").font(.callout).foregroundStyle(Ink.quiet)
                    Button("Open Port forwarding") { tabs.selected = "Port forwarding" }
                        .buttonStyle(AgentButtonStyle(quiet:true))
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing:12) {
            Text("Agents").pageTitle().accessibilityAddTraits(.isHeader)
            Rectangle().fill(Ink.line).frame(width:1,height:19)
            Text(item.name).font(.system(size:14)).foregroundStyle(Ink.quiet).lineLimit(1)
            Spacer(minLength:0)
            Button { tabs.selected="Monitor" } label: {
                Label("Monitor",systemImage:"waveform.path.ecg")
            }.buttonStyle(AgentButtonStyle(quiet:true))
            Button { tabs.openAgentLog() } label: {
                Label("Audit trail",systemImage:"list.bullet.rectangle")
            }.buttonStyle(AgentButtonStyle(quiet:true)).help("Open this project in Activity log")
            Button { tabs.showMCPSettings = true } label: {
                HStack(spacing:9) {
                    if clients.isEmpty {
                        Text("MCP settings")
                    } else {
                        MCPIndicator(status:model.mcpStatus(item.id,client))
                    }
                    Rectangle().fill(Ink.line).frame(width:1,height:14)
                    Image(systemName:"slider.horizontal.3")
                }
            }.buttonStyle(AgentButtonStyle()).help("MCP settings for this project")
                .accessibilityLabel(clients.isEmpty ? "MCP settings" : "MCP settings · " + client.title + " · " + model.mcpStatus(item.id,client).rawValue)
                .accessibilityIdentifier("agents.mcpSettings")
        }
    }

    private var recentRuns: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("Recent runs").font(.system(size:16,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { history = true } label: {
                    HStack(spacing:5) {
                        Text("Run history")
                        Image(systemName:"chevron.right").font(.system(size:10,weight:.semibold))
                    }
                }.buttonStyle(AgentButtonStyle(quiet:true))
            }
            if recent.isEmpty {
                HStack(spacing:12) {
                    Image(systemName:"clock.arrow.circlepath").font(.system(size:20))
                    Text("No runs yet for \(client.title).").font(.system(size:13))
                }.foregroundStyle(Ink.quiet).frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.vertical,16)
            } else {
                ForEach(recent) { row in
                    Button {
                        if row.operation != nil { tabs.openAgentLog(run:row.id) }
                        else { history = true }
                    } label: {
                        HStack(spacing:9) {
                            Image(systemName:row.icon).foregroundStyle(row.tint).frame(width:17)
                            Text(row.operation?.rawValue ?? AgentOperation.investigation.rawValue)
                                .fontWeight(.medium).lineLimit(1)
                            Spacer(minLength:3)
                            Text(row.outcome).foregroundStyle(Ink.quiet)
                            Group {
                                if Calendar.current.isDateInToday(row.date) { Text(row.date,style:.time) }
                                else { Text(row.date,format:.dateTime.month(.abbreviated).day()) }
                            }.monospacedDigit().foregroundStyle(Ink.quiet)
                                .frame(width:66,alignment:.trailing).lineLimit(1)
                        }.font(.system(size:12)).padding(.vertical,7).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(row.operation == nil ? "Run history" : "View run in Activity log")
                }
            }
        }
    }

    private func operationRow(_ operation: AgentOperation) -> some View {
        let plan = InvestigationPlan(policy,includeAsk:true,operation:operation)
        let active = running && model.plan?.operation == operation
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:13) {
                operationIcon(operation)
                VStack(alignment:.leading,spacing:5) {
                    Text(operation.rawValue).font(.system(size:15,weight:.semibold))
                    Text(detail(plan)).font(.system(size:13)).lineSpacing(2)
                        .foregroundStyle(plan.sources.isEmpty ? Ink.warning : Ink.quiet)
                        .fixedSize(horizontal:false,vertical:true)
                    if active { Text(model.state).font(.callout).foregroundStyle(Ink.mint) }
                }
                Spacer(minLength:0)
                controls(plan,active:active).fixedSize()
            }.frame(minHeight:50)
            if let result, result.operation == operation {
                runResult(result)
            }
        }.padding(.vertical,17)
    }

    private func runResult(_ result:InvestigationRecord) -> some View {
        VStack(alignment:.leading,spacing:10) {
            if result.operation == .custom || result.operation == .workflow, let question = model.lastQuestion {
                Text(verbatim:question).fontWeight(.medium)
                    .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                Rectangle().fill(Ink.line).frame(height:1)
            }
            InvestigationResult(row:result,answer:model.answer)
            Button { tabs.openAgentLog(run:result.id) } label: {
                Label("View run in Activity log",systemImage:"arrow.up.right")
            }.buttonStyle(.plain).font(.callout).foregroundStyle(Ink.mint)
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).surface(10,color:Ink.panel)
    }

    private func detail(_ plan: InvestigationPlan) -> String {
        if plan.sources.isEmpty {
            return plan.operation == .recovery ? "Requires health and restart access" : "Blocked by project permissions"
        }
        switch plan.operation {
        case .health: return "Check the app and worker status."
        case .workflow, .custom: return "Choose tools as needed."
        case .investigation: return "Trace the failed nightly job."
        case .recovery: return "Restart only if offline. Verify with two checks."
        }
    }

    private func operationIcon(_ operation: AgentOperation) -> some View {
        let name: String
        switch operation {
        case .workflow, .custom: name = "text.bubble"
        case .health: name = "waveform.path.ecg"
        case .investigation: name = "doc.text.magnifyingglass"
        case .recovery: name = "arrow.clockwise"
        }
        return Image(systemName:name).font(.system(size:17,weight:.medium))
            .foregroundStyle(Ink.symbol).frame(width:24,height:30).accessibilityHidden(true)
    }

    @ViewBuilder private func controls(_ plan:InvestigationPlan,active:Bool) -> some View {
        if active {
            ProgressView().controlSize(.small)
        } else {
            let restart = plan.operation == .recovery
            let needsApproval = restart ? !plan.extra.isEmpty : plan.allowed.isEmpty
            let mixed = !plan.extra.isEmpty && !needsApproval
            let blocked = plan.sources.isEmpty
            VStack(alignment:.trailing,spacing:8) {
                Button {
                    model.start(client,in:tabs,includeAsk:needsApproval,operation:plan.operation)
                } label: {
                    HStack(spacing:6) {
                        if blocked { Image(systemName:"lock") }
                        else if !needsApproval { Image(systemName:restart ? "arrow.clockwise" : "play.fill").font(.system(size:10)) }
                        Text(blocked ? "Blocked" : needsApproval ? "Review…" : restart ? "Restart once" : mixed ? "Run allowed only" : "Run")
                    }.frame(minWidth:64)
                }.buttonStyle(AgentButtonStyle()).disabled(blocked)
                    .accessibilityIdentifier("agent.start." + plan.operation.rawValue)
                    .accessibilityLabel((blocked ? "Blocked " : needsApproval ? "Review " : mixed ? "Run allowed only " : "Run ") + plan.operation.rawValue)
                    .help(blocked ? "Change project permissions" : restart ? "Starts a replacement only if offline. No job replay." :
                        "Use " + (needsApproval ? plan.extra : plan.allowed).map(\.title).joined(separator:", "))
                if mixed {
                    Button("Ask for \(plan.extra.count) more…") {
                        model.start(client,in:tabs,includeAsk:true,operation:plan.operation)
                    }.buttonStyle(.plain).font(.callout).foregroundStyle(Ink.mint)
                        .help("Include " + plan.extra.map(\.title).joined(separator:", "))
                }
            }.disabled(!enabled || model.busy || journal.warning != nil)
        }
    }

    private var permissions: some View {
        VStack(alignment:.leading,spacing:0) {
            HStack(spacing:9) {
                OlonghonMark()
                Text("Tool permissions").font(.system(size:16,weight:.semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Reset to Ask") {
                    var next = workflow ? policy : InvestigationPolicy()
                    next.resources = policy.resources
                    next.tools = workflow ? nil : policy.tools
                    next.invalid = nil
                    model.setPolicy(next,project:item.id,client:client)
                }
                    .font(.callout).buttonStyle(.plain).foregroundStyle(Ink.mint)
                    .help("Reset to Ask for \(client.title)").accessibilityLabel("Reset to Ask")
                    .disabled(model.busy || policy == .init() || journal.warning != nil)
            }.frame(height:26).padding(.bottom,11)
            HStack(spacing:0) {
                Text(workflow ? "Tool" : "Lab tool")
                Spacer(minLength:0)
                ForEach(InvestigationRule.allCases,id:\.self) { option in
                    Text(option.rawValue).frame(width:AgentRulePicker.columnWidth)
                }
            }.font(.system(size:11,weight:.medium)).foregroundStyle(Ink.quiet).frame(height:28)
            if workflow {
                ForEach(inventory?.external ?? []) { tool in
                    Rectangle().fill(Ink.line).frame(height:1)
                    HStack(spacing:0) {
                        VStack(alignment:.leading,spacing:4) {
                            Text(tool.label).font(.system(size:13,weight:.medium)).lineLimit(2)
                            Text(tool.ReadOnly ? "Read only¹" : "May make changes").font(.caption).foregroundStyle(tool.ReadOnly ? Ink.quiet : Ink.warning)
                        }.help(tool.Name + "\n" + tool.Description)
                        Spacer(minLength:0)
                        AgentRulePicker(title:tool.Name,rule:Binding(get:{ policy[tool] },set:{ mode in
                            var next = policy
                            next[tool] = mode
                            model.setPolicy(next,project:item.id,client:client)
                        })).disabled(model.busy || journal.warning != nil)
                    }.frame(minHeight:56)
                }
            }
            ForEach(workflow ? [] : DiagnosticSource.allCases,id:\.self) { source in
                Rectangle().fill(Ink.line).frame(height:1)
                permission(source).frame(minHeight:48)
            }
            Rectangle().fill(Ink.line).frame(height:1).padding(.bottom,14)
            Text(workflow ? "Allow covers all valid inputs. Ask checks each call. Block hides the tool.\n\n¹ Reported by the connected server." : "Olonghon checks each tool \(client.title) requests. Allow runs silently. Ask requires your approval.")
                .font(.callout).lineSpacing(2).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func permission(_ source: DiagnosticSource) -> some View {
        let rule = Binding<InvestigationRule>(get:{ policy[source] },set:{ value in
            var updated = policy
            updated[source] = value
            model.setPolicy(updated,project:item.id,client:client)
        })
        let read = running && (model.reads.contains(source.rawValue) || (source == .health && model.reads.contains("worker.preflight")))
        let excluded = running && model.plan?.sources.contains(source) == false
        return HStack(spacing:0) {
            VStack(alignment:.leading,spacing:3) {
                Text(source.title).font(.system(size:13,weight:.medium))
                if read { Text("Read").foregroundStyle(Ink.live).font(.caption) }
                else if excluded { Text("Excluded").font(.caption).foregroundStyle(Ink.quiet) }
                else if source == .restart { Text("Can’t be undone").foregroundStyle(Ink.quiet).font(.caption) }
            }.help(source.detail)
            Spacer(minLength:0)
            AgentRulePicker(title:"\(client.title) · \(source.title)",rule:rule)
                .disabled(model.busy || journal.warning != nil)
                .accessibilityIdentifier("permission." + source.rawValue)
        }
    }
}

extension InvestigationRecord {
    // Earlier previews required a closed audit for these two outcomes,
    // but did not persist the closure flag separately.
    var confirmedClosed: Bool { auditClosed ?? (outcome == "Completed" || outcome == "Revoked") }
    var noGrant: Bool { reads.isEmpty && !confirmedClosed && ["No evidence","MCP off","Blocked","Denied","Audit unavailable","Client unavailable","Could not verify client"].contains(outcome) }
    var tint: Color { outcome == "Completed" ? Ink.live : noGrant || outcome == "Cancelled" ? Ink.quiet : Ink.warning }
    var icon: String {
        switch outcome {
        case "Completed": return "checkmark.circle.fill"
        case "Revoked", "Cancelled": return "stop.circle"
        case "MCP off": return "power"
        case "Blocked","Denied": return "lock.fill"
        default: return "exclamationmark.triangle"
        }
    }
    var summary: String {
        if noGrant { return "No access granted" }
        if operation == .workflow { return "\(delivered) \(delivered == 1 ? "result" : "results") · \(bytes) B" }
        if operation == .recovery && outcome == "Completed" { return "1 restart · 2 probes passed" }
        if !confirmedClosed { return "Closure unconfirmed" }
        let count = reads.count == 1 ? "1 read" : "\(reads.count) reads"
        return "\(count) · \(delivered) authorized · \(bytes) B"
    }
    var mode: String? {
        guard let prompted, let requested, !requested.isEmpty else { return nil }
        if prompted.isEmpty { return confirmedClosed ? "No approval requested" : nil }
        return (operation == .custom || operation == .workflow) && prompted.count > 1 ? "Asked \(prompted.count) times" : "Asked once"
    }
    var explanation: String {
        switch outcome {
        case "MCP off": return "MCP was disabled for this client. No agent was launched."
        case "Blocked": return "Project rules prevented this operation. No agent was launched."
        case "Recovery interrupted": return "The session ended before a restart was dispatched. Check the Activity log for details."
        case "Needs review": return "The restart may have reached the worker. Recovery is unconfirmed. Check the audit trail before taking further action."
        case "No evidence": return "No lab data was read. Ask about worker health, the sync log or job history. Use the restart shortcut for recovery."
        case "Tool outcome unknown": return "The tool may have run. Check the service before trying again."
        case "No tools used": return "The agent used no tools. Try a request supported by the connected service."
        case "Tool session interrupted": return "Check the server and refresh the tool list. Review earlier calls in Activity log."
        case "Denied" where operation == .workflow: return "Access was declined. Check Activity log for any earlier calls."
        case "Denied" where !reads.isEmpty: return "Further access was declined. Earlier reads are recorded in the audit trail."
        case "Denied": return "The request was declined or expired. No lab data was read."
        case "Client unavailable", "Could not verify client":
            return "Open MCP settings and choose Setup help for \(client) to check its installation and sign-in."
        case "Cancelled": return "The operation stopped before access was confirmed."
        case "Revoked" where confirmedClosed:
            if delivered == 0 { return "Olonghon stopped access before authorizing any results." }
            return "Olonghon stopped further access. \(delivered) of \(requested?.count ?? 3) results were already authorized."
        default: return "No verified answer is available. Check the session in History before retrying."
        }
    }
}

struct InvestigationResult: View {
    let row: InvestigationRecord
    let answer: String?
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:7) {
                Image(systemName:row.icon).foregroundStyle(row.tint)
                Text(row.outcome).foregroundStyle(row.tint).fontWeight(.semibold)
                if let mode = row.mode { Text(mode).foregroundStyle(Ink.quiet) }
                Spacer()
                if row.confirmedClosed { Image(systemName:"lock").foregroundStyle(Ink.quiet).help("Access closed").accessibilityLabel("Access closed") }
                Text(row.date,style:.time).foregroundStyle(Ink.quiet)
            }.font(.callout).fixedSize(horizontal:false,vertical:true)
            if let requested = row.requested, row.outcome == "Completed", row.operation != .recovery {
                Text(row.operation == .workflow ? row.reads.joined(separator:" · ") : requested.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" · "))
                    .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            }
            // Model output is plain selectable text. Do not create clickable links.
            Text(verbatim:answer?.replacingOccurrences(of:"**",with:"")
                .replacingOccurrences(of:"^- ",with:"• ",options:[.regularExpression,.anchored])
                .replacingOccurrences(of:"\n- ",with:"\n• ") ?? row.explanation)
                .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        }
    }
}

struct AccessStrip: View {
    let tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    var body: some View {
        if model.owner == tabs.workspaceID {
            PermissionRow(model:model).padding(.horizontal,24).padding(.vertical,12).background(Ink.bar)
                .overlay(alignment:.bottom) { Rectangle().fill(Ink.line).frame(height:1) }
        }
        ForEach(model.sessions.keys.sorted(by:{$0.uuidString<$1.uuidString}),id:\.self) { id in
            if let run=model.sessions[id],run.owner==tabs.workspaceID {
                PermissionRow(model:run).padding(.horizontal,24).padding(.vertical,6).background(Ink.bar)
                    .overlay(alignment:.bottom){ Divider() }
            }
        }
    }
}

private struct PermissionRow: View {
    @ObservedObject var model:WorkspaceInvestigation
    var body: some View {
        HStack(spacing:12) {
            if let kind = InvestigationClient.Kind.allCases.first(where:{ $0.title == model.clientName }) {
                ClientMark(kind:kind,size:25)
            }
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:9) {
                    Text(model.clientName).fontWeight(.semibold)
                    MCPIndicator(status:model.runStatus)
                }
                Text(verbatim:model.chatLabel ?? model.plan?.operation.rawValue ?? model.state).font(.callout).foregroundStyle(Ink.quiet).lineLimit(1)
            }
            Spacer(minLength:5)
            if let end = model.expires, model.canStop {
                if model.plan?.operation != .recovery && model.plan?.operation != .workflow {
                    Text(model.plan?.operation == .custom
                         ? "\(model.reads.count) reads · \(model.plan?.sources.count ?? 0) max"
                         : "\(model.reads.count) of \(model.plan?.sources.count ?? 0) reads")
                        .monospacedDigit().foregroundStyle(Ink.quiet).font(.callout)
                } else {
                    Text(model.state).font(.callout).foregroundStyle(Ink.quiet)
                }
                HStack(spacing:5) {
                    Image(systemName:"timer")
                    Text(timerInterval:Date.now...max(Date.now,end),countsDown:true)
                        .monospacedDigit().frame(width:34,alignment:.leading)
                }.font(.callout).foregroundStyle(Ink.quiet).accessibilityLabel("Time remaining")
            }
            if model.canStop {
                StopInvestigation(model:model,approved:model.expires != nil).frame(width:136,height:30)
            }
        }
    }
}

// Keep the same native control mounted from client verification through delivery.
private struct StopInvestigation: NSViewRepresentable {
    let model:WorkspaceInvestigation
    let approved: Bool
    func makeCoordinator() -> Handler { Handler() }
    @MainActor final class Handler: NSObject {
        weak var session:WorkspaceInvestigation?
        @objc func stop() { session?.revoke(reason:"Stopped by operator") }
    }
    func makeNSView(context:Context) -> NSButton {
        let button = NSButton(title:"Cancel",target:context.coordinator,action:#selector(Handler.stop))
        button.bezelStyle = .rounded
        button.hasDestructiveAction = true
        button.setAccessibilityIdentifier("investigation.revoke")
        #if OLONGHON_DIALOG_TEST
        WorkspaceTest.revokeButton = button
        #endif
        return button
    }
    func updateNSView(_ button:NSButton, context:Context) {
        context.coordinator.session=model
        button.title = approved ? "Revoke access" : "Cancel"
        if let label=model.chatLabel { button.setAccessibilityLabel(button.title+" for "+label) }
        button.toolTip = approved ? "Stop further access. A dispatched restart cannot be undone." : "Cancel this request"
    }
}

private struct InvestigationHistory: View {
    let project: Project
    let workspace: UUID
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @State private var expanded: UUID?
    private var records: [InvestigationRecord] { model.records.filter { $0.project == project.id } }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                VStack(alignment:.leading,spacing:3) {
                    Text("Run history").font(.title2.bold())
                    Text(project.name).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if model.owner == workspace { PermissionRow(model:model) }
            ForEach(model.sessions.keys.sorted(by:{$0.uuidString<$1.uuidString}),id:\.self) { id in
                if let run=model.sessions[id],run.owner==workspace {PermissionRow(model:run)}
            }
            if records.isEmpty {
                ContentUnavailableView("No runs yet",systemImage:"clock.arrow.circlepath",
                    description:Text("Completed and stopped sessions will appear here."))
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:0) {
                        ForEach(Array(records.enumerated()),id:\.element.id) { i,row in
                            if i == 0 || !Calendar.current.isDate(records[i-1].date,inSameDayAs:row.date) {
                                Text(row.date,format:.dateTime.weekday(.wide).month(.wide).day().year())
                                    .font(.callout.bold()).foregroundStyle(Ink.quiet).padding(.vertical,10)
                            }
                            entry(row)
                            Rectangle().fill(Ink.line).frame(height:1)
                        }
                    }
                }
            }
            Text("Shurongo keeps the last 100 sessions across projects. History excludes answers and log contents.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }.padding(22).frame(width:724,height:490).background(Ink.canvas).foregroundStyle(Ink.white)
    }

    private func entry(_ row:InvestigationRecord) -> some View {
        let open = expanded == row.id
        return VStack(alignment:.leading,spacing:0) {
            Button {
                expanded = open ? nil : row.id
            } label: {
                HStack(spacing:10) {
                    Image(systemName:open ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).frame(width:12).foregroundStyle(Ink.quiet)
                    Text(row.date,format:.dateTime.hour().minute().second())
                        .monospacedDigit().foregroundStyle(Ink.quiet).frame(width:92,alignment:.leading)
                    if let kind = InvestigationClient.Kind.allCases.first(where:{ $0.title == row.client }) {
                        ClientMark(kind:kind,size:20)
                    }
                    VStack(alignment:.leading,spacing:3) {
                        Text(row.client).fontWeight(.medium)
                        Text(row.operation?.rawValue ?? "Investigate nightly sync").font(.caption).foregroundStyle(Ink.quiet)
                    }.frame(width:138,alignment:.leading)
                    Label(row.outcome,systemImage:row.icon).foregroundStyle(row.tint)
                    Spacer(minLength:2)
                    Text(row.summary).font(.callout).foregroundStyle(Ink.quiet)
                }.padding(.vertical,14).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "Hide session details" : "Show session details")
            if open {
                VStack(alignment:.leading,spacing:6) {
                    Text(row.operation?.rawValue ?? "Investigate nightly sync").fontWeight(.medium)
                    if let mode = row.mode {
                        Text(mode + (row.prompted?.isEmpty == false ? " · " +
                            (row.prompted ?? []).compactMap { DiagnosticSource(rawValue:$0)?.title }.joined(separator:", ") : ""))
                    }
                    if !row.reads.isEmpty {
                        Text(row.operation == .workflow ? "Tools · " + row.reads.joined(separator:" → ") : "Read from lab · " + row.reads.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" → "))
                    }
                    if let starts = row.workerStarts { Text("Worker starts recorded · " + String(starts)) }
                    if row.confirmedClosed { Text("Access closed · \(row.bytes) bytes authorized for \(row.client)") }
                    if row.outcome != "Completed" { Text(row.explanation) }
                    if row.operation != nil {
                        Button("View audit trail") {
                            dismiss()
                            tabs.openAgentLog(run:row.id)
                        }.buttonStyle(.link)
                    }
                }.font(.callout).foregroundStyle(Ink.quiet)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(12).directoryPanel().padding(.bottom,12)
            }
        }
    }
}
#endif
