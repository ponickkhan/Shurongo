#if OLONGHON_WORKSPACE
import SwiftUI

struct WatchRuleEditor:View {
    let scope:WatchScope
    let target:ResourceHost
    @Environment(\.dismiss) private var dismiss
    @State private var rules=WatchRules()
    @State private var loadFailed=false
    @State private var error=false
    private func fallback(_ kind:MetricKind)->Int { kind == .network ? 10 : 90 }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            Text("Alert rules").font(.title2.weight(.semibold))
            HStack { EnvironmentMark(value:target.env); Text(target.host.title).lineLimit(1); Spacer() }
            Divider()
            Text("Sustained usage").font(.headline)
            ForEach(MetricKind.allCases,id:\.self) { metric in
                HStack {
                    Toggle(metric.rawValue,isOn:Binding(get:{rules.limits[metric] != nil},set:{ on in
                        rules.limits[metric]=on ? fallback(metric) : nil
                    }))
                    Spacer()
                    Text("At least").foregroundStyle(Ink.quiet)
                    Stepper("\(rules.limits[metric] ?? fallback(metric)) \(metric.unit)",
                            value:Binding(get:{rules.limits[metric] ?? fallback(metric)},set:{rules.limits[metric]=$0}),
                            in:1...(metric == .network ? 100000 : 100))
                        .monospacedDigit().disabled(rules.limits[metric]==nil)
                }
            }
            Stepper("For \(rules.minutes) min",value:$rules.minutes,in:1...60)
            Text("Network combines incoming and outgoing traffic. Continuous readings must span the full duration. A gap resets the timer. Recovery sends one update.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            Divider()
            Stepper("SSH failures in 10 min · \(rules.failures)",value:$rules.failures,in:1...500)
            Text("Start live readings or a watch with metrics for usage alerts. Check your filters in Notification Settings for phone delivery.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            if error || loadFailed { Text("Couldn’t access local alert rules. Check storage.").foregroundStyle(Ink.warning) }
            HStack {
                Button("Restore defaults") { rules=WatchRules() }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save rules") {
                    do { try WatchStore.shared.save(rules,scope); dismiss() }
                    catch { self.error=true }
                }.keyboardShortcut(.defaultAction).disabled(loadFailed)
            }
        }.padding(22).frame(width:466).background(Ink.canvas).foregroundStyle(Ink.white).onAppear {
            do { rules=try WatchStore.shared.rules(scope) } catch { loadFailed=true }
        }
    }
}

struct WatchControls:View {
    let project:UUID
    let target:ResourceHost
    @ObservedObject var watch:SecurityWatch
    @State private var editing=false
    @State private var confirm=false
    @ObservedObject var remote=ServerWatches.shared
    var body:some View {
        let state=watch.servers[target.id].flatMap { $0.target==target ? $0 : nil }
        let active=state?.interval != nil
        let managed=remote.tracks(WatchScope(project,target))
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Label(managed ? "Always On · Manage in Security" : state?.includeMetrics==true ? "Recording every \((state?.interval ?? 60)/60) min" : "Background recording off",systemImage:"clock")
                    .foregroundStyle(Ink.quiet)
                Spacer()
                Button("Alert rules…") { editing=true }.buttonStyle(AgentButtonStyle())
                if state?.includeMetrics==true {
                    Button("Stop watch") { watch.stop(target.id) }.buttonStyle(AgentButtonStyle()).help("Stop background metrics and security checks")
                } else if !managed {
                    Button(active ? "Include metrics…" : "Record in background…") { confirm=true }
                        .buttonStyle(AgentButtonStyle()).disabled(state?.busy==true)
                }
            }
            if state?.metricIssue==true { Text("Background metrics unavailable. Check the saved connection and Linux tools.").foregroundStyle(Ink.warning) }
            if let firing=state?.metrics.firing,!firing.isEmpty {
                Text("Above threshold · "+firing.map(\.rawValue).sorted().joined(separator:", ")).foregroundStyle(Ink.warning)
            }
        }.sheet(isPresented:$editing) { WatchRuleEditor(scope:WatchScope(project,target),target:target) }
        .confirmationDialog("Watch \(target.host.title) in the background?",isPresented:$confirm) {
            Button("Start security and metric checks") {
                let interval=state?.interval ?? 60
                if active { watch.stop(target.id) }
                watch.start(target,project:project,interval:interval,includeMetrics:true)
            }
        } message: {
            Text("Check security and record CPU, RAM, root disk and network every \((state?.interval ?? 60)/60) min over SSH. The watch continues when this window closes. Stop it here or from the menu bar.")
        }
    }
}

struct MetricHistoryView:View {
    let scope:WatchScope
    var archive=WatchStore.shared
    @State private var minutes=60
    @State private var buckets=[MetricBucket]()
    @State private var now=Date.now
    @State private var problem=false
    @State private var hover:Int?
    private var width:Int { max(1,minutes/240) }
    private var count:Int { minutes/width }
    private var start:Int { (Int(now.timeIntervalSince1970)/60-minutes+1)*60 }
    private func stamp(_ seconds:Int)->String {
        Date(timeIntervalSince1970:Double(seconds)).formatted(date:minutes>1440 ? .abbreviated : .omitted,time:.shortened)
    }
    private func load() {
        hover=nil
        now = .now
        do { buckets=try archive.buckets(scope,minutes:minutes,at:now); problem=false }
        catch { buckets=[];problem=true }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("History").font(.headline)
                Spacer()
                Picker("Range",selection:$minutes) {
                    Text("1h").tag(60); Text("24h").tag(1440); Text("7d").tag(10080); Text("30d").tag(43200)
                }.labelsHidden().pickerStyle(.segmented).frame(width:230)
                Button { load() } label: { Image(systemName:"arrow.clockwise") }.accessibilityLabel("Refresh history")
            }
            if problem { Text("Unable to read saved metrics. Check local storage.").foregroundStyle(Ink.warning) }
            else if buckets.isEmpty {
                ContentUnavailableView("No readings in this period",systemImage:"chart.xyaxis.line",
                    description:Text("Take a live reading or start background recording. History is saved on this Mac for 30 days."))
            } else {
                let visible=hover.map { id in buckets.filter { $0.id==id } } ?? buckets
                HStack {
                    Text(hover.map(stamp) ?? "\(buckets.reduce(0) { $0+$1.count }) samples")
                    Spacer()
                    Text("Average and peak · \(width) min intervals")
                }.font(.callout).foregroundStyle(Ink.quiet)
                ForEach(MetricKind.allCases,id:\.self) { kind in
                    HStack {
                        Text(kind.rawValue).fontWeight(.medium)
                        Spacer()
                        Text(summary(visible,kind)).monospacedDigit().foregroundStyle(Ink.quiet)
                    }
                    graph(kind)
                }
                HStack { Text(stamp(start)); Spacer();Text("Gaps have no samples");Spacer();Text(stamp(Int(now.timeIntervalSince1970))) }
                    .font(.caption).foregroundStyle(Ink.quiet)
            }
        }.padding(18).surface()
        .task(id:minutes) { load() }
        .onReceive(Timer.publish(every:30,on:.main,in:.common).autoconnect()) { _ in if hover==nil { load() } }
    }
    private func summary(_ data:[MetricBucket],_ kind:MetricKind)->String {
        let total=data.reduce(0){ $0+$1.count }
        guard total>0 else { return "No samples" }
        let mean=data.reduce(0.0) { $0+$1.value(kind,maximum:false)*Double($1.count) }/Double(total)
        let high=data.map { $0.value(kind,maximum:true) }.max() ?? 0
        let unit=kind == .network ? " MiB/s" : "%"
        return String(format:"%.2f",mean)+unit+" avg   ·   "+String(format:"%.2f",high)+unit+" peak"
    }
    private func graph(_ kind:MetricKind)->some View {
        let scale=kind == .network ? max(0.01,buckets.map { $0.value(kind,maximum:true) }.max() ?? 0) : 100
        return Canvas { context,size in
            let stride=size.width/CGFloat(count)
            for bucket in buckets {
                let x=CGFloat((bucket.id-start)/(60*width))*stride
                for maximum in [true,false] {
                    let h=max(1,CGFloat(bucket.value(kind,maximum:maximum)/scale)*size.height)
                    let rect=CGRect(x:x,y:size.height-h,width:max(1,stride-0.6),height:h)
                    context.fill(Path(rect),with:.color(Ink.mint.opacity(maximum ? 0.32 : 0.85)))
                }
            }
            if let hover {
                let x=CGFloat((hover-start)/(60*width))*stride
                context.fill(Path(CGRect(x:x,y:0,width:stride,height:size.height)),with:.color(Ink.white.opacity(0.16)))
            }
        }.frame(height:58).background(Ink.field).clipShape(RoundedRectangle(cornerRadius:5))
        .overlay { GeometryReader { proxy in
            Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                if case .active(let point)=phase,proxy.size.width>0 {
                    let slot=min(count-1,max(0,Int(point.x/proxy.size.width*CGFloat(count))))
                    hover=start+slot*60*width
                } else { hover=nil }
            }
        }}
    }
}

struct WatchTimeline:View {
    let scope:WatchScope
    let stamp:Date?
    @State private var entries=[WatchChange]()
    @State private var issue=false
    @State private var expanded=false
    private func load() {
        do { entries=try WatchStore.shared.changes(scope); issue=false }
        catch { issue=true }
    }
    var body:some View {
        DisclosureGroup("Change history",isExpanded:$expanded) {
            VStack(alignment:.leading,spacing:9) {
                Button("Refresh history") { load() }.buttonStyle(.link)
                if issue { Text("History unavailable.").foregroundStyle(Ink.warning) }
                else if entries.isEmpty { Text("No saved events for this connection.").foregroundStyle(Ink.quiet) }
                ForEach(entries) { entry in
                    HStack(alignment:.top) {
                        Text(entry.date.formatted(date:.abbreviated,time:.standard)).monospacedDigit().foregroundStyle(Ink.quiet)
                        Text(entry.text)
                    }.font(.callout)
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.top,10)
        }.padding(14).surface().onChange(of:expanded) { _,on in if on { load() } }
            .onChange(of:scope) { _,_ in if expanded { load() } }
            .onChange(of:stamp) { _,_ in if expanded { load() } }
    }
}

struct DeliveryQueueView:View {
    @ObservedObject var channels:SecurityChannels
    let key:ChannelKey
    @Environment(\.dismiss) private var dismiss
    @State private var retry:UUID?
    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(key.channel.rawValue+" delivery queue").font(.title2.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            let items=channels.queues[key] ?? []
            if items.isEmpty { Text("No pending messages.") }
            ScrollView {
                VStack(alignment:.leading,spacing:12) {
                    ForEach(items) { item in
                        VStack(alignment:.leading,spacing:6) {
                            Text(item.created.formatted(date:.abbreviated,time:.standard)).foregroundStyle(Ink.quiet)
                            Text(item.events.map(\.label).joined(separator:" · ")).fontWeight(.medium)
                            if let reason=item.reason { Text(reason).foregroundStyle(Ink.warning) }
                            if item.state == .review {
                                HStack {
                                    Button("Discard") { channels.resolve(key,id:item.id,retry:false) }
                                    Button("Retry…") { retry=item.id }
                                }
                            } else if item.state == .sending { Text("Sending…") }
                            else { Text("Next attempt "+item.due.formatted(date:.abbreviated,time:.standard)) }
                        }.frame(maxWidth:.infinity,alignment:.leading).padding(12).surface()
                    }
                }
            }
        }.frame(width:470,height:360).padding(20).background(Ink.canvas).foregroundStyle(Ink.white)
        .confirmationDialog("The message may already have arrived. Send again?",isPresented:Binding(get:{retry != nil},set:{if !$0 { retry=nil }}),presenting:retry) { id in
            Button("Retry delivery") { channels.resolve(key,id:id,retry:true) }
        }
    }
}
#endif
