#if OLONGHON_WORKSPACE
import SwiftUI

struct ServerWatchCard:View {
    let request:ServerWatchRequest
    @ObservedObject var watch:SecurityWatch
    @ObservedObject var service=ServerWatches.shared
    @State private var setup=false
    var body:some View {
        let installed=service.tracks(request.scope)
        HStack(spacing:14) {
            Image(systemName:"server.rack").font(.title2).foregroundStyle(Ink.quiet)
            VStack(alignment:.leading,spacing:4) {
                Text("Always On").font(.headline)
                Text(installed ? "Server watch configured · Open to check its latest run." :
                        "Run checks and send alerts from this server, even while your Mac sleeps.")
                    .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            }
            Spacer()
            Button(installed ? "Manage…" : "Set up…") { setup=true }.buttonStyle(AgentButtonStyle())
        }.padding(16).surface().sheet(isPresented:$setup) {
            ServerWatchSetup(request:request,watch:watch,channels:watch.channels,service:service)
        }
    }
}

struct AvailabilityCard:View {
    let project:Project
    let observed:ResourceHost
    let hosts:[ResourceHost]
    @ObservedObject var watch:SecurityWatch
    @ObservedObject private var service=ServerWatches.shared
    @State private var selectedCheck:ServerWatchRequest?
    @EnvironmentObject private var tabs:Tabs
    private func request(_ host:ResourceHost)->ServerWatchRequest {
        ServerWatchRequest(project:project.id,target:host,monitored:observed)
    }
    private func newWebCheck(_ host:ResourceHost) {
        var check=request(host)
        check.webID=UUID()
        selectedCheck=check
    }
    private func link(_ check:ServerWatchRequest,_ name:String)->some View {
        Button { selectedCheck=check } label: {
            HStack {
                Label(name,systemImage:check.webID==nil ? "terminal" : "globe")
                Spacer()
                Text(verbatim:check.target.host.title).foregroundStyle(Ink.quiet)
                Image(systemName:"chevron.right").font(.caption)
            }.lineLimit(1).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    var body:some View {
        let choices=ServerWatchRequest.candidates(hosts,for:observed)
        let ssh=choices.map(request).filter { service.registered.contains($0.id) }
        let web=choices.flatMap { service.webChecks(request($0)) }
        VStack(alignment:.leading,spacing:12) {
            HStack(spacing:14) {
                Label("External availability",systemImage:"network").font(.headline)
                Spacer()
                if choices.isEmpty {
                    Button("Edit project…") { tabs.editingProject=project }.buttonStyle(AgentButtonStyle())
                } else {
                    Menu("Add check…") {
                        if choices.count==1,let only=choices.first {
                            Button("Website or API…") { newWebCheck(only) }
                            if ssh.isEmpty { Button("SSH availability…") { selectedCheck=request(only) } }
                        } else {
                            Menu("Website or API") {
                                ForEach(choices) { host in
                                    Button("Observe from "+host.host.title+" · "+host.env.rawValue) { newWebCheck(host) }
                                }
                            }
                            if ssh.isEmpty {
                                Menu("SSH availability") {
                                    ForEach(choices) { host in
                                        Button("Observe from "+host.host.title+" · "+host.env.rawValue) { selectedCheck=request(host) }
                                    }
                                }
                            }
                        }
                    }.fixedSize()
                }
            }
            if ssh.isEmpty && web.isEmpty {
                Text(choices.isEmpty ? "Add another Linux server to check websites, APIs and SSH while your Mac is offline." :
                     "Check websites, APIs and SSH from a second server. Choose one on a separate network.")
                    .foregroundStyle(Ink.quiet)
            }
            ForEach(ssh) { check in Divider(); link(check,"SSH availability") }
            ForEach(web) { check in Divider(); link(check,service.webLabels[check.id] ?? "Website or API") }
        }.font(.callout).padding(16).surface().sheet(item:$selectedCheck) { check in
            ServerWatchSetup(request:check,watch:watch,channels:watch.channels,service:service)
        }
    }
}

struct ServerWatchSetup:View {
    let request:ServerWatchRequest
    @ObservedObject var watch:SecurityWatch
    @ObservedObject var channels:SecurityChannels
    @ObservedObject var service:ServerWatches
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openWindow) private var openWindow
    @State private var selected=Set<SecurityChannel>()
    @State private var interval=60
    @State private var edit=false
    @State private var changing=false
    @State private var prompt:ServerWatchRequest.Action?
    @State private var item:String?
    @State private var rules:WatchRules?
    @State private var references=false
    @State private var refreshed:Date?
    @State private var lastTest:[String:Bool]=[:]
    @State private var testedAt:Date?
    @State private var forget=false
    @State private var failures=2
    @State private var label=""
    @State private var webAddress=""
    @State private var exact=false
    @State private var code="200"
    private var isWeb:Bool { request.webID != nil }
    private var web:WebHealthCheck? {
        guard isWeb else { return nil }
        if exact && !((200...299).contains(Int(code) ?? 0) && code.count==3) { return nil }
        return WebHealthCheck(webAddress,expected:exact ? (Int(code) ?? -1) : 0)
    }
    private var external:Bool { request.monitored != nil }
    private var id:String { request.id }
    private var ready:Bool {
        if isWeb && web==nil { return false }
        if external {
            let text=label.trimmingCharacters(in:.whitespacesAndNewlines)
            return (1...48).contains(text.unicodeScalars.count) && text.rangeOfCharacter(from:.controlCharacters)==nil
        }
        return rules != nil && references && current?.history.changed != true && current?.busy != true
    }
    private var status:ServerWatchStatus? { service.results[id] }
    private var busy:Bool { service.busy.contains(id) }
    private var current:SecurityWatch.Server? { watch.servers[request.target.id] }
    private var applying:Bool { status?.installed != true || changing }
    private var enabled:[SecurityChannel] {
        SecurityChannel.allCases.filter { channels.enabled[ChannelKey(project:request.project,channel:$0)]==true }
    }
    private func readLocal() {
        guard !external else { return }
        rules=try? watch.archive.rules(request.scope)
        references=(try? watch.archive.reference(request.scope).count)==2
    }
    private func refresh() {
        service.run(.status,request:request,watch:watch)
    }
    private func ask(_ action:ServerWatchRequest.Action,_ delivery:String?=nil) {
        item=delivery
        prompt=action
    }
    private func buttonTitle(_ action:ServerWatchRequest.Action)->String {
        switch action {
        case .apply: status?.installed==true ? "Apply changes" : "Install on server"
        case .remove: "Remove from server"
        case .retry: "Send again"
        case .discard: "Discard alert"
        case .test: "Send test"
        case .status: "Refresh"
        }
    }
    private func confirmation(_ action:ServerWatchRequest.Action)->String {
        let name=request.target.host.projectAddress
        switch action {
        case .apply:
            let names=selected.map(\.rawValue).sorted().joined(separator:", ")
            if isWeb,let web {
                return "Schedule GET requests to \(web.url) from \(name). Copy the URL, label and \(names) credentials to that observer. Its account and administrators can read them. The website receives no notification credentials."
            }
            if let host=request.monitored {
                return "Install a scheduled check on \(name). Copy the monitored SSH address (\(host.host.projectAddress)), label and \(names) credentials to the observer. Its account and administrators can read them. No SSH keys are copied."
            }
            return "Install a private Python helper and a scheduled job on \(name). Copy the rules, fingerprints and credentials for \(names). The server account and its administrators can read them. This replaces any Mac watch for this server."
        case .remove: return "Stop checks on \(name) and delete this watch’s files, credentials, history and pending alerts. Your Mac settings stay intact."
        case .retry: return "This alert might have arrived. Check the receiver first to avoid a duplicate."
        case .discard: return "Permanently remove this pending alert from \(name)."
        case .test: return "Send a test message from "+name+" to each installed destination. Check your phone or receiver to confirm delivery."
        case .status: return ""
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:external ? 12 : 16) {
            HStack {
                Text(isWeb ? "Website or API" : external ? "External availability" : "Always On").font(.title2.weight(.semibold))
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("Refresh") { refresh() }.disabled(busy || changing)
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
            }
            if let host=request.monitored {
                HStack {
                    Text(isWeb ? "Server" : "Monitor").foregroundStyle(Ink.quiet)
                    EnvironmentMark(value:host.env)
                    Text(verbatim:host.host.title).fontWeight(.medium)
                    Text(verbatim:host.host.projectAddress).foregroundStyle(Ink.quiet)
                }.lineLimit(1)
            }
            HStack {
                if external { Text("Observer").foregroundStyle(Ink.quiet) }
                EnvironmentMark(value:request.target.env)
                Text(verbatim:request.target.host.title).fontWeight(.medium)
                Text(verbatim:request.target.host.projectAddress).foregroundStyle(Ink.quiet)
            }.lineLimit(1)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing:16) {
                    if let error=service.errors[id] {
                        Label(error,systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                        if service.registered.contains(id) && status==nil {
                            Text("A watch may still be running. Reconnect before removing this SSH connection.")
                            HStack {
                                Button("Remove from server…",role:.destructive) { ask(.remove) }
                                Button("Forget local link…") { forget=true }
                                    .confirmationDialog("This leaves the server watch and its credentials in place. Only forget a retired server or one cleaned up independently.",isPresented:$forget) {
                                        Button("Forget local link",role:.destructive) { service.forget(id); dismiss() }
                                    }
                            }
                        }
                    }
                    if let status,status.installed==true,!changing { summary(status) }
                    if applying,status != nil { options }
                    if busy && status==nil { Text("Checking server requirements…").foregroundStyle(Ink.quiet) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,6).disabled(busy)
            }
            if applying,status != nil {
                Divider()
                HStack {
                    if changing { Button("Cancel changes") { changing=false } }
                    Spacer()
                    Button(buttonTitle(.apply)+"…") { ask(.apply) }
                        .disabled(busy || selected.isEmpty || !selected.isSubset(of:enabled) || !ready || (status?.total ?? 0)>0)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(24).frame(width:550,height:isWeb ? 648 : 595).background(Ink.canvas).foregroundStyle(Ink.white)
            .interactiveDismissDisabled(busy)
            .onAppear { readLocal(); refresh() }
            .onChange(of:enabled) { _,available in selected.formIntersection(available) }
            .onChange(of:current?.lastUpdate) { _,_ in readLocal() }
            .onChange(of:busy) { _,value in
                if !value {
                    if service.errors[id]==nil {
                        refreshed = .now
                        changing=false
                        if let tests=status?.tested,!tests.isEmpty {
                            lastTest=tests
                            testedAt=refreshed
                        }
                    }
                }
            }
            .onReceive(Timer.publish(every:20,on:.main,in:.common).autoconnect()) { _ in
                if !busy && !changing && status?.scheduled==true && prompt==nil &&
                    (external || (status?.heartbeat==0 && (status?.age ?? 999)<150)) { refresh() }
            }
            .sheet(isPresented:$edit,onDismiss:readLocal) { WatchRuleEditor(scope:request.scope,target:request.target) }
            .confirmationDialog("Confirm server action",isPresented:Binding(get:{prompt != nil},set:{if !$0 { prompt=nil }}),presenting:prompt) { action in
                Button(buttonTitle(action),role:action == .remove || action == .discard ? .destructive : nil) {
                    if action == .test || action == .apply || action == .remove {
                        lastTest=[:]
                        testedAt=nil
                    }
                    service.run(action,request:request,watch:watch,selection:selected,interval:interval,item:item,failures:failures,label:label,web:web)
                }
            } message: { action in Text(confirmation(action)) }
    }

    private var webFields:some View {
        VStack(alignment:.leading,spacing:9) {
            Text("Health check URL").font(.headline)
            TextField("https://api.example.com/health",text:$webAddress)
                .textFieldStyle(.roundedBorder).disableAutocorrection(true)
            HStack {
                Picker("Expect",selection:$exact) {
                    Text("Any 2xx").tag(false)
                    Text("Exact status").tag(true)
                }.pickerStyle(.segmented).frame(width:285)
                if exact { TextField("200",text:$code).frame(width:56).accessibilityLabel("Required status") }
            }
            if (!webAddress.isEmpty || exact) && web==nil {
                Text("Use a full HTTP or HTTPS URL without a login, query or fragment. Exact status must be 200–299.").foregroundStyle(Ink.warning)
            } else {
                Text("Use a public, read-only GET endpoint. Redirects fail. HTTPS requires a trusted certificate. Keep secrets out of the URL.").foregroundStyle(Ink.quiet)
            }
        }
    }

    private var options:some View {
        VStack(alignment:.leading,spacing:external ? 9 : 12) {
            if isWeb { webFields; Divider() } else { Text("Checks").font(.headline) }
            Picker("Run every",selection:$interval) {
                ForEach([60,300,600],id:\.self) { Text("\($0/60) min").tag($0) }
            }.pickerStyle(.segmented).frame(maxWidth:320)
            if external {
                Stepper(failures==1 ? "Alert after one missed check" : "Alert after \(failures) consecutive missed checks",value:$failures,in:1...5)
                Text(ServerWatchStatus.timing(interval:interval,failures:failures))
                    .font(.callout).foregroundStyle(Ink.quiet)
                TextField("Alert label (required), e.g. Billing API",text:$label)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Alert label, required")
                if label.trimmingCharacters(in:.whitespacesAndNewlines).unicodeScalars.count>48 {
                    Text("Shorten the label to 48 characters.").foregroundStyle(Ink.warning)
                }
                Text(isWeb ? "Recipients see the label, time and result. The URL stays out of messages." :
                        "The label appears in messages. Use up to 48 characters. The observer checks for an SSH greeting without signing in. A network or SSH failure can also trigger an alert.").foregroundStyle(Ink.quiet)
            } else {
                if let rules {
                    HStack {
                        Text("\(rules.failures) SSH failures in 10 min · Usage rules \(rules.limits.count)")
                        Spacer()
                        Button("Alert rules…") { edit=true }.buttonStyle(.link)
                    }
                }
                if current?.history.changed==true {
                    Text("Close setup and review the changed references first.").foregroundStyle(Ink.warning)
                } else if !references {
                    Text("Take a read-only security reading to establish local file references. Verify this server before installing.")
                    Button("Check now") { watch.start(request.target,project:request.project,interval:nil) }
                        .disabled(current?.busy==true || current?.interval != nil)
                    if let issue=current?.problem { Text(issue).foregroundStyle(Ink.warning) }
                    else if current?.history.date != nil { Text("Both account and SSH key files must be readable.").foregroundStyle(Ink.warning) }
                } else {
                    Label("Account and SSH key references saved",systemImage:"checkmark.circle").foregroundStyle(Ink.quiet)
                }
            }
            Divider()
            HStack {
                Text("Send alerts to").font(.headline)
                if selected.isEmpty && !enabled.isEmpty { Text("Choose at least one").foregroundStyle(Ink.quiet) }
                Spacer()
                Button("Channels…") {
                    channels.project=request.project
                    openWindow(id:"notification-settings")
                }.buttonStyle(.link)
            }
            if enabled.isEmpty {
                Text("Open Channels to test and enable a destination. Your setup stays open here.")
                    .foregroundStyle(Ink.quiet)
            } else {
                HStack(spacing:18) {
                    ForEach(enabled,id:\.self) { kind in
                        Toggle(kind.rawValue,isOn:Binding(get:{ selected.contains(kind) },set:{ on in
                            if on { selected.insert(kind) } else { selected.remove(kind) }
                        })).toggleStyle(.checkbox)
                    }
                }
            }
            Text(external ? "Outages and recoveries are independent of security filters." : "This server gets its own copy of the selected credentials, filters and rules. Use dedicated tokens. To sync later changes, apply them here again.").foregroundStyle(Ink.quiet)
            if !external { Text("Runs under this SSH account using Python 3 and cron. No sudo. If the server stops or loses internet access, it can’t send alerts.").foregroundStyle(Ink.quiet) }
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }

    private func date(_ value:Int)->String {
        Date(timeIntervalSince1970:Double(value)).formatted(date:.abbreviated,time:.standard)
    }
    private func summary(_ state:ServerWatchStatus)->some View {
        VStack(alignment:.leading,spacing:12) {
            let good=state.running && (!external || ((state.downSince ?? 0)==0 && state.misses==0 && (state.lastOK ?? 0)>0))
            Label(external ? state.availabilityTitle : state.title,systemImage:good ? "checkmark.circle" : "exclamationmark.triangle")
                .font(.headline).foregroundStyle(good ? Ink.live : Ink.warning)
            if let url=state.webURL {
                Text(verbatim:url).textSelection(.enabled)
                let expected=state.expected ?? 0
                Text("Expected \(expected==0 ? "any 2xx" : String(expected)) · Last result \(state.webResult ?? "pending")")
                    .foregroundStyle(good ? Ink.quiet : Ink.warning)
            }
            if external,let name=state.monitorLabel {
                Text(verbatim:name+" · Alert threshold "+String(state.failures ?? 2))
                if let start=state.downSince,start>0 { Text((isWeb ? "Failing since " : "Unreachable since ")+date(start)).foregroundStyle(Ink.warning) }
                if let last=state.lastOK,last>0 { Text((isWeb ? "Last success · " : "Last reachable · ")+date(last)) }
            }
            if let last=state.last,last>0 { Text("Last check · "+date(last)) }
            if let refreshed { Text("Status as of "+refreshed.formatted(date:.omitted,time:.standard)).foregroundStyle(Ink.quiet) }
            if let interval=state.interval {
                Text("Every \(interval/60) min · "+(state.channels ?? []).sorted().joined(separator:", "))
            }
            if let active=state.active,!active.isEmpty {
                Text("Review · "+active.map { AlertFilter(rawValue:$0)?.title ?? "Security check" }.joined(separator:", ")).foregroundStyle(Ink.warning)
            }
            if let missing=state.missing,!missing.isEmpty {
                Text("Unavailable · "+missing.map { AlertFilter(rawValue:$0)?.title ?? "Security check" }.joined(separator:", ")).foregroundStyle(Ink.warning)
            }
            if let testedAt {
                VStack(alignment:.leading,spacing:5) {
                    Text("Test sent · "+testedAt.formatted(date:.omitted,time:.standard)).fontWeight(.medium)
                    ForEach(lastTest.keys.sorted(),id:\.self) { name in
                        Text(name+(lastTest[name]==true ? " accepted the test" : " did not confirm the test"))
                            .foregroundStyle(lastTest[name]==true ? Ink.live : Ink.warning)
                    }
                    Text("Check your phone or receiver to confirm arrival.").foregroundStyle(Ink.quiet)
                }
            }
            HStack {
                Button("Send test from server…") { ask(.test) }.disabled(state.broken==true)
                Button("Change setup…") {
                    changing=true
                    selected=Set(enabled.filter { state.channels?.contains($0.rawValue)==true })
                    webAddress=state.webURL ?? ""
                    exact=(state.expected ?? 0)>0
                    code=exact ? String(state.expected ?? 200) : "200"
                    failures=state.failures ?? 2
                    label=state.monitorLabel ?? ""
                    interval=state.interval ?? 60
                    readLocal()
                }.disabled((state.total ?? 0)>0 || state.broken==true || (state.downSince ?? 0)>0)
                Spacer()
                Button("Remove from server…",role:.destructive) { ask(.remove) }
            }
            Divider()
            Text("\(state.sent ?? 0) accepted · \(state.total ?? 0) pending").font(.headline)
            if external,!state.reviewChannels.isEmpty {
                Label("Review pending alerts for "+state.reviewChannels.joined(separator:", ")+". Later alerts on those channels wait until you retry or discard the earlier message.",systemImage:"exclamationmark.triangle")
                    .foregroundStyle(Ink.warning)
            }
            if state.overflow==true { Text("Queue filled. Some alerts were lost.").foregroundStyle(Ink.warning) }
            ForEach(state.pending ?? []) { entry in
                VStack(alignment:.leading,spacing:5) {
                    Text(entry.kind+" · "+date(entry.created)).foregroundStyle(Ink.quiet)
                    Text(verbatim:entry.text)
                    if entry.review {
                        HStack {
                            Button("Discard…") { ask(.discard,entry.id) }
                            Button("Retry…") { ask(.retry,entry.id) }
                        }
                    } else { Text("Waiting for delivery").foregroundStyle(Ink.quiet) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12).surface()
            }
            if let events=state.history,!events.isEmpty {
                Text("Recent changes").font(.headline)
                ForEach(events.indices.reversed(),id:\.self) { i in
                    Text(verbatim:date(events[i].at)+" · "+events[i].text)
                }
            }
            Text("Changes to Mac channels or rules don’t affect this independent copy until you apply them again. Remove the watch here before retiring the connection.").foregroundStyle(Ink.quiet)
        }.font(.callout).fixedSize(horizontal:false,vertical:true)
    }
}

struct MissingWatchLink:View {
    let id:String
    @State private var confirm=false
    var body:some View {
        HStack {
            VStack(alignment:.leading,spacing:4) {
                Label(id.contains("/availability/") ? "Availability connection changed" : "Always On connection changed",systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                Text("Restore the saved connection to manage this server. Its scheduled watch and credentials may still be active.")
                Text("Watch ID · "+ServerWatchRequest.key(id)).textSelection(.enabled).foregroundStyle(Ink.quiet)
            }
            Spacer()
            Button("Forget link…") { confirm=true }
                .confirmationDialog("This does not stop the watch or delete server credentials. Only forget a retired server or one cleaned up independently.",isPresented:$confirm) {
                    Button("Forget local link",role:.destructive) { ServerWatches.shared.forget(id) }
                }
        }.font(.callout)
    }
}
#endif
