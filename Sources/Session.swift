import SwiftUI
import WebKit

enum SessionPhase:String {
    case connecting = "Connecting", connected = "Connected", disconnecting = "Disconnecting"
    case disconnected = "Disconnected", failed = "Failed"
    var ended:Bool { self == .failed || self == .disconnected }
    var color:Color {
        switch self {
        case .connected: return Ink.live
        case .failed,.connecting: return Ink.warning
        default: return Ink.quiet
        }
    }
}

private final class TerminalWebView: WKWebView {
    weak var session: Session?
    override func mouseDown(with event: NSEvent) {
        if let session { session.owner?.search.choosePane(session) }
        super.mouseDown(with:event)
    }
    override func keyDown(with event: NSEvent) {
        // While AppKit installs the field editor or moves to a result, never
        // give an outgoing pane a chance to interpret search keys as commands.
        if let session, let search = session.owner?.search, !search.acceptsKeys(session) { return }
        super.keyDown(with:event)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncAttachment()
    }
    func syncAttachment() {
        evaluateJavaScript(window == nil ? "window.terminalAttached?.(false)" : "window.terminalAttached?.(true)")
    }
}

@MainActor final class Session: NSObject, ObservableObject, Identifiable, WKScriptMessageHandler, WKNavigationDelegate {
    let id = UUID()
    let title: String
    let web: WKWebView
    private let shell = Shell()
    private let args: [String]
    private var shellEnvironment:[String:String] = [:]
    let directory: String
    let host: Host?
    private var probe:SystemProbe?
    weak var owner:Tabs?
    @Published private(set) var hasOutput = false
    @Published private(set) var canFollow = false
    private(set) var started = false
    private var login = LoginSignal()
    @Published private(set) var phase = SessionPhase.connecting
    var closed:Bool { phase.ended }
    var label:String { host == nil && phase == .connected ? "Local" : phase.rawValue }
    private var terminalError = false
    private var grid: (cols:Int32,rows:Int32)?

    init(host:Host?, path:String? = nil,studio:Bool? = nil) throws {
        self.host = host
        let useStudio = studio ?? UserDefaults.standard.bool(forKey:"studioShell")
        title = host?.title ?? (useStudio ? "Studio" : "Local")
        if let host {
            var launch = try host.terminalArguments()
            probe = SystemProbe(host)
            launch.insert(contentsOf:probe?.options ?? [],at:1)
            launch.insert(contentsOf:login.options,at:1)
            args = launch
        } else if useStudio {
            guard let resources = Bundle.main.resourceURL else { throw Failure("Missing Studio profile.") }
            let folder = resources.appendingPathComponent("Terminal/Studio")
            guard fm.isReadableFile(atPath:folder.appendingPathComponent(".zshrc").path) else { throw Failure("Missing Studio profile.") }
            let prefs = UserDefaults.standard
            shellEnvironment = ["ZDOTDIR":folder.path,
                                "SHURONGO_PROMPT":prefs.bool(forKey:"compactPrompt") ? "compact" : "studio",
                                "SHURONGO_SUGGEST":prefs.object(forKey:"terminalSuggestions") as? Bool == false ? "off" : "on"]
            args = ["/bin/zsh","-i"]
        } else { args = ["/bin/zsh","-l"] }
        directory = path ?? fm.homeDirectoryForCurrentUser.path
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = TerminalWebView(frame:CGRect(x:0,y:0,width:900,height:600),configuration:config)
        super.init()
        (web as? TerminalWebView)?.session = self
        web.navigationDelegate = self
        web.setValue(false,forKey:"drawsBackground")
        config.userContentController.add(self,name:"pty")
        guard let file = Bundle.main.url(forResource:"index",withExtension:"html",subdirectory:"Terminal") else {
            stop()
            throw Failure("Missing terminal resources.")
        }
        web.loadFileURL(file,allowingReadAccessTo:file.deletingLastPathComponent())
        DispatchQueue.main.asyncAfter(deadline:.now()+12) { [weak self] in
            guard let self,!self.started,!self.closed else { return }
            self.terminalFailed()
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) { terminalFailed() }
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) { terminalFailed() }
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) { terminalFailed() }
    private func terminalFailed() {
        guard !closed else { return }
        terminalError = true
        owner?.search.unavailable(self)
        stop()
    }
    private func receive(_ bytes:Data,ack:@escaping ()->Void) {
        let visible = host == nil ? bytes : login.consume(bytes)
        if login.connected && phase == .connecting {
            phase = .connected
            if let host {
                ConnectionArrangement.record(host.id)
                ActivityLog.shared.record(.ssh,"Connected",host.logTarget,.success)
            }
            probe?.start()
        }
        guard !visible.isEmpty else { ack(); return }
        if !hasOutput { hasOutput = true }
        display(visible,ack:ack)
    }
    private func finish(_ status:Int32) {
        owner?.search.remove(self)
        let pending = login.flush()
        if !pending.isEmpty { display(pending) }
        probe = nil
        let connecting = phase == .connecting
        let requested = phase == .disconnecting
        phase = terminalError || (!requested && (status != 0 || phase == .connecting)) ? .failed : .disconnected
        if let host {
            if phase == .failed {
                let action:String
                if terminalError { action = "Terminal failed" }
                else if connecting { action = "Connection failed" }
                else if status < 0 { action = "Session ended unexpectedly" }
                else if status & 0x7f != 0 { action = "Session ended by signal \(status & 0x7f)" }
                else { action = "Session ended with status \(status >> 8)" }
                ActivityLog.shared.record(.ssh,action,host.logTarget,.failed)
            } else {
                ActivityLog.shared.record(.ssh,requested ? "Disconnected" : "Session ended",host.logTarget,requested ? .stopped : .success)
            }
        }
        web.configuration.userContentController.removeScriptMessageHandler(forName:"pty")
        if !requested && phase == .disconnected { owner?.close(self); return }
        display(Data((phase == .failed ? "\r\n[Connection ended with an error. Check the message above.]\r\n" : "\r\n[Session ended]\r\n").utf8))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
        decisionHandler(action.request.url?.isFileURL == true && action.navigationType == .other ? .allow : .cancel)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !closed, phase != .disconnecting, message.frameInfo.isMainFrame, let body = message.body as? [String:Any] else { return }
        if let packet = body["search"] as? [String:Any] { owner?.search.receive(packet,from:self); return }
        if let valid = body["canFollow"] as? Bool { canFollow = valid; return }
        if body["focused"] as? Bool == true { owner?.search.didFocus(self); return }
        if let input = body["input"] as? String { shell.send(input); return }
        guard let cols = body["cols"] as? Int32, let rows = body["rows"] as? Int32,
              (3...4096).contains(cols), (2...4096).contains(rows) else { return }
        if started {
            guard web.window != nil, web.bounds.width > 0, web.bounds.height > 0,
                  grid?.cols != cols || grid?.rows != rows else { return }
            grid = (cols,rows)
            shell.resize(cols,rows)
            return
        }
        guard body["ready"] as? Bool == true else { return }
        grid = (cols,rows)
        started = true
        (web as? TerminalWebView)?.syncAttachment()
        owner?.search.ready(self)
        NotificationCenter.default.addObserver(self,selector:#selector(applyAppearance),name:.terminalSettingsChanged,object:nil)
        applyAppearance()
        // A newly mounted view may have become first responder before xterm
        // installed its input field. Only activate the intended visible pane.
        if let search = owner?.search, search.shouldFocus(self) { search.focus(self) }
        do {
            try shell.start(args:args,directory:directory,cols:cols,rows:rows,environment:shellEnvironment,deliver:{ [weak self] data,ack in
                guard let self else { ack(); return }
                self.receive(data,ack:ack)
            },ended:{ [weak self] status in self?.finish(status) })
            if host == nil { phase = .connected }
        } catch { display(Data(error.localizedDescription.utf8)); finish(-1) }
    }
    func insert(_ text:String) {
        guard !closed, started, Snippet.allowed(text) else { return }
        web.window?.makeFirstResponder(web)
        web.callAsyncJavaScript("window.activate(); window.insertSnippet(command)",arguments:["command":text],in:nil,in:.page)
    }
    @objc func applyAppearance() {
        guard started else { return }
        let prefs = UserDefaults.standard
        let size = prefs.integer(forKey:"terminalSize")
        let preference = prefs.string(forKey:"terminalTheme") ?? "Workspace"
        let theme = preference == "Workspace" ? Appearance.shared.theme.rawValue : preference
        let options:[String:Any] = [
            "theme":theme, "size":size == 0 ? 16 : size,
            "font":prefs.string(forKey:"terminalFont") ?? "Automatic",
            "height":prefs.object(forKey:"terminalHeight") as? Double ?? 1.25,
            "cursor":prefs.string(forKey:"terminalCursor") ?? "block",
            "blink":prefs.object(forKey:"terminalBlink") as? Bool ?? true,
            "lines":prefs.object(forKey:"terminalLines") as? Int ?? 5000
        ]
        web.callAsyncJavaScript("window.appearance(options)",arguments:["options":options],in:nil,in:.page)
    }
    func display(_ data:Data,ack:@escaping ()->Void = {}) {
        web.callAsyncJavaScript("return window.display(bytes)",arguments:["bytes":data.base64EncodedString()],in:nil,in:.page) { _ in ack() }
    }
    func stop() {
        guard !closed, phase != .disconnecting else { return }
        owner?.search.remove(self)
        phase = .disconnecting
        if started { shell.stop() } else { finish(0) }
    }
}

struct TerminalView: NSViewRepresentable {
    let session: Session
    func makeNSView(context:Context) -> WKWebView {
        let web = session.web
        DispatchQueue.main.async {
            guard let search = session.owner?.search, search.shouldFocus(session) else { return }
            search.focus(session)
        }
        return web
    }
    func updateNSView(_ view:WKWebView,context:Context) {}
}

@MainActor final class Tabs: ObservableObject {
    let sharing = ShareCenter()
    let left = Browser(fm.homeDirectoryForCurrentUser.path)
    let right = Browser(fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads").path)
    @Published var palette = false
    @Published var selected = "Connections" {
        didSet {
            if let id = UUID(uuidString:selected), let other = pairs[id] {
                splitLead[id] = id
                splitLead[other] = id
            }
        }
    }
    @Published var unlock:S3UnlockRequest?
    @Published var hostSearch = ""
    @Published var hostGroup:String?
    @Published var hostService = "All"
    @Published var favoritesOnly = false
    @Published var railVisible = true
    @Published var stacked = false
    @Published var searching = false
    let workspaceID = UUID()
    weak var window:NSWindow?
    @Published var revealTunnel:UUID?
    func showTunnel(_ id:UUID) {
        selected = "Port forwarding"
        revealTunnel = id
    }
    func startTunnel(_ tunnel:Tunnel) {
        TunnelManager.shared.start(tunnel,owner:workspaceID)
    }
    lazy var search = SessionSearch(self)
    @Published var sessions: [Session] = [] {
        didSet { search.sessionsChanged() }
    }
    @Published var issue: String?
    @Published var pairs: [UUID:UUID] = [:]
    private var splitLead: [UUID:UUID] = [:]
    func reveal(_ source: Session) {
        selected = (splitLead[source.id] ?? source.id).uuidString
    }
    @Published var recent: [Recent] = []
    func separate(_ session:Session) {
        if let other = pairs.removeValue(forKey:session.id) {
            pairs.removeValue(forKey:other)
            splitLead.removeValue(forKey:session.id)
            splitLead.removeValue(forKey:other)
        }
    }
    func pair(_ first:Session,_ second:Session) {
        separate(first); separate(second)
        pairs[first.id] = second.id
        pairs[second.id] = first.id
        let lead = selected == second.id.uuidString ? second.id : first.id
        splitLead[first.id] = lead
        splitLead[second.id] = lead
    }
    func partner(_ session:Session) -> Session? {
        sessions.first { $0.id == pairs[session.id] }
    }
    func record(_ session:Session) {
        recent.insert(Recent(host:session.host,path:session.directory),at:0)
        recent = Array(recent.prefix(30))
    }
    func browse(_ host:Host,in pane:Browser? = nil) {
        do {
            let browser = pane ?? right
            if browser.location.fileLink?.host != host || !browser.ready {
                try browser.browse(host,usageID:host.id)
            }
            selected = "Files"
        } catch {
            ActivityLog.shared.record(.files,"Couldn’t start SFTP",host.logTarget,.failed)
            issue = error.localizedDescription
        }
    }
    func connect(_ host:Host) {
        let matches = sessions.filter { $0.host?.id == host.id }
        if let active = matches.last(where:{ !$0.closed }) { selected = active.id.uuidString }
        else if let old = matches.last { restart(old,focus:true) }
        else { open(host) }
    }
    func restart(_ old:Session,focus:Bool = false) {
        guard old.closed, let index = sessions.firstIndex(where: { $0.id == old.id }) else { return }
        do {
            let saved = (try? JSONDecoder().decode([Host].self,from:UserDefaults.standard.data(forKey:"savedHosts.v1") ?? Data())) ?? []
            let latest = saved.first { $0.id == old.host?.id } ?? old.host
            if let latest { ActivityLog.shared.record(.ssh,"Reconnecting",latest.logTarget) }
            let new = try Session(host:latest,path:old.directory)
            let sibling = partner(old)
            separate(old)
            old.stop()
            new.owner = self
            sessions[index] = new
            if let sibling { pair(new,sibling) }
            if focus || selected == old.id.uuidString { selected = new.id.uuidString }
            record(new)
        } catch {
            if let host = old.host { ActivityLog.shared.record(.ssh,"Reconnect failed",host.logTarget,.failed) }
            issue = error.localizedDescription
        }
    }
    func open(_ host:Host? = nil,path:String? = nil, beside:Session? = nil,studio:Bool? = nil) {
        do {
            if let host { ActivityLog.shared.record(.ssh,"Connecting",host.logTarget) }
            let session = try Session(host:host,path:path,studio:studio)
            session.owner = self
            sessions.append(session)
            record(session)
            if let beside { pair(beside,session) }
            else { selected = session.id.uuidString }
        } catch {
            if let host { ActivityLog.shared.record(.ssh,"Connection failed",host.logTarget,.failed) }
            issue = error.localizedDescription
        }
    }
    func close(_ session:Session) {
        let other = partner(session)
        separate(session)
        session.stop()
        sessions.removeAll { $0.id == session.id }
        if selected == session.id.uuidString { selected = other?.id.uuidString ?? sessions.last?.id.uuidString ?? "Connections" }
    }
}

// Use a second channel on this login. A missing socket must never cause a second network login.
private final class SystemProbe {
    private let directory:URL
    private var socket:String { directory.appendingPathComponent("s").path }
    private let shell = Shell()
    private var output = Data()
    private let host:Host
    init?(_ host:Host) {
        guard host.detectOS != false,host.system == nil,
              Host.saved().contains(where: { $0.id == host.id && $0.endpointID == host.endpointID && $0.system == nil && $0.detectOS != false }) else { return nil }
        self.host = host
        directory = URL(fileURLWithPath:"/tmp").appendingPathComponent("shurongo-"+UUID().uuidString)
        do { try fm.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
        catch { return nil }
    }
    var options:[String] { ["-S",socket,"-oControlMaster=yes","-oControlPersist=no"] }
    func start() {
        let command = "uname -s && grep '^ID=' /etc/os-release || ver"
        let args = ["/usr/bin/ssh","-F","/dev/null","-S",socket,"-nT","-oBatchMode=yes","-oProxyCommand=/usr/bin/false",host.address,command]
        try? shell.start(args:args,directory:directory.path,cols:80,rows:24,output:{ [weak self] bytes in
            guard let self else { return }
            if output.count + bytes.count <= 8192 { output.append(bytes) } else { shell.stop() }
        },ended:{ [weak self] _ in
            guard let self,let system = HostOS.parse(String(decoding:output,as:UTF8.self)) else { return }
            host.remember(system)
        })
        DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak self] in self?.shell.stop() }
    }
    deinit { shell.stop(); try? fm.removeItem(at:directory) }
}
