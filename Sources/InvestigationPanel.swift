#if OLONGHON_WORKSPACE
import SwiftUI

struct InvestigationPanel: View {
    let item:Project
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    @State private var history = false
    private var records:[InvestigationRecord] { model.records.filter { $0.project == item.id } }

    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Olonghon investigation",systemImage:"shield.lefthalf.filled").font(.headline)
                Spacer()
                Button { history = true } label: {
                    Label("Investigation history (\(records.count))",systemImage:"clock.arrow.circlepath")
                }.buttonStyle(.plain).foregroundStyle(Ink.mint)
            }
            VStack(alignment:.leading,spacing:12) {
                HStack(spacing:12) {
                    VStack(alignment:.leading,spacing:5) {
                        Text("Why did the nightly sync fail?").font(.system(size:15,weight:.semibold))
                        Text("Disposable SSH lab only · Your saved connections stay private.")
                            .font(.callout).foregroundStyle(Ink.quiet)
                    }
                    Spacer(minLength:4)
                    if !model.busy {
                        ForEach(InvestigationClient.Kind.allCases,id:\.rawValue) { kind in
                            Button(kind.title) { model.start(kind,in:tabs) }
                                .buttonStyle(ActionStyle(primary:false)).fixedSize()
                        }
                    }
                }
                DirectoryDivider()
                if model.owner == tabs.workspaceID {
                    PermissionRow()
                } else {
                    HStack(spacing:8) {
                        Image(systemName:"lock.fill")
                        Text(model.busy ? "Investigation in another window" : "No active access")
                        Spacer()
                        Text("Worker health  ·  Error log  ·  Job history")
                    }.foregroundStyle(Ink.quiet).font(.callout)
                    if model.lastProject == item.id, !model.busy, let last = records.first {
                        Text(last.client + " · " + last.outcome).font(.callout.bold()).foregroundStyle(Ink.mint)
                        if let answer = model.answer {
                            Text(verbatim:answer).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                        }
                    }
                }
            }.padding(16).directoryPanel()
        }
        #if OLONGHON_DIALOG_TEST
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("test.openHistory"))) { _ in history = true }
        #endif
        .sheet(isPresented:$history) {
            VStack(alignment:.leading,spacing:15) {
                HStack {
                    Text("Investigation history").font(.title2.bold())
                    Spacer()
                    Button("Done") { history = false }.keyboardShortcut(.cancelAction)
                }
                Text(item.name).foregroundStyle(Ink.quiet)
                if model.owner == tabs.workspaceID { PermissionRow() }
                if records.isEmpty { Text("No investigations yet.").padding(.vertical,30) }
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(records) { row in
                            VStack(alignment:.leading,spacing:6) {
                                HStack {
                                    Text(row.client).bold()
                                    Text(row.outcome).foregroundStyle(row.outcome == "Completed" ? Ink.live : Ink.warning)
                                    Spacer()
                                    Text(row.date,format:.dateTime.month().day().hour().minute().second()).foregroundStyle(Ink.quiet)
                                }
                                Text(row.reads.isEmpty ? "No SSH reads" : row.reads.compactMap { WorkspaceInvestigation.titles[$0] }.joined(separator:" · "))
                                Text("\(row.delivered) results authorized · \(row.bytes) bytes").font(.callout).foregroundStyle(Ink.quiet)
                            }.frame(maxWidth:.infinity,alignment:.leading).padding(14).directoryPanel()
                        }
                    }
                }
                Text("Last 100 sessions across projects. Only session details are saved.").font(.caption).foregroundStyle(Ink.quiet)
            }.padding(22).frame(width:570,height:440).background(Ink.canvas).foregroundStyle(Ink.white)
        }
    }
}

struct AccessStrip:View {
    let tabs:Tabs
    @ObservedObject private var model = WorkspaceInvestigation.shared
    var body:some View {
        if model.owner == tabs.workspaceID {
            PermissionRow().padding(.horizontal,20).padding(.vertical,10).background(Ink.bar)
        }
    }
}

private struct PermissionRow:View {
    @ObservedObject private var model = WorkspaceInvestigation.shared
    var body:some View {
        HStack(spacing:10) {
            Circle().fill(model.expires != nil && model.canStop ? Ink.live : Ink.warning).frame(width:8,height:8)
            VStack(alignment:.leading,spacing:3) {
                Text(model.clientName + " · " + model.state).font(.headline)
                if let end = model.expires, model.canStop {
                    HStack(spacing:5) {
                        Text("\(model.reads.count)/3 reads · 3 KiB limit ·")
                        Text(timerInterval:Date.now...max(Date.now,end),countsDown:true).monospacedDigit().frame(width:48)
                    }.font(.callout).foregroundStyle(Ink.quiet)
                }
            }
            Spacer()
            if model.canStop {
                StopInvestigation().frame(width:135,height:30)
            }
        }
    }
}

// The test harness clicks this same native control while a read is pending.
private struct StopInvestigation:NSViewRepresentable {
    func makeCoordinator() -> Handler { Handler() }
    @MainActor final class Handler:NSObject {
        @objc func stop() { WorkspaceInvestigation.shared.revoke() }
    }
    func makeNSView(context:Context) -> NSButton {
        let button = NSButton(title:"Revoke access",target:context.coordinator,action:#selector(Handler.stop))
        button.bezelStyle = .rounded
        button.hasDestructiveAction = true
        button.setAccessibilityIdentifier("investigation.revoke")
        #if OLONGHON_DIALOG_TEST
        WorkspaceTest.revokeButton = button
        #endif
        return button
    }
    func updateNSView(_ button:NSButton, context:Context) {}
}
#endif
