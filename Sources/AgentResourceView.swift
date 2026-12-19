#if OLONGHON_WORKSPACE
import SwiftUI

struct AgentResourceView:View {
    let project:UUID
    let client:InvestigationClient.Kind
    let catalog:ResourceCatalog
    let policy:InvestigationPolicy
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @ObservedObject private var journal = AgentAudit.shared
    @State private var selected:SessionEnvironment?
    @State private var confirm = false
    @State private var editing = false
    @State private var draft = QueryScope()
    private var profile:ResourcePolicy { policy.resources ?? ResourcePolicy() }
    private var env:SessionEnvironment {
        if let selected, catalog.environments.contains(selected) { return selected }
        return catalog.environments.first ?? .production
    }
    private var hosts:[ResourceHost] { catalog.hosts.filter { $0.env == env } }
    private var active:[ResourceHost] { hosts.filter { profile.routes.contains($0.route) } }

    private func save(_ value:ResourcePolicy) {
        guard ResourceCatalog.load(project) == catalog, policy == InvestigationPolicy.load(project,client) else {
            Task { await ProjectDiscovery.shared.refresh(project) }
            return
        }
        var next = policy
        next.resources = value
        model.setPolicy(next,project:project,client:client)
    }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Action permissions").font(.system(size:16,weight:.semibold))
                Spacer()
                Picker("Environment",selection:Binding(get:{ env },set:{ selected = $0 })) {
                    ForEach(catalog.environments,id:\.self) { e in Text(e.rawValue).tag(e) }
                }.labelsHidden().fixedSize().accessibilityLabel("Environment")
            }
            VStack(alignment:.leading,spacing:8) {
                ForEach(hosts) { item in
                    HStack(spacing:9) {
                        Image(systemName:"server.rack").foregroundStyle(Ink.symbol)
                        VStack(alignment:.leading,spacing:2) {
                            Text(item.host.title).lineLimit(1).fontWeight(.medium).help(item.host.address)
                            Text(item.alias).font(.caption.monospaced()).textSelection(.enabled).foregroundStyle(Ink.quiet)
                        }
                        Spacer()
                        Text(profile.routes.contains(item.route) ? "Enabled" : "Off").font(.callout).foregroundStyle(Ink.quiet)
                    }
                }
                HStack {
                    if active.count < hosts.count {
                        Button(active.isEmpty ? "Enable access…" : "Include new hosts…") { confirm = true }
                            .buttonStyle(AgentButtonStyle())
                    }
                    if !active.isEmpty {
                        Button("Turn off") {
                            var next = profile
                            next.routes.subtract(hosts.map(\.route))
                            save(next)
                        }.buttonStyle(AgentButtonStyle(quiet:true))
                    }
                }
            }.padding(12).directoryPanel()
            HStack {
                Image(systemName:"cylinder").foregroundStyle(Ink.quiet)
                Text(profile.scope(env).database+" / "+profile.scope(env).schema)
                    .font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("SQL scope…") { draft = profile.scope(env); editing = true }
                    .buttonStyle(AgentButtonStyle(quiet:true))
            }
            Text("Query rows and command output are shared with "+client.title+".")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            VStack(spacing:0) {
                HStack(spacing:0) {
                    Text("Action")
                    Spacer()
                    ForEach(InvestigationRule.allCases,id:\.self) { mode in
                        Text(mode.rawValue).frame(width:AgentRulePicker.columnWidth)
                    }
                }.font(.system(size:11,weight:.medium)).foregroundStyle(Ink.quiet).frame(height:26)
                ForEach(ResourceAction.allCases,id:\.self) { action in
                    Rectangle().fill(Ink.line).frame(height:1)
                    HStack(spacing:0) {
                        Text(action.label).font(.system(size:13,weight:.medium)).fixedSize(horizontal:false,vertical:true)
                        Spacer(minLength:4)
                        AgentRulePicker(title:env.rawValue+" · "+action.label,rule:Binding(get:{ profile[env,action] },set:{ mode in
                            var next = profile
                            next[env,action] = mode
                            save(next)
                        }))
                    }.frame(minHeight:41)
                }
            }
            if profile[env,.restart_failed] == .allow {
                Text("Allow can restart any failed systemd service accessible to the SSH account without asking.")
                    .font(.callout).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
            }
            Button("Restore defaults") {
                var next = profile
                for action in ResourceAction.allCases { next[env,action] = action.baseline(env) }
                save(next)
            }.buttonStyle(AgentButtonStyle(quiet:true))
        }
        .disabled(model.busy || journal.warning != nil || policy.invalid == true)
        .sheet(isPresented:$editing) {
            VStack(alignment:.leading,spacing:16) {
                Text("PostgreSQL · "+env.rawValue).font(.title2.bold())
                Text("Use a schema containing only data this agent may see. Each enabled host uses the same database and schema names.")
                    .fixedSize(horizontal:false,vertical:true)
                Grid(alignment:.leading,horizontalSpacing:14,verticalSpacing:12) {
                    GridRow { Text("Database"); TextField("postgres",text:$draft.database) }
                    GridRow { Text("Schema"); TextField("agent_read",text:$draft.schema) }
                }
                Text(draft.valid ? "Up to 25 rows and 4 KB per read. Changing scope resets Allow to Ask. Use a restricted database role." : "Use lowercase letters, numbers and underscores. Choose a user schema.")
                    .foregroundStyle(draft.valid ? Ink.quiet : Ink.warning).fixedSize(horizontal:false,vertical:true)
                HStack {
                    Spacer()
                    Button("Cancel") { editing = false }.keyboardShortcut(.cancelAction)
                    Button("Save") {
                        var next = profile
                        next.setScope(draft,environment:env)
                        save(next)
                        editing = false
                    }.keyboardShortcut(.defaultAction).disabled(!draft.valid)
                }
            }.padding(24).frame(width:410)
        }
        .alert("Enable "+env.rawValue+" for "+client.title+"?",isPresented:$confirm) {
            Button("Cancel",role:.cancel) {}
            Button("Enable access") {
                var next = profile
                next.routes.formUnion(hosts.map(\.route))
                save(next)
            }
        } message: {
            let endpoints = hosts.map { $0.host.address+":"+($0.host.port.isEmpty ? "22" : $0.host.port) }.joined(separator:"\n")
            let silent = ResourceAction.allCases.filter { profile[env,$0] == .allow }.map(\.label).joined(separator:", ")
            Text(endpoints+"\n\nRuns without asking · "+(silent.isEmpty ? "None" : silent)+"\n\nApplies to this project and linked chats. Host aliases, query rows and terminal output can reach your AI provider.")
        }
    }
}
#endif
