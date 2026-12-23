#if OLONGHON_WORKSPACE
import SwiftUI

// Manual monitoring is a separate, fixed read. Agent calls always use SessionGate.
final class MonitorGate:SSHDispatchGate,@unchecked Sendable {
    private let lock=NSLock()
    private var active=true
    var live:Bool { lock.withLock { active } }
    func dispatch(_ process:Process) throws {
        try lock.withLock {
            guard active else { throw LabError.invalid }
            try process.run()
        }
    }
    func cancel() { lock.withLock { active=false } }
}

@MainActor final class ServerMonitor:ObservableObject {
    @Published private(set) var history:[ServerMetrics]=[]
    @Published private(set) var running=false
    @Published private(set) var firing=Set<MetricKind>()
    @Published private(set) var storageIssue=false
    @Published private(set) var busy=false
    @Published private(set) var issue:String?
    private var job:Task<Void,Never>?
    private var gate:MonitorGate?
    private var loggedTarget:String?

    func stop(clear:Bool=false) {
        gate?.cancel()
        if let loggedTarget {
            ActivityLog.shared.record(.ssh,"Stopped monitoring",loggedTarget,.stopped)
            self.loggedTarget=nil
        }
        gate=nil
        job?.cancel()
        job=nil
        running=false
        firing=[]
        busy=false
        if clear { history=[];issue=nil }
    }

    func start(_ target:ResourceHost,project:UUID,interval:Int,continuous:Bool,watch:SecurityWatch) {
        stop()
        let token=MonitorGate()
        gate=token
        if continuous { loggedTarget=target.host.logTarget }
        ActivityLog.shared.record(.ssh,continuous ? "Started monitoring" : "Read server metrics",target.host.logTarget)
        running=continuous
        busy=true
        issue=nil
        job=Task { [weak self] in
            var failures=0
            var evaluation=MetricEvaluator()
            let scope=WatchScope(project,target)
            repeat {
                guard token.live else { return }
                self?.busy=true
                let began=ProcessInfo.processInfo.systemUptime
                let sample=await Task.detached(priority:.utility) { () -> ServerMetrics? in
                    do {
                        let data=try target.runSSH(ServerMetrics.command,input:nil,limit:ServerMetrics.limit,gate:token) {
                            token.live && ResourceCatalog.load(project).hosts.contains(target)
                        }
                        return try ServerMetrics(data)
                    } catch { return nil }
                }.value
                guard token.live, !Task.isCancelled, let owner=self else { return }
                owner.busy=false
                do {
                    if let sample { try watch.archive.append(sample,scope) }
                    if continuous && watch.servers[target.id]?.includeMetrics != true && !ServerWatches.shared.tracks(scope) {
                        let events=evaluation.sample(sample,rules:try watch.archive.rules(scope),interval:interval)
                        owner.firing=evaluation.firing
                        try watch.archive.record(scope,events.map(\.label))
                        watch.liveEvents(events,project:project,target:target)
                    } else { evaluation=MetricEvaluator(); owner.firing=[] }
                    owner.storageIssue=false
                } catch { evaluation=MetricEvaluator(); owner.firing=[]; owner.storageIssue=true }
                if let sample {
                    failures=0
                    owner.issue=nil
                    owner.history=Array((owner.history+[sample]).suffix(60))
                } else {
                    failures+=1
                    owner.issue="No reading. Check the saved SSH key, trusted host and Linux tools (awk, getconf, df and /proc)."
                }
                guard continuous && failures<3 else {
                    owner.running=false
                    if failures>0 { ActivityLog.shared.record(.ssh,"Server metrics unavailable",target.host.logTarget,.failed) }
                    owner.loggedTarget=nil
                    if failures>=3 { owner.issue="Paused after three failed reads. "+(owner.issue ?? "") }
                    return
                }
                let elapsed=ProcessInfo.processInfo.systemUptime-began
                let delay=max(1,Double(interval * (1 << failures))-elapsed)
                try? await Task.sleep(for:.seconds(delay))
            } while !Task.isCancelled
        }
    }

    deinit { gate?.cancel(); job?.cancel() }
}

struct ServerMonitorPage:View {
    let project:Project
    @EnvironmentObject private var tabs:Tabs
    @StateObject private var monitor=ServerMonitor()
    @State private var selected:UUID?
    @State private var interval=5
    @State private var past=false
    @AppStorage("savedHosts.v1") private var saved=Data()
    @AppStorage(SSHIdentity.storage) private var keys=Data()
    @AppStorage("olonghon.preferredClient") private var preferred=InvestigationClient.Kind.claude

    private var catalog:ResourceCatalog {
        _ = (saved,keys)
        return ResourceCatalog.resolve(project,.current())
    }

    var body:some View {
        let inventory=catalog
        let host=selected == nil ? inventory.hosts.first : inventory.hosts.first { $0.id==selected }
        VStack(alignment:.leading,spacing:18) {
            HStack(spacing:12) {
                Text("Monitor").pageTitle()
                Divider().frame(height:18)
                Text(project.name).foregroundStyle(Ink.quiet).lineLimit(1)
                Spacer()
                if let host {
                    Picker("Monitor mode",selection:$past) { Text("Live").tag(false); Text("History").tag(true) }
                        .pickerStyle(.segmented).labelsHidden().frame(width:150)
                    ask(host)
                }
            }
            if !inventory.hosts.isEmpty {
                HStack(spacing:12) {
                    Menu {
                        ForEach(inventory.hosts) { row in
                            Button(row.host.title+" · "+row.env.rawValue+" · "+row.host.projectAddress) {
                                if row.id != host?.id { monitor.stop(clear:true); selected=row.id }
                            }
                        }
                    } label: {
                        Label(host?.host.title ?? "Choose a server",systemImage:"server.rack").lineLimit(1)
                    }.frame(maxWidth:235)
                    if let host { EnvironmentMark(value:host.env) }
                    Spacer()
                    Picker("Interval",selection:$interval) {
                        ForEach([5,10,30,60],id:\.self) { Text("\($0) sec").tag($0) }
                    }.labelsHidden().fixedSize().disabled(monitor.running)
                    Button {
                        if let host { monitor.start(host,project:project.id,interval:interval,continuous:false,watch:tabs.security) }
                    } label:{ Image(systemName:"arrow.clockwise") }.buttonStyle(AgentButtonStyle())
                        .disabled(host == nil || monitor.running || monitor.busy)
                        .help("Take one reading").accessibilityLabel("Take one reading")
                    Button {
                        if monitor.running || monitor.busy { monitor.stop() }
                        else if let host { monitor.start(host,project:project.id,interval:interval,continuous:true,watch:tabs.security) }
                    } label:{
                        Label(monitor.running ? "Pause" : monitor.busy ? "Cancel" : "Start live",
                              systemImage:monitor.running || monitor.busy ? "pause.fill" : "play.fill")
                    }.buttonStyle(AgentButtonStyle()).disabled(host == nil)
                }
                if let host { status(host) }
            }
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if let host {
                        WatchControls(project:project.id,target:host,watch:tabs.security).id(host.id)
                    }
                    if monitor.storageIssue {
                        Label("Couldn’t save this reading or evaluate local rules. Check storage.",systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                    }
                    if !monitor.firing.isEmpty {
                        Text("Above threshold · "+monitor.firing.map(\.rawValue).sorted().joined(separator:", ")).foregroundStyle(Ink.warning)
                    }
                    if let warning=monitor.issue {
                        Label(warning,systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                            .fixedSize(horizontal:false,vertical:true)
                    }
                    if past,let host {
                        let scope=WatchScope(project.id,host)
                        MetricHistoryView(scope:scope).id(scope)
                        WatchTimeline(scope:scope,stamp:monitor.history.last?.date).id(scope)
                    } else if let last=monitor.history.last, host != nil {
                        MonitorReadings(last:last,history:monitor.history)
                    } else if inventory.hosts.isEmpty {
                        Text(inventory.issues.isEmpty ? "Add a Linux server" : "Check your SSH connections").font(.title2.weight(.semibold))
                        Text(inventory.issues.isEmpty
                            ? "Add a saved SSH connection under Terminals in this project. Choose an environment and a key that can sign in without a prompt."
                            : "Use Fix connection below to review each saved server. You can also choose a different server in Edit project.")
                            .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                        Button("Edit project…") { tabs.editingProject=project }
                    } else if !monitor.busy && monitor.issue == nil {
                        VStack(alignment:.leading,spacing:10) {
                            Image(systemName:"waveform.path.ecg").font(.system(size:30)).foregroundStyle(Ink.mint)
                            Text("Check a Linux server").font(.title2.weight(.semibold))
                            Text("Start live monitoring or use the refresh button for a single reading. Each check uses read-only SSH. No software is installed on the server.")
                            Text("CPU, RAM, root disk, network rates and the busiest processes stay on this Mac. Agents request their own reading under your project rules.")
                        }.lineSpacing(3).frame(maxWidth:460,alignment:.leading).padding(.top,55)
                            .frame(maxWidth:.infinity)
                    }
                    if !inventory.issues.isEmpty {
                        AgentSSHRepairs(project:project,problems:inventory.issues)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,22)
            }
        }.padding(.horizontal,30).padding(.top,26).frame(maxWidth:1100)
            .frame(maxWidth:.infinity).background(Ink.canvas)
            .onChange(of:host) { _,_ in monitor.stop(clear:true) }
            .onDisappear { monitor.stop(clear:true) }
            .onReceive(DistributedNotificationCenter.default().publisher(for:Notification.Name("com.apple.screenIsLocked"))) { _ in monitor.stop() }
            .onReceive(NSWorkspace.shared.notificationCenter.publisher(for:NSWorkspace.willSleepNotification)) { _ in monitor.stop() }
    }

    private func status(_ host:ResourceHost)->some View {
        TimelineView(.periodic(from:.now,by:2)) { clock in
            let date=monitor.history.last?.date
            let stale=monitor.issue != nil || (date.map { clock.date.timeIntervalSince($0)>Double(interval+12) } ?? false)
            HStack(spacing:8) {
                Text(verbatim:host.host.projectAddress).lineLimit(1).truncationMode(.middle)
                Spacer()
                if monitor.busy { ProgressView().controlSize(.mini) }
                if let date {
                    Text(stale ? "Stale" : monitor.running ? "Live" : "Last reading")
                        .foregroundStyle(stale ? Ink.warning : monitor.running ? Ink.live : Ink.quiet)
                    Text(date.formatted(date:.omitted,time:.standard)).monospacedDigit()
                } else { Text(monitor.busy ? "Reading server…" : "Monitoring off") }
            }.font(.callout).foregroundStyle(Ink.quiet)
        }
    }

    @ViewBuilder private func ask(_ host:ResourceHost)->some View {
        let clients=ProjectMCP.clients(project.id)
        if clients.isEmpty {
            Button("Set up Agents") { tabs.selected="Agents" }.buttonStyle(AgentButtonStyle())
        } else {
            Menu {
                ForEach(clients,id:\.self) { kind in
                    let mode=InvestigationPolicy.load(project.id,kind)[ResourceBinding(target:host,action:.server_metrics).tool]
                    let enabled=ProjectMCP.enabled(project.id,kind)
                    Button(kind.title+" · "+(enabled ? mode.rawValue : "MCP off")) { draft(host,kind) }
                        .disabled(mode == .block || !ProjectMCP.enabled(project.id,kind))
                }
                Divider()
                Button("Review access in Agents") { tabs.selected="Agents" }
            } label:{ Label("Ask about this server",systemImage:"text.bubble") }
                .fixedSize().help("Prepare a question. The agent will request a fresh reading when you send it.")
        }
    }

    private func draft(_ host:ResourceHost,_ kind:InvestigationClient.Kind) {
        guard tabs.projectID==project.id, ResourceCatalog.load(project.id).hosts.contains(host) else { return }
        let chats=AgentChats.shared
        let scope=AgentChats.Scope(project:project.id,client:kind.title)
        chats.prepare(scope)
        if let current=chats.current(scope), !current.turns.isEmpty || !current.title.isEmpty ||
            !(chats.drafts[current.id] ?? "").isEmpty || chats.saved.contains(current.id) ||
            WorkspaceInvestigation.shared.sessions[current.id] != nil { chats.create(scope) }
        guard let chat=chats.current(scope) else { return }
        chats.rename(chat.id,host.host.title+" · Server metrics")
        chats.drafts[chat.id]="Check \(host.env.rawValue) using only server_metrics on \(host.alias) once. Summarize CPU, memory, root disk, network activity and the busiest processes. What looks worth investigating? Make no changes."
        preferred=kind
        tabs.selected="Agents"
    }
}

struct MonitorReadings:View {
    let last:ServerMetrics
    let history:[ServerMetrics]
    @State private var memoryFirst=false
    private func bytes(_ n:Int64) -> String {
        ByteCountFormatter.string(fromByteCount:n,countStyle:.binary)
    }
    private func percent(_ x:Double)->String { String(format:"%.1f%%",x) }
    private func indicator(_ title:String,_ value:String,_ sub:String,_ samples:[Double],percentScale:Bool=true)->some View {
        VStack(alignment:.leading,spacing:6) {
            Text(title).foregroundStyle(Ink.quiet)
            Text(value).font(.system(size:23,weight:.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.68)
            Text(sub).font(.callout).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(Ink.quiet)
            GeometryReader { proxy in
                let scale=percentScale ? 100.0 : max(1,samples.max() ?? 1)
                let height=proxy.size.height-4
                let width=proxy.size.width
                let stride=width/CGFloat(max(11,samples.count-1))
                Path { path in
                    for step in 0...2 {
                        let y=2+CGFloat(step)*height/2
                        path.move(to:CGPoint(x:0,y:y))
                        path.addLine(to:CGPoint(x:width,y:y))
                    }
                }.stroke(Ink.line,lineWidth:0.65)
                Path { path in
                    for (i,sample) in samples.enumerated() {
                        let point=CGPoint(x:width-CGFloat(samples.count-1-i)*stride,y:2+height*(1-sample/scale))
                        if i==0 { path.move(to:point) } else { path.addLine(to:point) }
                    }
                }.stroke(Ink.mint,style:StrokeStyle(lineWidth:1.65,lineJoin:.round))
                Circle().fill(Ink.mint).frame(width:5,height:5)
                    .position(x:width,y:2+height*(1-(samples.last ?? 0)/scale))
            }.frame(height:45).padding(.top,6).accessibilityHidden(true)
        }.frame(maxWidth:.infinity,alignment:.leading).accessibilityElement(children:.combine)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:22) {
                indicator("CPU",percent(last.cpu),"Busy",history.map(\.cpu))
                indicator("RAM",percent(last.memoryPercent),bytes(last.ramUsed)+" of "+bytes(last.ramTotal),history.map(\.memoryPercent))
                indicator("Root disk",percent(last.diskPercent),bytes(last.diskAvailable)+" available",history.map(\.diskPercent))
                indicator("Network",bytes(last.incoming)+"/s","In · "+bytes(last.outgoing)+"/s out",
                          history.map{Double($0.incoming)},percentScale:false)
            }.padding(18).directoryPanel()
            HStack {
                Text("Busiest processes").font(.system(size:16,weight:.semibold))
                Spacer()
                Picker("Sort by",selection:$memoryFirst) {
                    Text("CPU").tag(false)
                    Text("Memory").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }.padding(.top,6)
            VStack(spacing:0) {
                line("Process","PID","CPU","RAM").foregroundStyle(Ink.quiet).font(.callout)
                let rows=memoryFirst ? last.processes.sorted { $0.rss > $1.rss } : last.processes
                ForEach(rows) { row in
                    Divider()
                    line(row.name,String(row.id),percent(row.cpu),bytes(row.rss)).monospacedDigit()
                }
                if rows.isEmpty { Text("No processes visible to this SSH user.").padding() }
            }.padding(.horizontal,14).directoryPanel()
            Text("One-second samples · Last \(history.count) readings. Network excludes loopback. The list includes the top six by RAM and up to six others by CPU. CPU at 100% uses one core. RAM shows resident memory.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func line(_ name:String,_ pid:String,_ cpu:String,_ ram:String)->some View {
        HStack {
            Text(verbatim:name).frame(maxWidth:.infinity,alignment:.leading)
            Text(pid).frame(width:94,alignment:.trailing)
            Text(cpu).frame(width:105,alignment:.trailing)
            Text(ram).frame(width:120,alignment:.trailing)
        }.frame(height:34)
    }
}
#endif
