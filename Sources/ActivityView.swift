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

    private var filtered:[ActivityEvent] {
        let since = today ? Calendar.current.startOfDay(for:Date()) : nil
        let text = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return log.events.filter { $0.matches(text,area:area,outcome:nil,since:since) }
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
            Toggle("Record activity on this Mac",isOn:$log.enabled).toggleStyle(.switch)
            Text("Keeps the latest 500 events, including server and bucket names. Excludes commands, terminal output, credentials, filenames and paths.")
                .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            Divider()
            Button("Clear activity log…",role:.destructive) {
                settings = false
                clearing = true
            }.disabled(log.events.isEmpty && log.warning == nil)
        }.padding(18).frame(width:302).formSurface()
    }
    @State private var expanded:UUID?
    private func reset() { query = ""; area = nil; outcome = nil; today = false }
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
            Menu {
                Picker("Area",selection:$area) {
                    Text("All areas").tag(ActivityEvent.Area?.none)
                    ForEach(ActivityEvent.Area.allCases,id:\.self) { Text($0.displayName).tag(Optional($0)) }
                }
            } label: { Text(area?.displayName ?? "All areas") }.menuStyle(.borderlessButton).fixedSize().padding(.trailing,10)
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
                Text("Activity log").pageTitle()
                Spacer()
                SearchBox(text:$query,hint:"Search activity")
                DirectoryLayout(cards:$cards)
                Button { export(entries) } label: {
                    Label("Export",systemImage:"square.and.arrow.up")
                }.buttonStyle(ActionStyle(primary:false)).disabled(entries.isEmpty).help("Export visible events as JSON")
                Button { settings.toggle() } label: {
                    Image(systemName:"slider.horizontal.3").frame(width:34,height:34)
                }.buttonStyle(SidebarStyle()).help("Recording and privacy").accessibilityLabel("Recording and privacy")
                    .popover(isPresented:$settings) { options }
            }
            if let warning = log.warning { Text(warning).foregroundStyle(Ink.warning) }
            if log.events.isEmpty {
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
                Circle().fill(log.enabled ? Ink.live : Ink.warning).frame(width:6,height:6)
                Text(log.enabled ? "Recording locally" : "Recording paused")
                if !log.enabled { Button("Resume") { log.enabled = true } }
                Spacer()
                if !entries.isEmpty && entries.count != log.events.count {
                    Button("Clear filters",action:reset).buttonStyle(.link)
                }
                Text("\(entries.count) of \(log.events.count) events").monospacedDigit()
            }.font(.callout).foregroundStyle(Ink.quiet)
        }.padding(32).background(Ink.canvas)
        .alert("Clear all activity?",isPresented:$clearing) {
            Button("Cancel",role:.cancel) {}
            Button("Clear all",role:.destructive) { log.clear(); reset() }
        } message: { Text("This removes all recorded events on this Mac, including those hidden by filters. Exported files are unchanged.") }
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
