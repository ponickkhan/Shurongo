import SwiftUI

// Snapshot exactly what the user reviews. Never redirect a selection to a
// different session, even if two tabs point to the same saved host.
struct ProjectLaunch:Identifiable {
    let id = UUID()
    enum Target:Hashable { case terminal(UUID), tunnel(UUID) }
    struct Choice:Identifiable {
        let id:Target
        let title:String
        let detail:String
        let symbol:String
        let environment:SessionEnvironment?
        let warning:String?
        let available:Bool
        var suggested:Bool { available && warning == nil && environment != .production }
    }
    let project:Project
    let choices:[Choice]
    var suggested:Set<Target> { Set(choices.filter(\.suggested).map(\.id)) }

    @MainActor init(project:Project,tabs:Tabs,catalog:ProjectCatalog) {
        self.project = project
        var rows = [Choice]()
        for session in tabs.sessions where session.closed {
            guard let pane = session.projectPane else { continue }
            switch pane {
            case .local(let path,_):
                rows.append(Choice(id:.terminal(session.id),title:pane.title,detail:path,symbol:"terminal",
                                   environment:.local,warning:nil,available:true))
            case .ssh(let link):
                let host = catalog.host(link)
                let forwarding = link.fileStart == nil ? host?.forwarding : nil
                let warning = forwarding.map { "SSH also forwards "+$0.listen+" → "+$0.destination+":"+$0.port }
                rows.append(Choice(id:.terminal(session.id),title:host?.title ?? pane.title,
                                   detail:host?.projectAddress ?? "Review the saved SSH host",symbol:"terminal",
                                   environment:host?.environment,warning:warning,available:host != nil))
            }
        }
        for link in project.tunnels where !TunnelManager.shared.active(link.id) {
            let rule = catalog.tunnel(link)
            let host = rule.flatMap { tunnel in tunnel.server ?? catalog.hosts.first { $0.id == tunnel.hostID } }
            let detail = rule.map { $0.listenerLabel+" → "+$0.destinationLabel+"  ·  "+(host?.title ?? "Missing host") }
            rows.append(Choice(id:.tunnel(link.id),title:rule?.title ?? link.name,detail:detail ?? "Review the saved tunnel",
                               symbol:"arrow.left.arrow.right",environment:host?.environment,warning:"Port forwarding",available:rule != nil))
        }
        choices = rows
    }
    @MainActor func validate(_ selected:Set<Target>,tabs:Tabs,catalog:ProjectCatalog) throws {
        guard !selected.isEmpty,tabs.projectID == project.id,tabs.projectStore.find(project.id) == project,
              selected.isSubset(of:Set(choices.filter(\.available).map(\.id))) else {
            throw Failure("The workspace changed. Review the selection again.")
        }
        for target in selected {
            switch target {
            case .terminal(let id):
                guard let session = tabs.sessions.first(where:{ $0.id == id }),session.closed,
                      let pane = session.projectPane,project.terminals.contains(pane) else {
                    throw Failure("The terminal layout changed. Review the selection again.")
                }
                switch pane {
                case .ssh(let link):
                    guard catalog.host(link) != nil else { throw Failure("Review the changed SSH host before starting.") }
                case .local(let path,_):
                    try Self.validateDirectory(path)
                }
            case .tunnel(let id):
                guard let link = project.tunnels.first(where:{ $0.id == id }),catalog.tunnel(link) != nil,
                      !TunnelManager.shared.active(id) else { throw Failure("A tunnel changed or is already active. Review the selection again.") }
            }
        }
    }
    static func validateDirectory(_ path:String) throws {
        var folder:ObjCBool = false
        guard path.hasPrefix("/"),FileManager.default.fileExists(atPath:path,isDirectory:&folder),folder.boolValue else {
            throw Failure("The saved starting folder is unavailable. Restore the folder or open a new local tab.")
        }
    }

    @MainActor func start(_ selected:Set<Target>,tabs:Tabs) throws {
        let catalog = ProjectCatalog.current()
        try validate(selected,tabs:tabs,catalog:catalog)
        let order = tabs.sessions
        let focus = project.focused ?? project.selected
        var started = [Session]()
        var failures = [String]()
        for session in order where selected.contains(.terminal(session.id)) {
            do { started.append(try tabs.startPane(session,catalog:catalog,focus:false)) }
            catch { failures.append(session.title+" · "+error.localizedDescription) }
        }
        for link in project.tunnels where selected.contains(.tunnel(link.id)) {
            if let rule = catalog.tunnel(link) { tabs.startTunnel(rule) }
        }
        let preferred = focus.flatMap { order.indices.contains($0) ? tabs.sessions[$0] : nil }
        if let session = preferred.flatMap({ started.contains($0) ? $0 : nil }) ?? started.first {
            tabs.showProjectTab(session)
        } else { tabs.selected = "Project details" }
        if !failures.isEmpty { tabs.issue = failures.joined(separator:"\n") }
    }
}

struct ProjectLaunchSheet:View {
    @ObservedObject var tabs:Tabs
    let plan:ProjectLaunch
    @State private var selected:Set<ProjectLaunch.Target>
    @State private var problem = ""
    @Environment(\.dismiss) private var dismiss
    init(tabs:Tabs,plan:ProjectLaunch) {
        self.tabs = tabs
        self.plan = plan
        _selected = State(initialValue:plan.suggested)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            VStack(alignment:.leading,spacing:6) {
                Text("Start "+plan.project.name).font(.system(size:21,weight:.semibold)).lineLimit(1)
                Text("Choose what to start together. Existing sessions stay open.").foregroundStyle(Ink.quiet)
            }
            ScrollView {
                VStack(spacing:0) {
                    ForEach(plan.choices) { row in
                        Toggle(isOn:Binding(get:{ selected.contains(row.id) },set:{ value in
                            if value { selected.insert(row.id) } else { selected.remove(row.id) }
                            problem = ""
                        })) {
                            HStack(spacing:12) {
                                Image(systemName:row.symbol).foregroundStyle(Ink.symbol).frame(width:21)
                                VStack(alignment:.leading,spacing:4) {
                                    HStack {
                                        Text(row.title).fontWeight(.medium)
                                        EnvironmentMark(value:row.environment)
                                    }
                                    Text(row.detail).foregroundStyle(row.available ? Ink.quiet : Ink.warning).font(.callout)
                                    if let warning = row.warning { Text(warning).foregroundStyle(Ink.quiet).font(.caption) }
                                }
                                Spacer()
                            }.padding(.leading,6)
                        }.toggleStyle(.checkbox).disabled(!row.available).padding(.horizontal,14).padding(.vertical,9)
                        if row.id != plan.choices.last?.id { DirectoryDivider() }
                    }
                }.directoryPanel()
            }.scrollBounceBehavior(.basedOnSize)
            Text(problem.isEmpty ? "Sign in from each terminal or tunnel when prompted. File locations open separately." : problem)
                .foregroundStyle(problem.isEmpty ? Ink.quiet : Ink.warning).font(.callout)
                .fixedSize(horizontal:false,vertical:true)
            HStack {
                Text("\(selected.count) selected").foregroundStyle(Ink.quiet)
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(.bordered).keyboardShortcut(.cancelAction)
                Button("Start selected") {
                    do { try plan.start(selected,tabs:tabs); dismiss() }
                    catch { problem = error.localizedDescription }
                }.buttonStyle(.borderedProminent).tint(Ink.primary).disabled(selected.isEmpty)
            }.controlSize(.large)
        }.padding(22).frame(width:536,height:min(520,206 + 63 * CGFloat(plan.choices.count))).formSurface()
    }
}
