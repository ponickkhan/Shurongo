#if OLONGHON_WORKSPACE
import SwiftUI

struct SecurityBadge:View {
    @ObservedObject var watch:SecurityWatch
    var body:some View {
        let active=watch.servers.values.filter { $0.interval != nil }
        if active.contains(where:{ $0.needsReview || $0.history.gaps>0 }) {
            Image(systemName:"exclamationmark.triangle.fill").foregroundStyle(Ink.warning)
                .accessibilityLabel("Security watch needs review")
        } else if !active.isEmpty {
            Text(String(active.count)).font(.caption.bold()).foregroundStyle(Ink.mint)
                .accessibilityLabel("Watching \(active.count) servers")
        }
    }
}

struct SecurityPage:View {
    let project:Project
    @ObservedObject var watch:SecurityWatch
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.openWindow) private var openWindow
    @ObservedObject private var remote=ServerWatches.shared
    @ObservedObject private var channels=SecurityChannels.shared
    @AppStorage("savedHosts.v1") private var saved=Data()
    @AppStorage(SSHIdentity.storage) private var keys=Data()
    @State private var interval=300
    @State private var metrics=false
    @State private var editing=false
    @State private var pending:Date?
    private var catalog:ResourceCatalog {
        _ = (saved,keys)
        return ResourceCatalog.resolve(project,.current())
    }

    var body:some View {
        let inventory=catalog
        let host=inventory.hosts.first { $0.id==watch.selected } ?? inventory.hosts.first
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                Text("Security").pageTitle()
                Divider().frame(height:18)
                Text(project.name).foregroundStyle(Ink.quiet).lineLimit(1)
                Spacer()
                Button {
                    channels.project=project.id
                    openWindow(id:"notification-settings")
                } label:{
                    Label("Channels…",systemImage:"bell")
                }.buttonStyle(AgentButtonStyle()).help("Telegram, ntfy and webhook notifications")
                Toggle("Notify on this Mac",isOn:Binding(get:{watch.alerts},set:watch.enableAlerts))
                    .toggleStyle(.switch).controlSize(.small).disabled(watch.requesting)
                    .help("New findings and lost coverage on all watched servers in this project")
            }
            if channels.failed.contains(where:{ $0.project==project.id }) {
                Label("An alert could not be confirmed. Check Channels for details.",systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
            }
            if let warning=watch.warning { Text(warning).foregroundStyle(Ink.warning) }
            let disconnected=remote.stale(project.id,hosts:inventory.hosts)
            if let host {
                let state=watch.servers[host.id].flatMap { $0.target==host ? $0 : nil }
                controls(host,inventory.hosts,state)
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        ForEach(disconnected,id:\.self) { id in MissingWatchLink(id:id) }
                        ServerWatchCard(request:ServerWatchRequest(project:project.id,target:host),watch:watch)
                            .id(WatchScope(project.id,host))
                        AvailabilityCard(project:project,observed:host,hosts:inventory.hosts,watch:watch)
                            .id(WatchScope(project.id,host).id+"/availability")
                        if let state {
                            if let problem=state.problem {
                                Label(problem,systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                            }
                            if let date=state.history.date {
                                SecurityResults(history:state.history)
                                if state.history.changed && !state.history.failed {
                                    Button("Review reference changes…") { pending=date }
                                        .buttonStyle(AgentButtonStyle()).disabled(state.busy)
                                        .confirmationDialog("Use the latest account and SSH key readings as the new reference?",
                                            isPresented:Binding(get:{pending != nil},set:{if !$0 { pending=nil }}),presenting:pending) { reading in
                                            Button("Accept reviewed changes") { watch.accept(host.id,reading:reading) }
                                            Button("Cancel",role:.cancel) {}
                                        } message:{ _ in
                                            Text("Verify the changes independently first. Accepted references persist on this Mac across restarts.")
                                        }
                                }
                            } else if state.busy {
                                ProgressView("Checking server…").frame(maxWidth:.infinity).padding(.vertical,32)
                            }
                        } else { SecurityResults(history:SecurityHistory()) }
                        let scope=WatchScope(project.id,host)
                        WatchTimeline(scope:scope,stamp:state?.lastUpdate)
                        notes
                        if !inventory.issues.isEmpty { AgentSSHRepairs(project:project,problems:inventory.issues) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,22)
                }.id(host.id)
            } else {
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        ForEach(disconnected,id:\.self) { id in MissingWatchLink(id:id) }
                        Text(inventory.issues.isEmpty ? "Add a Linux server" : "Check your SSH connections").font(.title2.weight(.semibold))
                        Text(inventory.issues.isEmpty
                            ? "Add a saved SSH connection under Terminals in this project. Choose an environment and a key that can sign in without a prompt."
                            : "Use Fix connection below to review each saved server. You can also choose a different server in Edit project.")
                            .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                        Button("Edit project…") { tabs.editingProject=project }.buttonStyle(AgentButtonStyle())
                        if !inventory.issues.isEmpty { AgentSSHRepairs(project:project,problems:inventory.issues) }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(.vertical,20)
                }
            }
        }.padding(.horizontal,30).padding(.top,26).frame(maxWidth:1100)
            .frame(maxWidth:.infinity).background(Ink.canvas)
            .onChange(of:host) { _,_ in pending=nil }
    }

    private func controls(_ host:ResourceHost,_ hosts:[ResourceHost],_ state:SecurityWatch.Server?)->some View {
        let active=state?.interval != nil
        let onServer=remote.tracks(WatchScope(project.id,host))
        let busy=state?.busy==true
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                Menu {
                    ForEach(hosts) { row in
                        let item=watch.servers[row.id]
                        let tag=(item?.interval != nil ? " · Watching" : "") + (item?.needsReview==true ? " · Review" : "")
                        Button(row.host.title+" · "+row.env.rawValue+" · "+row.host.projectAddress+tag) {
                            watch.selected=row.id
                        }
                    }
                } label: {
                    Label(host.host.title,systemImage:"server.rack").lineLimit(1)
                }.frame(maxWidth:235,alignment:.leading)
                EnvironmentMark(value:host.env)
                Spacer()
                if !active && !busy {
                    Button("Check now") { watch.start(host,project:project.id,interval:nil) }.buttonStyle(AgentButtonStyle())
                }
                if !onServer && (!busy || active) {
                    Picker("Check every",selection:Binding(get:{state?.interval ?? interval},set:{interval=$0})) {
                        ForEach([60,300,600],id:\.self) { Text("Every \($0/60) min").tag($0) }
                    }.labelsHidden().fixedSize().disabled(active)
                }
                if !onServer || busy || active {
                    Button {
                        if active || busy { watch.stop(host.id) }
                        else { watch.start(host,project:project.id,interval:interval,includeMetrics:metrics) }
                    } label:{
                        Label(active ? "Stop watching" : busy ? "Cancel" : "Watch on Mac",
                              systemImage:active || busy ? "stop.fill" : "eye")
                    }.buttonStyle(AgentButtonStyle())
                }
            }
            HStack(spacing:10) {
                if !onServer {
                    Toggle("Record metrics",isOn:Binding(get:{active ? state?.includeMetrics==true : metrics},set:{metrics=$0}))
                        .disabled(active || busy).toggleStyle(.checkbox).help("Run an extra read-only SSH check each interval. See Monitor → History.")
                }
                Button("Alert rules…") { editing=true }.buttonStyle(.link)
                if state?.metricIssue==true { Text("Metrics unavailable").foregroundStyle(Ink.warning) }
                if let state,!state.metrics.firing.isEmpty {
                    Text("Above threshold · "+state.metrics.firing.map(\.rawValue).sorted().joined(separator:", ")).foregroundStyle(Ink.warning)
                }
            }.font(.callout)
                .sheet(isPresented:$editing) { WatchRuleEditor(scope:WatchScope(project.id,host),target:host) }
            HStack(spacing:8) {
                Text(verbatim:host.host.projectAddress).lineLimit(1).truncationMode(.middle)
                Spacer()
                if busy { ProgressView().controlSize(.mini); Text("Checking…") }
                else if let next=state?.next {
                    Text(state?.problem==nil ? "Watching" : "Retrying").foregroundStyle(state?.problem==nil ? Ink.live : Ink.warning)
                    Text("· Next check \(next.formatted(date:.omitted,time:.standard))").monospacedDigit()
                } else { Text(onServer ? "Managed on server" : "Mac watch off") }
            }.font(.callout).foregroundStyle(Ink.quiet)
        }
    }

    private var notes:some View {
        VStack(alignment:.leading,spacing:5) {
            Label("Read-only checks over SSH · No AI required",systemImage:"lock").fontWeight(.medium)
            Text("Mac watches continue after you close the window. Use the shield in the menu bar to return or stop watching. Closing the last project tab or quitting stops Mac checks. Always On runs independently on the server.")
            Text("Always On installs a scheduled check on this server. External availability installs it on the observer you choose.")
        }.font(.callout).foregroundStyle(Ink.quiet).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
    }
}

struct SecurityResults:View {
    let history:SecurityHistory
    private var summary:String {
        if history.failed { return "Previous reading · Out of date" }
        if history.checks.isEmpty { return "What gets checked" }
        var pieces=[history.findings.isEmpty ? "No findings in completed checks" : "\(history.findings.count) to review"]
        if history.gaps>0 { pieces.append("\(history.gaps) unavailable") }
        return pieces.joined(separator:" · ")
    }
    var body:some View {
        VStack(alignment:.leading,spacing:0) {
            HStack {
                Text(summary).font(.headline)
                Spacer()
                if let date=history.date {
                    Text(date.formatted(date:.abbreviated,time:.standard)).foregroundStyle(Ink.quiet).font(.callout)
                }
            }.padding(.vertical,14)
            if history.checks.isEmpty {
                intro("person.badge.key","SSH activity","Repeated failures at your configured limit or any accepted root sign-in in ten minutes.")
                intro("person.2","Local privileges","Additional accounts with root privileges and unsafe access to /etc/shadow.")
                intro("key","Account and key changes","The first reading records a reference for local accounts and this user’s SSH key file. Later checks compare against it.")
            } else {
                ForEach(history.checks) { check in
                    Divider()
                    HStack(spacing:12) {
                        Image(systemName:symbol(check.status)).frame(width:20).foregroundStyle(color(check.status))
                        VStack(alignment:.leading,spacing:3) {
                            Text(check.id.rawValue).fontWeight(.medium)
                            Text(check.detail).font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                        }
                        Spacer(minLength:4)
                        Text(check.status.rawValue).font(.callout.weight(.medium)).foregroundStyle(color(check.status))
                    }.padding(.vertical,12)
                }
            }
        }.padding(.horizontal,18).surface()
    }
    private func intro(_ icon:String,_ title:String,_ detail:String)->some View {
        VStack(spacing:0) {
            Divider()
            HStack(alignment:.top,spacing:12) {
                Image(systemName:icon).frame(width:20).foregroundStyle(Ink.quiet)
                VStack(alignment:.leading,spacing:4) {
                    Text(title).fontWeight(.medium)
                    Text(detail).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
            }.padding(.vertical,15)
        }
    }
    private func symbol(_ status:SecurityCheck.Status)->String {
        switch status {
        case .clear: "checkmark.circle"
        case .review: "exclamationmark.triangle.fill"
        case .missing: "questionmark.circle"
        case .baseline: "bookmark"
        }
    }
    private func color(_ status:SecurityCheck.Status)->Color {
        switch status {
        case .clear: Ink.live
        case .review: Ink.warning
        default: Ink.quiet
        }
    }
}
#endif
