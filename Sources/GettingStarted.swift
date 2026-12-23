import SwiftUI
import UniformTypeIdentifiers

// Import a draft only. Never evaluate Match/Include/commands, copy secrets or
// silently treat an alias as a reachable hostname for non-interactive Agents.
enum SSHStarter {
    static func drafts(_ config: String) -> [Host] {
        var result = [Host](), seen = Set<String>()
        var alias: String?, hostname = "", user = "", port = ""
        func finish() {
            guard let alias, !hostname.isEmpty, !seen.contains(alias.lowercased()) else { return }
            var host = Host(name:alias)
            guard (try? host.setEndpoint(hostname, username:user, port:port)) != nil else { return }
            seen.insert(alias.lowercased())
            result.append(host)
        }
        func literal(_ value: String) -> Bool {
            value.range(of:#"^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$"#,options:.regularExpression) != nil
        }
        for line in config.split(whereSeparator: \.isNewline) {
            let parts = line.prefix { $0 != "#" }.split { $0.isWhitespace || $0 == "=" }.map(String.init)
            guard let key = parts.first?.lowercased() else { continue }
            if key == "host" || key == "match" {
                finish()
                alias = key == "host" && parts.count == 2 && literal(parts[1]) ? parts[1] : nil
                hostname = ""; user = ""; port = ""
            } else if alias != nil {
                if ["include","proxyjump","proxycommand","localcommand","remotecommand","hostkeyalias","knownhostscommand"].contains(key) {
                    alias = nil
                } else if ["hostname","user","port"].contains(key) {
                    guard parts.count == 2, literal(parts[1]) else { alias = nil; continue }
                    if key == "hostname" && hostname.isEmpty { hostname = parts[1] }
                    if key == "user" && user.isEmpty { user = parts[1] }
                    if key == "port" && port.isEmpty { port = parts[1] }
                }
            }
        }
        finish()
        return result
    }
}

enum StarterGuide {
    // Opening Help again must never pin the guide or reset first launch.
    static func claimFirstVisit(defaults:UserDefaults, hasProjects:Bool) -> Bool {
        let key = "showStarter.v1"
        guard defaults.object(forKey:key) == nil else { return false }
        defaults.set(false,forKey:key)
        return !hasProjects && defaults.data(forKey:"savedHosts.v1") == nil
            && defaults.data(forKey:"vault.connections.v1") == nil
    }
}

struct GettingStarted: View {
    @EnvironmentObject private var tabs: Tabs
    @AppStorage("savedHosts.v1") private var stored = Data()
    @ObservedObject private var usage = Usage.shared
    @State private var choice: UUID?
    @State private var draft: Host?
    @State private var name = ""
    @State private var imports: [Host] = []
    @State private var issue = ""
    @State private var privacy = false
    private var hosts: [Host] { (try? JSONDecoder().decode([Host].self,from:stored)) ?? [] }
    private var selectedHost: Host? {
        if let choice { return hosts.first { $0.id == choice } }
        return hosts.count == 1 ? hosts.first : nil
    }
    private func openAgents(_ host: Host) {
        do {
            guard let switcher = tabs.switcher, Host.saved().contains(host) else {
                throw Failure("The connection changed. Review it in Connections.")
            }
            let item = Project(name:name.isEmpty ? host.title : name,terminals:[.ssh(.ssh(host))])
            try tabs.projectStore.save(item)
            switcher.open(item.id)
            switcher.find(item.id)?.selected = "Agents"
        } catch { issue = error.localizedDescription }
    }

    private func readConfig() {
        issue = ""
        let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh/config")
        guard let values = try? file.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),
              values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize, size <= 1_048_576,
              let config = try? String(contentsOf:file,encoding:.utf8) else {
            issue = "Couldn’t read a regular SSH config file under 1 MB. Add a server manually."
            return
        }
        imports = SSHStarter.drafts(config)
        if imports.isEmpty { issue = "No simple Host entries with a HostName. Add the server manually instead." }
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                HStack {
                    Text("Get started").pageTitle()
                    Spacer()
                    Button("Go to Connections") { tabs.selected = "Connections" }
                        .buttonStyle(.plain).foregroundStyle(Ink.quiet)
                }
                HStack(spacing:18) {
                    Button { tabs.open() } label: {
                        Label("Local terminal  ⌘T",systemImage:"terminal")
                    }.buttonStyle(ActionStyle()).help("Open your default local shell")
                    Button { tabs.open(studio:true) } label: {
                        Label("Try Studio  ⌥⌘T",systemImage:"terminal.fill")
                    }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                        .help("Open a local shell with Git status and inline suggestions")
                }
                VStack(alignment:.leading,spacing:14) {
                    Label("Connect a server",systemImage:"server.rack").font(.title3.weight(.semibold))
                    Text("Add a server or import one from your SSH config. Choose Save & Connect to check your login. You can return here from Help → Get Started.")
                        .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                    if !hosts.isEmpty {
                        HStack {
                            Picker("Server",selection:Binding(get:{selectedHost?.id},set:{choice = $0; name = ""; issue = ""})) {
                                Text("Choose a saved server").tag(nil as UUID?)
                                ForEach(hosts) { host in Text(verbatim:host.title+" · "+host.projectAddress).tag(Optional(host.id)) }
                            }
                            if let host = selectedHost {
                                Button("Connect") { tabs.connect(host) }.buttonStyle(ActionStyle())
                            }
                        }
                    }
                    HStack(spacing:16) {
                        Button("Add SSH server") { issue = ""; draft = Host() }.buttonStyle(ActionStyle(primary:hosts.isEmpty))
                        if imports.isEmpty {
                            Button("Import from SSH config…",action:readConfig).buttonStyle(.plain).foregroundStyle(Ink.mint)
                        } else {
                            Menu("Review a server…") {
                                ForEach(imports) { host in
                                    Button(host.name+" · "+host.projectAddress) { draft = host; imports = [] }
                                }
                            }.fixedSize()
                        }
                    }
                    if let host = selectedHost, tabs.sessions.contains(where: { $0.host?.id == host.id && $0.phase == .connected }) {
                        Label("SSH session connected",systemImage:"checkmark.circle.fill").foregroundStyle(Ink.mint)
                    }
                    if !imports.isEmpty {
                        Text("Only simple hostnames, users and ports are copied. Verify the address and select your key before saving. Other SSH options are omitted.")
                            .font(.callout).foregroundStyle(Ink.quiet)
                    }
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading).directoryPanel()
                #if OLONGHON_WORKSPACE
                VStack(alignment:.leading,spacing:12) {
                    Label("Work in a project",systemImage:"rectangle.stack").font(.title3.weight(.semibold))
                    Text("Organize terminals, files and tunnels together. Open the project to use Monitor, Security or Agents. Review access before sending an agent request.")
                        .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                    if let host = selectedHost {
                        HStack {
                            TextField("Project name",text:$name,prompt:Text(host.title)).textFieldStyle(.roundedBorder)
                            Button("Create project & open Agents") { openAgents(host) }.buttonStyle(ActionStyle())
                        }
                    }
                    Button("View projects") { tabs.selected = "Projects" }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }.padding(20).frame(maxWidth:.infinity,alignment:.leading).directoryPanel()
                #endif
                if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning).textSelection(.enabled) }
                Button { privacy = true } label: {
                    HStack {
                        Label("Optional usage report",systemImage:"hand.raised")
                        Spacer()
                        Text(usage.report == nil ? "Off" : usage.automatic ? "Sharing" : "On this Mac")
                        Image(systemName:"chevron.right")
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                Text("All features work with reporting off.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            }.frame(maxWidth:660).padding(.horizontal,36).padding(.vertical,26).frame(maxWidth:.infinity)
        }
        .sheet(isPresented:$privacy) { UsageSettings() }
        .sheet(item:$draft) { host in
            HostEditor(draft:host,existing:false,copying:false,groups:HostDirectory(hosts:hosts,files:[],query:"",service:"All",group:nil,favorites:false).groups) { updated in
                let saved = try UserDefaults.standard.data(forKey:"savedHosts.v1").map { try JSONDecoder().decode([Host].self,from:$0) } ?? []
                guard !saved.contains(where:{$0.id == updated.id}) else { throw Failure("Already saved.") }
                guard !saved.contains(where: { $0.endpointID == updated.endpointID && $0.forwarding == updated.forwarding }) else {
                    throw Failure("This server is already saved. Choose it from the server list.")
                }
                stored = try JSONEncoder().encode(saved+[updated])
                ActivityLog.shared.record(.hosts,"Added SSH host",updated.logTarget,.success)
                choice = updated.id
                name = updated.title
            }.environmentObject(tabs)
        }
    }
}

struct UsageSettings: View {
    @ObservedObject var usage = Usage.shared
    @Environment(\.dismiss) private var dismiss
    @State private var notice = ""
    @State private var preview = false

    private func export(_ report: UsageReport) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Shurongo-usage.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try report.data().write(to:url,options:.atomic)
            notice = "Report saved. Share it only if you choose to."
        } catch { notice = "Couldn’t save the report. Choose a different location." }
    }
    private func row(_ title: String, _ reached: Bool) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(reached ? "Recorded" : "No activity yet").foregroundStyle(.secondary)
        }
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack {
                Label("Usage report",systemImage:"hand.raised").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    Text("Optional. Counts start when you join. A random identifier links updates from this Mac. Your personal account, server addresses, commands, questions and answers are excluded.")
                    Text("We count a successful SSH terminal login, a submitted Agents question and a completed tool result. We also count app activations on UTC days 7 and 30 after joining and in the week beginning on each day. Your join day is included.")
                        .foregroundStyle(.secondary)
                    if let report = usage.report {
                        Divider()
                        Text(usage.automatic ? "Sharing with "+(usage.endpoint?.host ?? "") : "Local only · Nothing is sent automatically").font(.headline)
                        row("Connected to a server",report.connected)
                        row("Tried Agents",report.triedAgents)
                        row("Received a tool result",report.agentResult)
                        row("Day 7 return",report.day7)
                        row("Returned on days 7–13",report.week7)
                        row("Day 30 return",report.day30)
                        row("Returned on days 30–36",report.week30)
                        DisclosureGroup(usage.automatic && usage.usesFirebase ? "View Firebase fields" : "View exact report",isExpanded:$preview) {
                            Text(verbatim:usage.preview)
                                .font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                        }
                        if usage.automatic {
                            Text(usage.delivered ? "Up to date" : usage.status).foregroundStyle(.secondary)
                            if !usage.delivered { Button("Retry now") { usage.flush(manual:true) } }
                        }
                        Text("Stopping clears the local report and cancels future uploads. Previously sent or exported copies may remain.").font(.callout)
                        HStack {
                            Button("Save report…") { export(report) }
                            Spacer()
                            Button("Stop & clear",role:.destructive) { usage.stop(); notice = ""; preview = false }
                        }
                    } else {
                        Text("Reporting is off").font(.headline)
                        if !usage.status.isEmpty { Text(usage.status) }
                        if let url = usage.endpoint {
                            if usage.usesFirebase {
                                Text("Share with Shurongo through Firebase. A separate anonymous login stays in Keychain. Google sees your IP address. Reports already sent remain after you stop.").fixedSize(horizontal:false,vertical:true)
                            } else {
                                Text("Automatic sharing sends milestones to "+url.absoluteString+". Like any web service, it can see your IP address.").textSelection(.enabled)
                            }
                            Button("Start & share automatically") { usage.begin(share:true) }
                        }
                        Button("Start local report only") { usage.begin(share:false) }
                        Text("Review the report and save it to share yourself. No background upload.").font(.callout).foregroundStyle(.secondary)
                    }
                    if !notice.isEmpty { Text(notice) }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(.trailing,8).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(24).frame(width:530,height:500)
    }
}
