import SwiftUI
import UniformTypeIdentifiers

struct ActivityView:View {
    @AppStorage("activity.cards") private var cards = false
    @ObservedObject var log = ActivityLog.shared
    @State private var query = ""
    @State private var area:ActivityEvent.Area?
    @State private var outcome:ActivityEvent.Outcome?
    @State private var today = false
    @State private var clearing = false
    @State private var exportError = false
    @State private var settings = false

    #if OLONGHON_WORKSPACE
    @EnvironmentObject private var tabs: Tabs
    @ObservedObject private var journal = AgentAudit.shared
    @State private var project: UUID?
    @State private var run: UUID?
    private var combined: [ActivityEvent] { log.events + journal.events }
    private var areaLabel: String { area == .agents ? "More areas" : area?.displayName ?? "All areas" }
    private var recordingTitle: String { "Record general activity" }
    private var clearTitle: String { "Clear general activity…" }
    private var clearQuestion: String { "Clear general activity?" }
    private var privacy: String {
        let location = log.persistsOnDisk ? "on this Mac" : "in memory for this session"
        return "Keeps up to \(ActivityLog.limit) general events \(location), including server and bucket names. Agent checks are logged separately on this Mac. Pausing or clearing general activity keeps the agent audit trail."
    }
    #else
    private var combined: [ActivityEvent] { log.events }
    private var areaLabel: String { area?.displayName ?? "All areas" }
    private var recordingTitle: String { "Record activity on this Mac" }
    private var clearTitle: String { "Clear activity log…" }
    private var clearQuestion: String { "Clear all activity?" }
    private var privacy: String { "Keeps the latest 500 events, including server and bucket names. Excludes commands, terminal output, credentials, filenames and paths." }
    #endif

    private var totalCount: Int {
        #if OLONGHON_WORKSPACE
        return log.events.count + journal.events.count
        #else
        return log.events.count
        #endif
    }
    private var filtered:[ActivityEvent] {
        let since = today ? Calendar.current.startOfDay(for:Date()) : nil
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let selected = combined.filter { event in
            #if OLONGHON_WORKSPACE
            if let project, event.audit?.project != project { return false }
            if let run, event.audit?.run != run { return false }
            #endif
            return event.matches(text,area:area,outcome:nil,since:since)
        }
        #if OLONGHON_WORKSPACE
        return selected.sorted { $0.date > $1.date }
        #else
        return selected
        #endif
    }
    private func export(_ events:[ActivityEvent]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Shurongo-activity.json"
        panel.message = "Export the visible events, including server and bucket names."
        guard panel.runModal() == .OK,let url = panel.url else { return }
        do { try ActivityLog.export(events).write(to:url,options:.atomic) }
        catch { exportError = true }
    }
    private var options:some View {
        VStack(alignment:.leading,spacing:14) {
            Toggle(recordingTitle,isOn:$log.enabled).toggleStyle(.switch)
            Text(privacy)
                .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            Divider()
            Button(clearTitle,role:.destructive) {
                settings = false
                clearing = true
            }.disabled(log.events.isEmpty && log.warning == nil)
        }.padding(18).frame(width:302).formSurface()
    }
    @State private var expanded:UUID?
    private func reset() {
        query = ""; area = nil; outcome = nil; today = false
        #if OLONGHON_WORKSPACE
        project = nil; run = nil
        #endif
    }
    private func filters(_ scope:[ActivityEvent]) -> some View {
        HStack(spacing:5) {
            ScopeButton("All",scope.count,selected:outcome == nil) { outcome = nil }
            ScopeButton("Failed",scope.filter { $0.outcome == .failed }.count,selected:outcome == .failed) { outcome = .failed }
            Menu {
                Picker("Outcome",selection:$outcome) {
                    Text("All outcomes").tag(ActivityEvent.Outcome?.none)
                    ForEach(ActivityEvent.Outcome.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                }
            } label: {
                Text(outcome == .failed ? "More" : outcome?.rawValue ?? "More")
            }.menuStyle(.borderlessButton).fixedSize().padding(.leading,6).accessibilityLabel("Outcome")
            Spacer()
            #if OLONGHON_WORKSPACE
            Button {
                if area == .agents { area = nil; run = nil; project = nil }
                else { area = .agents }
            } label: {
                Label("Agents",systemImage:"cpu").padding(.horizontal,9).frame(height:30)
                    .foregroundStyle(area == .agents ? Ink.mint : Ink.quiet)
                    .background(area == .agents ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
            }.buttonStyle(SidebarStyle()).accessibilityAddTraits(area == .agents ? .isSelected : [])
            #endif
            Menu {
                Picker("Area",selection:$area) {
                    Text("All areas").tag(ActivityEvent.Area?.none)
                    ForEach(ActivityEvent.Area.allCases,id:\.self) { Text($0.displayName).tag(Optional($0)) }
                }
            } label: { Text(areaLabel) }.menuStyle(.borderlessButton).fixedSize().padding(.trailing,10)
            Button { today.toggle() } label: {
                Label("Today",systemImage:"calendar").padding(.horizontal,9).frame(height:30)
                    .foregroundStyle(today ? Ink.mint : Ink.quiet)
                    .background(today ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
            }.buttonStyle(SidebarStyle()).accessibilityAddTraits(today ? .isSelected : [])
        }
    }
    private func timeline(_ entries:[ActivityEvent]) -> some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0) {
                ForEach(ActivityDay.sections(entries)) { day in
                    HStack {
                        Text(day.id,style:.date).fontWeight(.medium)
                        if Calendar.current.isDateInToday(day.id) { Text("·  Today") }
                        else if Calendar.current.isDateInYesterday(day.id) { Text("·  Yesterday") }
                        Spacer()
                        Text(day.events.count == 1 ? "1 event" : "\(day.events.count) events")
                    }.font(.callout).foregroundStyle(Ink.quiet).padding(.horizontal,16).frame(height:36).background(Ink.field)
                    if cards {
                        LazyVGrid(columns:directoryColumns(true),spacing:14) {
                            ForEach(day.events) { event in
                                ActivityRow(event:event,expanded:$expanded,card:true).directoryPanel()
                            }
                        }.padding(14)
                    } else {
                        ForEach(day.events) { event in
                            if event.id != day.events.first?.id { DirectoryDivider() }
                            ActivityRow(event:event,expanded:$expanded)
                        }
                    }
                }
            }.directoryPanel()
        }.scrollBounceBehavior(.basedOnSize)
    }
    var body:some View {
        let scope = filtered
        let entries = scope.filter { outcome == nil || $0.outcome == outcome }
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                PageHeading("Activity log","list.bullet.rectangle")
                Spacer()
                SearchBox(text:$query,hint:"Search activity")
                DirectoryLayout(cards:$cards)
                RowAction("Export visible events as JSON","square.and.arrow.up",size:32) { export(entries) }
                    .foregroundStyle(Ink.symbol).disabled(entries.isEmpty)
                RowAction("Recording and privacy","slider.horizontal.3",size:32) { settings.toggle() }
                    .foregroundStyle(Ink.symbol)
                    .popover(isPresented:$settings) { options }
            }
            if let warning = log.warning { Text(warning).foregroundStyle(Ink.warning) }
            #if OLONGHON_WORKSPACE
            if let warning = journal.warning { Text(warning).foregroundStyle(Ink.warning) }
            if area == .agents {
                HStack(spacing:12) {
                    Label("Agent audit",systemImage:"lock.shield").fontWeight(.semibold)
                    if let id = project {
                        Button { project = nil; run = nil } label: {
                            Label(tabs.projectStore.find(id)?.name ?? String(id.uuidString.prefix(8)),systemImage:"xmark.circle")
                        }.buttonStyle(.plain).lineLimit(1).help("Show all projects")
                    }
                    if let id = run {
                        Button { run = nil } label: {
                            Label("Run " + id.uuidString.prefix(8),systemImage:"xmark.circle")
                        }.buttonStyle(.plain).help("Show all runs")
                    }
                    Spacer()
                    Text("Newest first").foregroundStyle(Ink.quiet)
                }.font(.callout).foregroundStyle(Ink.mint)
            }
            #endif
            if totalCount == 0 && area == nil {
                ContentUnavailableView {
                    Label(log.enabled ? "No activity yet" : "Recording paused",systemImage:"clock.arrow.circlepath")
                } description: {
                    Text(log.enabled ? "Connections, transfers and other actions will appear here." : "Resume recording to keep a local history of your activity.")
                }.centeredPlaceholder()
            } else {
                filters(scope)
                if entries.isEmpty { EmptyResults(title:"No matching events",reset:reset) }
                else { timeline(entries) }
            }
            HStack(spacing:8) {
                #if OLONGHON_WORKSPACE
                Circle().fill(journal.warning == nil ? Ink.live : Ink.warning).frame(width:6,height:6)
                Text(journal.warning == nil ? "Agent audit saved locally" : "Audit unavailable")
                if !log.enabled { Text("· General activity paused") }
                #else
                Circle().fill(log.enabled ? Ink.live : Ink.warning).frame(width:6,height:6)
                Text(log.enabled ? "Recording locally" : "Recording paused")
                #endif
                if !log.enabled { Button("Resume") { log.enabled = true } }
                Spacer()
                if !entries.isEmpty && entries.count != totalCount {
                    Button("Clear filters",action:reset).buttonStyle(.link)
                }
                Text(totalCount == 1 ? "\(entries.count) of 1 event" : "\(entries.count) of \(totalCount) events").monospacedDigit()
            }.font(.callout).foregroundStyle(Ink.quiet)
        }.pageInsets().background(Ink.canvas)
        #if OLONGHON_WORKSPACE
        .onReceive(Timer.publish(every:3,on:.main,in:.common).autoconnect()) { _ in journal.refresh() }
        .onAppear {
            journal.refresh()
            if let id = tabs.agentLogProject {
                area = .agents
                project = id
                run = tabs.agentLogRun
            }
        }
        .onChange(of:area) { _,value in
            if value != .agents { project = nil; run = nil }
        }
        #endif
        .alert(clearQuestion,isPresented:$clearing) {
            Button("Cancel",role:.cancel) {}
            Button("Clear all",role:.destructive) { log.clear(); reset() }
        } message: {
            #if OLONGHON_WORKSPACE
            Text("This clears general activity, including hidden events. The agent audit and exported files stay intact.")
            #else
            Text("This removes all recorded events on this Mac, including those hidden by filters. Exported files are unchanged.")
            #endif
        }
        .alert("Couldn’t save the export",isPresented:$exportError) { Button("OK") {} }
    }
}

private struct ActivityRow:View {
    let event:ActivityEvent
    @Binding var expanded:UUID?
    var card = false
    private var icon:String {
        switch event.area {
        case .ssh: return "terminal"
        case .tunnels: return "arrow.left.arrow.right"
        case .transfers: return "arrow.up.arrow.down"
        case .files: return "folder"
        case .hosts: return "rectangle.connected.to.line.below"
        case .keys: return "key"
        #if OLONGHON_WORKSPACE
        case .agents: return "cpu"
        #endif
        }
    }
    private var summary:String {
        [event.date.ISO8601Format(),event.area.displayName,event.action,event.target,event.outcome.rawValue].joined(separator:" · ")
    }
    private var statusIcon:String {
        switch event.outcome {
        case .failed: return "exclamationmark.triangle"
        case .success: return "checkmark"
        case .stopped: return "stop.circle"
        case .info: return "info.circle"
        }
    }
    var body:some View {
        let open = expanded == event.id
        VStack(spacing:0) {
            Button { expanded = open ? nil : event.id } label: {
                VStack(alignment:.leading,spacing:10) {
                HStack(spacing:14) {
                    Text(event.date,format:.dateTime.hour().minute().second()).monospacedDigit()
                        .frame(width:95,alignment:.leading).foregroundStyle(Ink.quiet)
                    Image(systemName:icon).font(.system(size:15)).frame(width:22).foregroundStyle(Ink.symbol)
                    if card { Spacer(minLength:0) }
                    if !card { description }
                    HStack(spacing:6) {
                        Image(systemName:statusIcon).frame(width:16)
                        Text(event.outcome.rawValue)
                    }.foregroundStyle(event.outcome == .failed ? Ink.warning : Ink.quiet).frame(width:86,alignment:.leading)
                    Image(systemName:open ? "chevron.down" : "chevron.right").font(.caption).frame(width:10).foregroundStyle(Ink.quiet)
                }
                if card { description }
                }.lineLimit(1).font(.system(size:12.5)).padding(.horizontal,16).frame(height:card ? 96 : 60).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(DirectoryHover()).help(open ? "Hide event details" : "Show event details")
            if open {
                VStack(spacing:8) {
                    DetailLine(label:"Action",value:event.action)
                    DetailLine(label:"Target",value:event.target,monospaced:true)
                    #if OLONGHON_WORKSPACE
                    if let a = event.audit {
                        DetailLine(label:"Project ID",value:a.project.uuidString,monospaced:true)
                        if let id = a.run { DetailLine(label:"Run ID",value:id.uuidString,monospaced:true) }
                        DetailLine(label:"Local account",value:"UID " + String(a.localUID) + (a.process.map { " · Verified PID " + String($0) } ?? ""))
                        DetailLine(label:"Project rules",value:a.rules)
                        if let v = a.engineVersion { DetailLine(label:"Engine policy",value:"Version " + String(v)) }
                    }
                    #endif
                    (card ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())) {
                        DetailLine(label:"Time",value:event.date.formatted(.dateTime.year().month().day().hour().minute().second().timeZone()))
                        CopyValueButton(value:summary,label:"Copy event").fixedSize()
                    }
                }.padding(16).background(Ink.field)
            }
        }.contextMenu {
            Button("Copy event") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(summary,forType:.string)
            }
        }
    }
    private var description:some View {
        VStack(alignment:.leading,spacing:4) {
                        Text(event.action).font(.system(size:14,weight:.medium))
                        Text(event.area.displayName+"  ·  "+event.target).foregroundStyle(Ink.quiet).truncationMode(.middle)
                    }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
