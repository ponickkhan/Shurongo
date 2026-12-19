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
        if model.owner == tabs.workspaceID { return model.clientName + " · " + model.state }
        if let last = model.records.first(where:{ $0.project == item.id }) {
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

struct AgentsPage: View {
    let item: Project
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @ObservedObject private var journal = AgentAudit.shared
    @State private var history = false
    @AppStorage("olonghon.preferredClient") private var client = InvestigationClient.Kind.claude
    private var enabled: Bool { ProjectMCP.enabled(item.id,client) }
    private var policy: InvestigationPolicy { .load(item.id,client) }
    private var running: Bool { model.owner == tabs.workspaceID }
    private var result: InvestigationRecord? {
        guard !model.busy, model.lastProject == item.id,
              let row = model.records.first, row.client == client.title else { return nil }
        return row
    }

    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:10) {
                VStack(alignment:.leading,spacing:4) {
                    Text("Agents").pageTitle().accessibilityAddTraits(.isHeader)
                    Text(item.name).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer()
                Button { history = true } label: {
                    Label("Run history",systemImage:"clock.arrow.circlepath")
                }.buttonStyle(.plain).foregroundStyle(Ink.mint).padding(.trailing,8)
                Button { tabs.openAgentLog() } label: {
                    Label("Audit trail",systemImage:"list.bullet.rectangle")
                }.buttonStyle(ActionStyle(primary:false)).help("Open this project in Activity log")
            }
            ScrollView {
                VStack(alignment:.leading,spacing:22) {
                    HStack {
                        Picker("Agent",selection:$client) {
                            ForEach(InvestigationClient.Kind.allCases,id:\.rawValue) { kind in
                                Text(kind.title).tag(kind)
                            }
                        }.labelsHidden().pickerStyle(.segmented).controlSize(.large).fixedSize()
                            .disabled(model.busy).help("Choose an agent to run or configure")
                        Button { tabs.showMCPSettings = true } label: {
                            HStack(spacing:8) {
                                MCPIndicator(status:model.mcpStatus(item.id,client))
                                Image(systemName:"slider.horizontal.3").foregroundStyle(Ink.mint)
                            }.padding(.horizontal,10).frame(height:30).surface(8,color:Ink.field)
                        }.buttonStyle(.plain).help("MCP settings for this project")
                            .accessibilityLabel("MCP settings · " + client.title + " · " + model.mcpStatus(item.id,client).rawValue)
                            .accessibilityIdentifier("agents.mcpSettings")
                        Spacer()
                        Label("Disposable SSH lab",systemImage:"lock.shield")
                            .font(.callout).foregroundStyle(Ink.quiet)
                    }
                    if !enabled {
                        HStack {
                            Text("MCP is off for \(client.title) in this project. Your rules are saved.")
                            Spacer()
                            Button("MCP settings…") { tabs.showMCPSettings = true }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                        }.font(.callout).foregroundStyle(Ink.quiet)
                    }
                    if let warning = journal.warning { Text(warning).foregroundStyle(Ink.warning) }
                    VStack(alignment:.leading,spacing:11) {
                        HStack {
                            Text("Operations").font(.headline)
                            Spacer()
                            Text("5 min per run · Saved connections excluded")
                                .font(.callout).foregroundStyle(Ink.quiet)
                        }
                        VStack(spacing:0) {
                            ForEach(AgentOperation.allCases,id:\.self) { operation in
                                if operation != .health { DirectoryDivider() }
                                operationRow(operation)
                            }
                        }.directoryPanel()
                    }
                    permissions
                }.padding(.vertical,4)
            }.scrollBounceBehavior(.basedOnSize)
        }.pageInsets().frame(maxWidth:1040).frame(maxWidth:.infinity).background(Ink.canvas)
        #if OLONGHON_DIALOG_TEST
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("test.openHistory"))) { _ in history = true }
        #endif
        .sheet(isPresented:$history) { InvestigationHistory(project:item,workspace:tabs.workspaceID) }
    }

    private func operationRow(_ operation:AgentOperation) -> some View {
        let plan = InvestigationPlan(policy,includeAsk:true,operation:operation)
        let active = running && model.plan?.operation == operation
        return VStack(alignment:.leading,spacing:13) {
            ViewThatFits(in:.horizontal) {
                HStack(spacing:12) {
                    operationTitle(plan).fixedSize()
                    Spacer(minLength:0)
                    controls(plan,active:active).fixedSize()
                }
                VStack(alignment:.leading,spacing:12) {
                    operationTitle(plan)
                    controls(plan,active:active)
                }
            }
            if let result, result.operation == operation {
                VStack(alignment:.leading,spacing:10) {
                    InvestigationResult(row:result,answer:model.answer)
                    Button { tabs.openAgentLog(run:result.id) } label: {
                        Label("View run in Activity log",systemImage:"arrow.up.right")
                    }.buttonStyle(.plain).font(.callout).foregroundStyle(Ink.mint)
                }.padding(13).background(Ink.field,in:RoundedRectangle(cornerRadius:9))
            }
        }.frame(maxWidth:.infinity,alignment:.leading).padding(16)
    }

    private func operationTitle(_ plan:InvestigationPlan) -> some View {
        let health = plan.operation == .health
        let restart = plan.operation == .recovery
        return HStack(spacing:13) {
            Image(systemName:restart ? "arrow.clockwise.circle" : health ? "waveform.path.ecg" : "text.magnifyingglass")
                .font(.system(size:17,weight:.medium)).foregroundStyle(Ink.mint)
                .frame(width:37,height:37).background(Ink.highlight,in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:5) {
                Text(plan.operation.rawValue).font(.system(size:15,weight:.semibold))
                Text(plan.sources.isEmpty ? (restart ? "Requires worker health and restart access" : "Blocked by project permissions") :
                        restart ? "One restart if offline · Verify with two probes" :
                        health ? "App and worker status only" :
                        "Find the cause of the failed nightly job")
                    .font(.callout).foregroundStyle(plan.sources.isEmpty ? Ink.warning : Ink.quiet)
            }
        }
    }

    @ViewBuilder private func controls(_ plan:InvestigationPlan,active:Bool) -> some View {
        if active {
            HStack { ProgressView().controlSize(.small); Text(model.state).font(.callout) }
        } else {
            let restart = plan.operation == .recovery
            let needsApproval = restart ? !plan.extra.isEmpty : plan.allowed.isEmpty
            let mixed = !plan.extra.isEmpty && !needsApproval
            HStack(spacing:9) {
                if mixed {
                    Button("Ask for \(plan.extra.count) more…") {
                        model.start(client,in:tabs,includeAsk:true,operation:plan.operation)
                    }.buttonStyle(ActionStyle(primary:false)).help("Include " + plan.extra.map(\.title).joined(separator:", "))
                }
                Button {
                    model.start(client,in:tabs,includeAsk:needsApproval,operation:plan.operation)
                } label: {
                    Label(plan.sources.isEmpty ? "Blocked" :
                            restart ? (needsApproval ? "Review restart…" : "Restart once") : needsApproval ? "Review access…" : mixed ? "Run allowed only" : "Run",
                          systemImage:needsApproval ? "lock" : restart ? "arrow.clockwise" : "play.fill")
                }.buttonStyle(ActionStyle()).disabled(plan.sources.isEmpty)
                    .accessibilityIdentifier("agent.start." + plan.operation.rawValue)
                    .help(plan.sources.isEmpty ? "Change a permission below" : restart ? "Checks worker health, starts one replacement if offline and verifies it. No job replay." :
                            "Use " + (needsApproval ? plan.extra : plan.allowed).map(\.title).joined(separator:", "))
            }.disabled(!enabled || model.busy || journal.warning != nil)
        }
    }

    private var permissions: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                OlonghonMark()
                Text("Project permissions").font(.headline)
                Text("·  " + client.title).foregroundStyle(Ink.quiet)
                Spacer()
                Button("Reset to Ask") {
                    model.setPolicy(.init(),project:item.id,client:client)
                }.buttonStyle(.plain).foregroundStyle(Ink.mint).disabled(model.busy || policy == .init() || journal.warning != nil)
            }
            VStack(spacing:0) {
                ForEach(DiagnosticSource.allCases,id:\.self) { source in
                    if source != .health { DirectoryDivider() }
                    permission(source)
                }
            }.directoryPanel()
            Text("Allow skips the prompt. Ask requires approval for one run. Block prevents access.")
                .font(.callout).foregroundStyle(Ink.quiet)
            Text("Olonghon saves rules on this Mac. Filtered results may go to the AI provider. Saved connections stay private.")
                .font(.callout).foregroundStyle(Ink.quiet)
        }
    }

    private func permission(_ source: DiagnosticSource) -> some View {
        let rule = Binding<InvestigationRule>(get:{ policy[source] },set:{ value in
            var updated = policy
            updated[source] = value
            model.setPolicy(updated,project:item.id,client:client)
        })
        let read = running && model.reads.contains(source.rawValue)
        let excluded = running && model.plan?.sources.contains(source) == false
        return HStack(spacing:13) {
            Image(systemName:read ? "checkmark" : source.icon)
                .font(.system(size:15,weight:.medium)).foregroundStyle(read ? Ink.live : Ink.mint)
                .frame(width:33,height:33).background(Ink.field,in:RoundedRectangle(cornerRadius:8))
            VStack(alignment:.leading,spacing:4) {
                Text(source.title).font(.headline)
                Text(read ? "Read locally" : excluded ? "Excluded from this run" : source.detail).font(.callout).foregroundStyle(Ink.quiet)
            }
            Spacer(minLength:4)
            Picker(source.title,selection:rule) {
                ForEach(InvestigationRule.allCases,id:\.self) { option in Text(option.rawValue).tag(option) }
            }.labelsHidden().pickerStyle(.segmented).frame(width:224).controlSize(.large)
                .disabled(model.busy || journal.warning != nil).accessibilityLabel("\(client.title) · \(source.title)")
                .accessibilityIdentifier("permission." + source.rawValue)
        }.padding(.horizontal,16).padding(.vertical,13)
    }
}

private extension DiagnosticSource {
    var icon: String {
        switch self {
        case .health: return "waveform.path.ecg"
        case .log: return "text.alignleft"
        case .jobs: return "clock.arrow.circlepath"
        case .restart: return "arrow.clockwise.circle"
        }
    }
    var detail: String {
        switch self {
        case .health: return "App status and worker availability"
        case .log: return "Latest sync error with operator details masked"
        case .jobs: return "Failed job ID, status and reason"
        case .restart: return "Recovery only · Cannot undo a dispatched restart"
        }
    }
}

private extension InvestigationRecord {
    // Earlier previews required a closed audit for these two outcomes,
    // but did not persist the closure flag separately.
    var confirmedClosed: Bool { auditClosed ?? (outcome == "Completed" || outcome == "Revoked") }
    var noGrant: Bool { ["MCP off","Blocked","Denied","Audit unavailable","Client unavailable","Could not verify client"].contains(outcome) }
    var tint: Color { outcome == "Completed" ? Ink.live : noGrant || outcome == "Cancelled" ? Ink.quiet : Ink.warning }
    var icon: String {
        switch outcome {
        case "Completed": return "checkmark.circle.fill"
        case "Revoked", "Cancelled": return "stop.circle"
        case "Blocked","Denied": return "lock.fill"
        default: return "exclamationmark.triangle"
        }
    }
    var summary: String {
        if noGrant { return "No access granted" }
        if operation == .recovery && outcome == "Completed" { return "1 restart · 2 probes passed" }
        if !confirmedClosed { return "Closure unconfirmed" }
        let count = reads.count == 1 ? "1 read" : "\(reads.count) reads"
        return "\(count) · \(delivered) authorized · \(bytes) B"
    }
    var mode: String? {
        guard let prompted, let requested, !requested.isEmpty else { return nil }
        if prompted.isEmpty { return confirmedClosed ? "No prompt" : nil }
        return "Asked once"
    }
    var explanation: String {
        switch outcome {
        case "MCP off": return "MCP was disabled for this client. No agent was launched."
        case "Blocked": return "Project rules prevented this operation. No agent was launched."
        case "Recovery interrupted": return "The session ended before a restart was dispatched. Check the Activity log for details."
        case "Needs review": return "The restart may have reached the worker. Recovery is unconfirmed. Check the audit trail before taking further action."
        case "Denied": return "The request was declined or expired. No lab data was read."
        case "Client unavailable", "Could not verify client":
            return "Check that \(client) is installed and signed in, or choose another agent."
        case "Cancelled": return "The operation stopped before access was confirmed."
        case "Revoked" where confirmedClosed:
            if delivered == 0 { return "Olonghon stopped access before authorizing any results." }
            return "Olonghon stopped further access. \(delivered) of \(requested?.count ?? 3) results were already authorized."
        default: return "No verified answer is available. Check the session in History before retrying."
        }
    }
}

private struct InvestigationResult: View {
    let row: InvestigationRecord
    let answer: String?
    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(spacing:7) {
                Image(systemName:row.icon).foregroundStyle(row.tint)
                Text(row.client).fontWeight(.semibold)
                Text(row.outcome).foregroundStyle(row.tint)
                if let mode = row.mode { Text("· " + mode).foregroundStyle(Ink.quiet) }
                Spacer()
                if row.confirmedClosed { Text("Access closed").foregroundStyle(Ink.quiet) }
                Text(row.date,style:.time).foregroundStyle(Ink.quiet)
            }.font(.callout)
            if let requested = row.requested, row.outcome == "Completed", row.operation != .recovery {
                Text(requested.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" · "))
                    .font(.callout).foregroundStyle(Ink.quiet)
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
            PermissionRow().padding(.horizontal,24).padding(.vertical,12).background(Ink.bar)
                .overlay(alignment:.bottom) { Rectangle().fill(Ink.line).frame(height:1) }
        }
    }
}

private struct PermissionRow: View {
    @ObservedObject private var model = WorkspaceInvestigation.shared
    var body: some View {
        HStack(spacing:12) {
            OlonghonMark()
            VStack(alignment:.leading,spacing:4) {
                HStack(spacing:7) {
                    Text(model.clientName).fontWeight(.semibold)
                    MCPIndicator(status:model.runStatus)
                    Text(model.state).foregroundStyle(model.expires == nil ? Ink.quiet : Ink.live)
                }
                if let end = model.expires, model.canStop {
                    HStack(spacing:5) {
                        Text(model.plan?.operation == .recovery ? "Local lab · Recovery ·" : "Local lab · \(model.reads.count) of \(model.plan?.sources.count ?? 0) reads ·")
                        Text(timerInterval:Date.now...max(Date.now,end),countsDown:true)
                            .monospacedDigit().frame(width:28,alignment:.leading)
                        Text("remaining")
                    }.font(.callout).foregroundStyle(Ink.quiet)
                }
            }
            Spacer(minLength:5)
            if model.canStop {
                StopInvestigation(approved:model.expires != nil).frame(width:136,height:30)
            }
        }
    }
}

// Keep the same native control mounted from client verification through delivery.
private struct StopInvestigation: NSViewRepresentable {
    let approved: Bool
    func makeCoordinator() -> Handler { Handler() }
    @MainActor final class Handler: NSObject {
        @objc func stop() { WorkspaceInvestigation.shared.revoke(reason:"Stopped by operator") }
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
        button.title = approved ? "Revoke access" : "Cancel"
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
                OlonghonMark()
                VStack(alignment:.leading,spacing:3) {
                    Text("Run history").font(.title2.bold())
                    Text(project.name).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if model.owner == workspace { PermissionRow() }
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
        }.padding(22).frame(width:680,height:490).background(Ink.canvas).foregroundStyle(Ink.white)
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
                        Text("Read from lab · " + row.reads.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" → "))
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
