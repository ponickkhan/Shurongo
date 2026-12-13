import SwiftUI
import UniformTypeIdentifiers

struct ActivityView:View {
    @ObservedObject private var log = ActivityLog.shared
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
        return log.events.filter { $0.matches(text,area:area,outcome:outcome,since:since) }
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
    var body:some View {
        let entries = filtered
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:12) {
                Text("Activity log").pageTitle()
                Spacer()
                Button { export(entries) } label: {
                    Label("Export",systemImage:"square.and.arrow.up")
                }.buttonStyle(ActionStyle(primary:false)).disabled(entries.isEmpty).help("Export visible events as JSON")
                Button { settings.toggle() } label: {
                    Image(systemName:"slider.horizontal.3").frame(width:36,height:36).surface(9)
                }.buttonStyle(.plain).help("Recording and privacy").popover(isPresented:$settings) { options }
            }
            HStack(spacing:12) {
                SearchBox(text:$query,hint:"Search activity")
                Picker("Activity",selection:$area) {
                    Text("All activity").tag(ActivityEvent.Area?.none)
                    ForEach(ActivityEvent.Area.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
                Picker("Outcome",selection:$outcome) {
                    Text("All outcomes").tag(ActivityEvent.Outcome?.none)
                    ForEach(ActivityEvent.Outcome.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                }.labelsHidden().fixedSize()
                Spacer(minLength:0)
                Toggle("Today",isOn:$today).toggleStyle(.button)
            }
            if let warning = log.warning { Text(warning).foregroundStyle(Ink.warning) }
            if entries.isEmpty {
                ContentUnavailableView {
                    Label(log.events.isEmpty ? "No activity yet" : "No matching events",systemImage:"clock.arrow.circlepath")
                } description: {
                    Text(log.events.isEmpty ? "Connections, transfers and other actions will appear here when recording is on." : "Try another search or clear the filters.")
                } actions: {
                    if !log.events.isEmpty {
                        Button("Clear filters") { query = ""; area = nil; outcome = nil; today = false }
                    }
                }.centeredPlaceholder()
            } else {
                ScrollView {
                    LazyVStack(spacing:0) {
                        ForEach(entries) { event in
                            ActivityRow(event:event)
                            Divider().padding(.leading,64)
                        }
                    }.padding(.horizontal,14)
                }.surface(14)
            }
            HStack(spacing:8) {
                Circle().fill(log.enabled ? Ink.mint : Ink.warning).frame(width:7,height:7)
                Text(log.enabled ? "Recording locally" : "Recording paused")
                if !log.enabled { Button("Resume") { log.enabled = true } }
                Spacer()
                Text("\(entries.count) of \(log.events.count) events").monospacedDigit()
            }.font(.callout).foregroundStyle(Ink.quiet)
        }.padding(32)
        .alert("Clear all activity?",isPresented:$clearing) {
            Button("Cancel",role:.cancel) {}
            Button("Clear all",role:.destructive) { log.clear() }
        } message: { Text("This removes all recorded events on this Mac, including those hidden by filters. Exported files are unchanged.") }
        .alert("Couldn’t save the export",isPresented:$exportError) { Button("OK") {} }
    }
}

private struct ActivityRow:View {
    let event:ActivityEvent
    private var icon:String {
        switch event.area {
        case .ssh: return "terminal"
        case .tunnels: return "arrow.left.arrow.right"
        case .transfers: return "arrow.up.arrow.down"
        case .files: return "folder"
        case .hosts: return "server.rack"
        case .keys: return "key"
        }
    }
    private var color:Color {
        switch event.outcome {
        case .success: return Ink.mint
        case .failed: return Ink.warning
        case .stopped,.info: return Ink.quiet
        }
    }
    var body:some View {
        HStack(spacing:14) {
            Image(systemName:icon).foregroundStyle(Ink.mint).frame(width:36,height:36).surface(10,color:Ink.mint.opacity(0.09))
            VStack(alignment:.leading,spacing:5) {
                Text(event.action).font(.system(size:14,weight:.medium))
                Text(event.area.rawValue+"  ·  "+event.target).font(.system(size:12)).foregroundStyle(Ink.quiet).truncationMode(.middle)
            }.lineLimit(1).help(event.action+"  ·  "+event.target)
            Spacer()
            Text(event.outcome.rawValue).font(.system(size:12,weight:.medium)).foregroundStyle(color)
                .padding(.horizontal,10).frame(height:24).background(color.opacity(0.1),in:Capsule())
            VStack(alignment:.trailing,spacing:4) {
                Text(event.date,format:.dateTime.hour().minute().second()).monospacedDigit()
                Text(event.date,format:.dateTime.month().day().year()).foregroundStyle(Ink.quiet)
            }.font(.system(size:12)).frame(width:105,alignment:.trailing)
        }.padding(.vertical,13).contextMenu {
            Button("Copy event") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString([event.date.ISO8601Format(),event.area.rawValue,event.action,event.target,event.outcome.rawValue].joined(separator:" · "),forType:.string)
            }
        }
    }
}
