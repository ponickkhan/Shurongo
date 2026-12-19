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

struct InvestigationPanel: View {
    let item: Project
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @State private var history = false
    @AppStorage("olonghon.preferredClient") private var client = InvestigationClient.Kind.claude
    private var records: [InvestigationRecord] { model.records.filter { $0.project == item.id } }
    private var running: Bool { model.owner == tabs.workspaceID }
    private var result: InvestigationRecord? {
        guard !model.busy, model.lastProject == item.id else { return nil }
        return records.first
    }

    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:8) {
                OlonghonMark()
                Text("AI investigation").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { history = true } label: {
                    Label("History",systemImage:"clock.arrow.circlepath")
                }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                    .accessibilityLabel("Investigation history, \(records.count) sessions")
            }
            VStack(alignment:.leading,spacing:0) {
                VStack(alignment:.leading,spacing:18) {
                    ViewThatFits(in:.horizontal) {
                        HStack(spacing:16) {
                            question.fixedSize()
                            Spacer(minLength:0)
                            controls.fixedSize()
                        }
                        VStack(alignment:.leading,spacing:14) { question; controls }
                    }
                    if let result {
                        InvestigationResult(row:result,answer:model.answer)
                    }
                    SourceList(reads:running ? model.reads : result?.reads ?? [],
                               completed:result?.outcome == "Completed")
                }.padding(18)
                Rectangle().fill(Ink.line).frame(height:1)
                HStack(spacing:8) {
                    Image(systemName:"lock.shield").foregroundStyle(Ink.mint)
                    Text("Olonghon").fontWeight(.semibold)
                    Text("·")
                    Text("Read only · 3 reads · 3 KiB · 5 min")
                    Spacer(minLength:6)
                    if let result {
                        Text(result.confirmedClosed ? "Access closed" :
                                result.noGrant ? "No access granted" : "Closure unconfirmed")
                            .foregroundStyle(result.confirmedClosed || result.noGrant ? Ink.quiet : Ink.warning)
                    } else if !model.busy {
                        Text("One approval per run")
                    }
                }.font(.callout).foregroundStyle(Ink.quiet)
                    .padding(.horizontal,18).padding(.vertical,11).background(Ink.field)
            }.directoryPanel()
        }
        #if OLONGHON_DIALOG_TEST
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("test.openHistory"))) { _ in history = true }
        #endif
        .sheet(isPresented:$history) {
            InvestigationHistory(project:item,workspace:tabs.workspaceID)
        }
    }

    private var question: some View {
        VStack(alignment:.leading,spacing:6) {
            Text("Why did the nightly sync fail?").font(.system(size:18,weight:.semibold))
            Text("Local SSH lab only. Saved connections stay private.")
                .font(.callout).foregroundStyle(Ink.quiet)
        }
    }
    @ViewBuilder private var controls: some View {
        if !model.busy {
            HStack(spacing:12) {
                Picker("Agent",selection:$client) {
                    ForEach(InvestigationClient.Kind.allCases,id:\.rawValue) { kind in
                        Text(kind.title).tag(kind)
                    }
                }.labelsHidden().pickerStyle(.segmented).controlSize(.large).fixedSize()
                    .help("Choose the agent for this investigation")
                Button { model.start(client,in:tabs) } label: {
                    Label(result == nil ? "Investigate" : "Run again",
                          systemImage:result == nil ? "arrow.right" : "arrow.clockwise")
                }.buttonStyle(ActionStyle()).help("Verify \(client.title) and review access")
                    .accessibilityIdentifier("investigation.start")
            }
        } else if running {
            HStack(spacing:9) {
                ProgressView().controlSize(.small)
                Text(model.clientName).fontWeight(.medium)
            }
        } else {
            Label("Running in another window",systemImage:"macwindow").foregroundStyle(Ink.quiet)
        }
    }
}

private struct SourceList: View {
    let reads: [String]
    let completed: Bool
    private let sources = [("server.health","waveform.path.ecg"),("logs.search","text.alignleft"),("jobs.history","clock.arrow.circlepath")]
    var body: some View {
        HStack(spacing:12) {
            ForEach(sources,id:\.0) { key, icon in
                let read = reads.contains(key)
                let title = WorkspaceInvestigation.titles[key] ?? key
                if key != sources.first?.0 {
                    Rectangle().fill(Ink.line).frame(height:1)
                }
                HStack(spacing:8) {
                    Image(systemName:read && completed ? "checkmark" : icon)
                        .font(.system(size:13,weight:.semibold))
                        .foregroundStyle(read && completed ? Ink.live : Ink.mint)
                        .frame(width:28,height:28)
                        .background(read ? (completed ? Ink.live.opacity(0.12) : Ink.highlight) : Ink.field,in:Circle())
                    VStack(alignment:.leading,spacing:1) {
                        Text(title).font(.system(size:13,weight:.medium))
                        if read && !completed {
                            Text("Read locally").font(.caption).foregroundStyle(Ink.quiet)
                        }
                    }
                }.fixedSize().accessibilityElement(children:.ignore)
                    .accessibilityLabel(title + (read ? ", read from lab" : ", not read"))
                    .help(read ? "Shurongo read this source. See History for authorized results." : "Available to read with approval")
            }
        }
    }
}

private extension InvestigationRecord {
    // Earlier previews required a closed audit for these two outcomes,
    // but did not persist the closure flag separately.
    var confirmedClosed: Bool { auditClosed ?? (outcome == "Completed" || outcome == "Revoked") }
    var noGrant: Bool { ["Denied","Client unavailable","Could not verify client"].contains(outcome) }
    var tint: Color { outcome == "Completed" ? Ink.live : noGrant || outcome == "Cancelled" ? Ink.quiet : Ink.warning }
    var icon: String {
        switch outcome {
        case "Completed": return "checkmark.circle.fill"
        case "Revoked", "Cancelled": return "stop.circle"
        case "Denied": return "lock.fill"
        default: return "exclamationmark.triangle"
        }
    }
    var summary: String {
        if noGrant { return "No access granted" }
        if !confirmedClosed { return "Closure unconfirmed" }
        let count = reads.count == 1 ? "1 read" : "\(reads.count) reads"
        return "\(count) · \(delivered) authorized · \(bytes) B"
    }
    var explanation: String {
        switch outcome {
        case "Denied": return "The request was declined or expired. No lab data was read."
        case "Client unavailable", "Could not verify client":
            return "Check that \(client) is installed and signed in, or choose another agent."
        case "Cancelled": return "The investigation stopped before access was confirmed."
        case "Revoked" where confirmedClosed:
            if delivered == 0 { return "Olonghon stopped access before authorizing any results." }
            return "Olonghon stopped further access. \(delivered) of 3 results were already authorized."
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
                Spacer()
                Text(row.date,style:.time).foregroundStyle(Ink.quiet)
            }.font(.callout)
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
                    Text(model.state).foregroundStyle(model.expires == nil ? Ink.quiet : Ink.live)
                }
                if let end = model.expires, model.canStop {
                    HStack(spacing:5) {
                        Text("Local lab · \(model.reads.count) of 3 reads ·")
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
        @objc func stop() { WorkspaceInvestigation.shared.revoke() }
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
        button.toolTip = approved ? "Stop further reads and pending delivery" : "Cancel this request"
    }
}

private struct InvestigationHistory: View {
    let project: Project
    let workspace: UUID
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @State private var expanded: UUID?
    private var records: [InvestigationRecord] { model.records.filter { $0.project == project.id } }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                OlonghonMark()
                VStack(alignment:.leading,spacing:3) {
                    Text("Investigation history").font(.title2.bold())
                    Text(project.name).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if model.owner == workspace { PermissionRow() }
            if records.isEmpty {
                ContentUnavailableView("No investigations yet",systemImage:"clock.arrow.circlepath",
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
        }.padding(22).frame(width:630,height:490).background(Ink.canvas).foregroundStyle(Ink.white)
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
                    Text(row.client).fontWeight(.medium).frame(width:90,alignment:.leading)
                    Label(row.outcome,systemImage:row.icon).foregroundStyle(row.tint)
                    Spacer(minLength:2)
                    Text(row.summary).font(.callout).foregroundStyle(Ink.quiet)
                }.padding(.vertical,14).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint(open ? "Hide session details" : "Show session details")
            if open {
                VStack(alignment:.leading,spacing:6) {
                    Text("Local SSH lab · Read only").fontWeight(.medium)
                    if !row.reads.isEmpty {
                        Text("Read from lab · " + row.reads.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" → "))
                    }
                    if row.confirmedClosed { Text("Access closed · \(row.bytes) bytes authorized for \(row.client)") }
                    if row.outcome != "Completed" { Text(row.explanation) }
                }.font(.callout).foregroundStyle(Ink.quiet)
                    .frame(maxWidth:.infinity,alignment:.leading).padding(12).directoryPanel().padding(.bottom,12)
            }
        }
    }
}
#endif
