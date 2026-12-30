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

private struct PasteReview:View {
    let preview:String
    @State private var revealed = false
    var body:some View {
        Group {
            if revealed {
                ScrollView {
                    Text(verbatim:preview).font(.system(.body,design:.monospaced))
                        .frame(maxWidth:.infinity,alignment:.leading)
                }.padding(8).background(.quaternary,in:RoundedRectangle(cornerRadius:6))
            } else {
                Button("Review pasted text") { revealed = true }
            }
        }.frame(width:340,height:112)
    }
}

private final class TerminalWebView: WKWebView {
    weak var session: Session?
    override func mouseDown(with event: NSEvent) {
        if let session { session.owner?.search.choosePane(session); session.claimViewport() }
        super.mouseDown(with:event)
    }
    override func keyDown(with event: NSEvent) {
        // While AppKit installs the field editor or moves to a result, never
        // give an outgoing pane a chance to interpret search keys as commands.
        guard let session,session.owner?.browsingTerminals == false,session.owner?.search.acceptsKeys(session) == true else { return }
        session.claimViewport()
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
    // A restored pane has no renderer, JS bridge, PTY or login until explicitly opened.
    private(set) lazy var web:WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        // Detached terminals still drain PTY output. Suspending xterm would
        // exhaust the delivery credits and eventually block the remote job.
        config.preferences.inactiveSchedulingPolicy = .none
        let view = TerminalWebView(frame:CGRect(x:0,y:0,width:900,height:600),configuration:config)
        view.session = self
        return view
    }()
    #if canImport(SwiftTerm)
    private(set) var native:NativeStudio?
    #endif
    var surface:NSView {
        #if canImport(SwiftTerm)
        if let native { return native }
        #endif
        return web
    }
    func preserveViewport() {
        guard !usesNative else { return }
        web.evaluateJavaScript("window.preserveViewport?.()")
    }
    var usesNative:Bool {
        #if canImport(SwiftTerm)
        return native != nil
        #else
        return false
        #endif
    }
    func nativeScrolled(_ away:Bool) { if readingHistory != away { readingHistory = away } }
    func nativeSelection(_ text:String?) { canFollow = text?.isEmpty == false }
    let dormant:ProjectTerminal?
    // The saved slot outlives the process. Extra tabs in this workspace have no slot.
    var projectPane:ProjectTerminal?
    let studio:Bool
    var layout:ProjectTerminal {
        if let dormant { return dormant }
        if let host {
            var link = ProjectLink.ssh(host)
            link.fileStart = fileStart
            return .ssh(link)
        }
        return .local(path:directory,studio:studio)
    }
    @Published private(set) var reportedFolder:String?
    // Volatile display hints never change search identity, saved targets or
    // the working directory used for a project launch.
    @Published private(set) var shellFolder:String?
    @Published private(set) var shellBranch:String?
    @Published private(set) var displayedJob:TerminalJob?
    private var commandGeneration = 0
    private var physicalHome:String?
    var displayFolder:String? {
        guard dormant == nil else { return nil }
        if host != nil { return reportedFolder?.safeDisplay }
        let folder = block?.directory ?? shellFolder ?? directory
        // libproc reports physical paths. The home may be a symlink, and
        // NSString can use a different home for a launched app.
        if let home = physicalHome {
            if folder == home { return "~" }
            if folder.hasPrefix(home+"/") { return "~"+String(folder.dropFirst(home.count)).safeDisplay }
        }
        return (folder as NSString).abbreviatingWithTildeInPath.safeDisplay
    }
    var processLabel:String {
        if let host { return host.title.safeDisplay }
        if let block { return block.state == "idle" ? block.name : block.activity }
        return displayedJob?.name ?? (studio ? "Studio" : "zsh")
    }

    // Owned by the mounted tab. Avoid a process list or a shell hook, and do
    // not poll hidden workspaces. Keep short-lived commands from flashing.
    func followShell() async {
        guard block == nil,host == nil, dormant == nil, phase == .connected else { return }
        if physicalHome == nil {
            physicalHome = await Task.detached(priority:.utility) {
                let path = FileManager.default.homeDirectoryForCurrentUser.path
                guard let resolved = realpath(path,nil) else { return path }
                defer { free(resolved) }
                return String(cString:resolved)
            }.value
        }
        var lastJob:TerminalJob?
        var lastCommand = -1
        var nextGitCheck = Date.distantPast
        while !Task.isCancelled && phase == .connected {
            let current = localForegroundJob
            if (current == nil || current == lastJob) && displayedJob != current { displayedJob = current }
            lastJob = current
            let folder = await shell.currentDirectory()
            guard !Task.isCancelled,phase == .connected else { return }
            let changed = shellFolder != folder
            if changed {
                shellFolder = folder
                if shellBranch != nil { shellBranch = nil }
                #if canImport(SwiftTerm)
                native?.invalidateLocalLinkResolution()
                #endif
            }
            let selected = owner?.search.selectedPane === self
            if let folder, selected, changed || lastCommand != commandGeneration || Date() >= nextGitCheck {
                lastCommand = commandGeneration
                nextGitCheck = Date().addingTimeInterval(5)
                let branch = await Task.detached(priority:.utility) { TerminalBranch.read(folder) }.value
                guard !Task.isCancelled,phase == .connected else { return }
                if shellBranch != branch { shellBranch = branch }
            }
            let delay = current != displayedJob ? 115 : (selected ? 240 : 750)
            do { try await Task.sleep(for:.milliseconds(delay),tolerance:.milliseconds(40)) }
            catch { return }
        }
    }
    private var awaitingPaste = false
    #if TESTING
    var hasPendingPasteReview:Bool { awaitingPaste }
    #endif
    private(set) var fileStart:String?
    private(set) var lastLoginFolder:String?
    private(set) var savedAtLogin = false
    @Published private(set) var block:TerminalBlock?
    private var attachment:TerminalAttachment?
    private let shell = Shell()
    func localLinkDirectory() async -> String? {
        guard host == nil,block == nil,studio,phase == .connected else { return nil }
        return await shell.currentDirectory()
    }
    private(set) var lostConnection = false
    static func lostSSH(_ status:Int32,connected:Bool,requested:Bool,rendererFailed:Bool) -> Bool {
        connected && !requested && !rendererFailed && status == (255 << 8)
    }
    func claimViewport() {
        guard let attachment,let grid,surface.window?.isKeyWindow == true,
              owner?.search.acceptsKeys(self) == true else { return }
        attachment.resize(grid.cols,grid.rows,focus:true)
    }
    @objc private func windowFocused(_ note:Notification) {
        if note.object as? NSWindow === surface.window { claimViewport() }
    }
    private func writeTerminal(_ text:String,reply:Bool = false) {
        if let attachment {
            attachment.write(reply ? .reply : .input,Data(text.utf8))
        } else { shell.send(text) }
    }
    var localForegroundJob:TerminalJob? {
        guard host == nil, dormant == nil, phase == .connected else { return nil }
        return shell.foregroundJob
    }
    private let args: [String]
    private var shellEnvironment:[String:String] = [:]
    let directory: String
    let host: Host?
    private var probe:SystemProbe?
    weak var owner:Tabs?
    var returnTab:TerminalWindow?
    @Published private(set) var hasOutput = false
    @Published private(set) var canFollow = false
    @Published private(set) var readingHistory = false
    @Published var recall = CommandRecall()
    @Published private(set) var zoom = 0
    private var defaultSize:Int {
        let size = UserDefaults.standard.integer(forKey:"terminalSize")
        return size == 0 ? 16 : size
    }
    var fontSize:Int { min(32,max(10,defaultSize + zoom)) }
    func zoomText(_ delta:Int) {
        guard dormant == nil else { return }
        let before = fontSize
        if delta == 0 { zoom = 0 }
        else { zoom = min(32,max(10,before+delta)) - defaultSize }
        if before != fontSize { applyAppearance() }
    }
    func showLatest() {
        guard started,let owner,owner.search.selectedPane === self else { return }

        #if canImport(SwiftTerm)
        if let native { native.scroll(toPosition:1);return }
        #endif
        web.evaluateJavaScript("window.jumpToLatest?.()")
    }
    private(set) var started = false
    private var login = LoginSignal()
    @Published private(set) var phase = SessionPhase.connecting {
        didSet { if owner?.projectID != nil || owner?.palette == true { owner?.objectWillChange.send() } }
    }
    var closed:Bool { phase.ended }
    var label:String {
        if lostConnection { return "SSH interrupted" }
        return host == nil && phase == .connected ? "Local" : phase.rawValue
    }
    private var terminalError = false
    private var grid: (cols:Int32,rows:Int32)?

    init(restoring pane:ProjectTerminal) {
        dormant = pane
        title = pane.title
        host = nil
        args = []
        if case .local(let path,let profile) = pane {
            directory = path
            studio = profile
        } else {
            directory = ""
            studio = false
        }
        super.init()
        phase = .disconnected
    }

    init(host:Host?, path:String? = nil,studio:Bool? = nil,fromFile:String? = nil,resumeFolder:String? = nil,block:TerminalBlock? = nil) throws {
        self.block = block
        self.host = host
        fileStart = fromFile
        let useStudio = studio ?? UserDefaults.standard.bool(forKey:"studioShell")
        dormant = nil
        self.studio = host == nil && useStudio
        title = block?.name ?? host?.title ?? (useStudio ? "Studio" : "Local")
        if let host {
            savedAtLogin = Host.saved().contains { $0.id == host.id }
            var loginHost = host
            if let resumeFolder { loginHost.terminalFolder = try Host.startingFolder(resumeFolder) }
            var launch = try loginHost.terminalArguments(fromFile:fromFile == nil ? nil : resumeFolder ?? fromFile)
            if resumeFolder != nil { launch.insert("-oStrictHostKeyChecking=yes",at:1) }
            probe = SystemProbe(host)
            launch.insert(contentsOf:probe?.options ?? [],at:1)
            launch.insert(contentsOf:login.options,at:1)
            args = launch
        } else if useStudio && !UserDefaults.standard.bool(forKey:"studioPersonalProfile") {
            guard let resources = Bundle.main.resourceURL else { throw Failure("Missing Studio profile.") }
            let folder = resources.appendingPathComponent("Terminal/Studio")
            guard fm.isReadableFile(atPath:folder.appendingPathComponent(".zshrc").path) else { throw Failure("Missing Studio profile.") }
            let prefs = UserDefaults.standard
            shellEnvironment = ["ZDOTDIR":folder.path,
                                "SHURONGO_PROMPT":prefs.object(forKey:"compactPrompt") as? Bool != false ? "compact" : "studio",
                                "SHURONGO_SUGGEST":TerminalRequest.hintMode(
                                    enabled:prefs.object(forKey:"terminalSuggestions") as? Bool,
                                    recent:prefs.bool(forKey:"studioRecentHints"))]
            args = ["/bin/zsh","-i"]
        } else { args = ["/bin/zsh","-l"] }
        directory = path ?? fm.homeDirectoryForCurrentUser.path
        super.init()

        #if canImport(SwiftTerm)
        if self.studio {
            native = NativeStudio.make(for:self)
            DispatchQueue.main.async { [weak self] in self?.native?.start() }
            return
        }
        #endif
        web.navigationDelegate = self
        web.setValue(false,forKey:"drawsBackground")
        web.configuration.userContentController.add(self,name:"pty")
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
                Usage.shared.observe(.sshAuthenticated)
            }
            probe?.start()
        }
        guard !visible.isEmpty else { ack(); return }
        if !hasOutput { hasOutput = true }
        display(visible,ack:ack)
    }
    private func finish(_ status:Int32) {
        attachment?.detach()
        attachment = nil
        NotificationCenter.default.removeObserver(self,name:NSWindow.didBecomeKeyNotification,object:nil)
        displayedJob = nil
        shellBranch = nil
        recall = CommandRecall()
        if owner?.draftTarget == id { owner?.draftTarget = nil }
        owner?.search.remove(self)
        let pending = login.flush()
        if !pending.isEmpty { display(pending) }
        probe = nil
        let connecting = phase == .connecting
        let requested = phase == .disconnecting
        lostConnection = host != nil && Self.lostSSH(status,connected:phase == .connected,
            requested:requested,rendererFailed:terminalError)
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
        if !usesNative { web.configuration.userContentController.removeScriptMessageHandler(forName:"pty") }
        if !requested && phase == .disconnected { owner?.close(self); return }
        if lostConnection {
            display(Data("\r\n[SSH exited with status 255. Reconnect to start a fresh shell. No commands will be replayed.]\r\n".utf8))
            return
        }
        display(Data((phase == .failed ? "\r\n[Connection ended with an error. Check the message above.]\r\n" : "\r\n[Session ended]\r\n").utf8))
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy)->Void) {
        decisionHandler(action.request.url?.isFileURL == true && action.navigationType == .other ? .allow : .cancel)
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard !closed, phase != .disconnecting, message.frameInfo.isMainFrame, let body = message.body as? [String:Any] else { return }
        if let packet = body["search"] as? [String:Any] { owner?.search.receive(packet,from:self); return }
        if let reading = body["history"] as? Bool { readingHistory = reading; return }
        if let valid = body["canFollow"] as? Bool { canFollow = valid; return }
        if body["focused"] as? Bool == true { owner?.search.didFocus(self); claimViewport(); return }
        if let directory = body["directory"] as? String {
            guard let host else { return }
            let reported = host.reportedDirectory(directory)
            if reported != reportedFolder { reportedFolder = reported }
            if phase == .connected,let path = reportedFolder,path.safeDisplay == path { lastLoginFolder = path }
            return
        }
        if let input = body["input"] as? String {
            receiveInput(input,paste:body["paste"] as? Bool == true,reply:body["reply"] as? Bool == true,
                         bracketed:body["bracketed"] as? Bool == true,unsafe:body["unsafePaste"] as? Bool == true)
            return
        }
        guard let cols = body["cols"] as? Int32, let rows = body["rows"] as? Int32,
              (3...4096).contains(cols), (2...4096).contains(rows) else { return }
        terminalSize(cols,rows,ready:body["ready"] as? Bool == true)
    }
    func terminalSize(_ cols:Int32,_ rows:Int32,ready:Bool) {
        guard !closed,phase != .disconnecting,(3...4096).contains(cols),(2...4096).contains(rows) else { return }
        if started {
            guard surface.window != nil, surface.bounds.width > 0, surface.bounds.height > 0,
                  grid?.cols != cols || grid?.rows != rows else { return }
            grid = (cols,rows)
            if let attachment { attachment.resize(cols,rows,focus:false) }
            else { shell.resize(cols,rows) }
            return
        }
        guard ready else { return }
        grid = (cols,rows)
        started = true
        if !usesNative { (web as? TerminalWebView)?.syncAttachment() }
        owner?.search.ready(self)
        NotificationCenter.default.addObserver(self,selector:#selector(applyAppearance),name:.terminalSettingsChanged,object:nil)
        applyAppearance()
        // A newly mounted view may have become first responder before xterm
        // installed its input field. Only activate the intended visible pane.
        if let search = owner?.search, search.shouldFocus(self) { search.focus(self) }
        if let block {
            let link = TerminalAttachment()
            attachment = link
            NotificationCenter.default.addObserver(self,selector:#selector(windowFocused(_:)),name:NSWindow.didBecomeKeyNotification,object:nil)
            link.connect(block.id,ready:{ [weak self] info in
                guard let self else { return }
                self.block = info
                self.shellFolder = info.directory
                if self.phase == .connecting { self.phase = .connected; self.claimViewport() }
            },display:{ [weak self] bytes,replay,ack in
                guard let self else { ack(); return }
                if !self.hasOutput { self.hasOutput = true }
                if replay {
                    #if canImport(SwiftTerm)
                    if let native=self.native { native.render(bytes,replay:true);ack();return }
                    #endif
                    self.web.callAsyncJavaScript("return window.replayHistory(bytes)",arguments:["bytes":bytes.base64EncodedString()],in:nil,in:.page) { _ in ack() }
                } else { self.display(bytes,ack:ack) }
            },ended:{ [weak self] status in
                guard let self else { return }
                if status >= 0 { Tabs.remember(block.id,attached:false) }
                self.finish(status)
            })
            return
        }
        do {
            try shell.start(args:args,directory:directory,cols:cols,rows:rows,environment:shellEnvironment,deliver:{ [weak self] data,ack in
                guard let self else { ack(); return }
                self.receive(data,ack:ack)
            },ended:{ [weak self] status in self?.finish(status) })
            if host == nil { phase = .connected }
        } catch { display(Data(error.localizedDescription.utf8)); finish(-1) }
    }
    static func needsConfirmation(_ input:String,paste:Bool,environment:SessionEnvironment?,defaults:UserDefaults = .standard) -> Bool {
        guard environment == .production,defaults.object(forKey:SessionEnvironment.pasteKey) as? Bool != false else { return false }
        if !paste && ["\r","\n","\u{1b}\r"].contains(input) { return false }
        return input.rangeOfCharacter(from:.newlines) != nil
    }
    static func pastePreview(_ input:String) -> String {
        // Bound rendering cost, show line endings, and escape invisible formatting.
        let prefix = input.unicodeScalars.prefix(1024)
        var result = ""
        for scalar in prefix {
            switch scalar {
            case "\r","\n": result += "↵\n"
            case "\t": result += "⇥"
            default:
                if CharacterSet.controlCharacters.contains(scalar) || scalar.properties.generalCategory == .format {
                    result += scalar.escaped(asASCII:true)
                } else { result.unicodeScalars.append(scalar) }
            }
        }
        if prefix.endIndex != input.endIndex { result += "\n… Preview truncated" }
        return result
    }
    static func cleanPaste(_ text:String) -> String {
        String(text.unicodeScalars.filter {
            switch $0.value {
            case 9,10,13: return true
            case 0...31,127...159,0x061c,0x200e...0x200f,0x202a...0x202e,0x2066...0x2069: return false
            default: return true
            }
        })
    }
    func receiveInput(_ raw:String,paste:Bool,reply:Bool,bracketed:Bool,unsafe:Bool) {
        guard !closed,!awaitingPaste else { return }
        // A WebKit message can arrive after a tab, project or split changed.
        // Terminal status replies still belong to the PTY that requested them.
        if !reply || paste {
            guard owner?.browsingTerminals == false, owner?.draftTarget == nil, owner?.search.acceptsKeys(self) == true,surface.window?.isKeyWindow == true else { return }
        }
        let payload = paste ? Self.cleanPaste(raw) : raw
        let filtered = paste && (unsafe || payload.utf8.count != raw.utf8.count)
        guard !payload.isEmpty else { return }
        let input = paste && bracketed ? "\u{1b}[200~"+payload+"\u{1b}[201~" : payload
        if payload.rangeOfCharacter(from:.newlines) != nil {
            commandGeneration &+= 1
            if reportedFolder != nil { reportedFolder = nil }
        }
        let multiline = usesNative && paste && payload.rangeOfCharacter(from:.newlines) != nil
        guard filtered || multiline || Self.needsConfirmation(payload,paste:paste,environment:host?.environment) else {
            writeTerminal(input,reply:reply)
            return
        }
        guard let window = surface.window,window.isKeyWindow,window.attachedSheet == nil,
              owner?.search.shouldFocus(self) == true else { return }
        awaitingPaste = true
        let state = phase
        let alert = NSAlert()
        alert.messageText = filtered ? "Paste after removing control characters?" : (usesNative ? "Paste multiple lines into Studio?" : "Paste multiple lines into production?")
        let truncated = payload.unicodeScalars.prefix(1025).count > 1024
        let destination = host?.projectAddress ?? "this local terminal"
        alert.informativeText = "Commands may run immediately on "+destination+"." +
            (truncated ? "\nOnly the first 1,024 characters are shown. Cancel to review the full text." : "")
        let review = NSHostingView(rootView:PasteReview(preview:Self.pastePreview(payload)))
        review.frame.size = review.fittingSize
        alert.accessoryView = review
        alert.addButton(withTitle:"Cancel").keyEquivalent = "\u{1b}"
        alert.addButton(withTitle:"Paste")
        alert.beginSheetModal(for:window) { [weak self,weak window] response in
            guard let self else { return }
            self.awaitingPaste = false
            guard response == .alertSecondButtonReturn,let window,self.surface.window === window,
                  !self.closed,self.phase == state,self.owner?.search.shouldFocus(self) == true else { return }
            self.writeTerminal(input)
        }
    }
    func insert(_ text:String) -> Bool {
        guard phase == .connected, started, !awaitingPaste, owner?.search.acceptsKeys(self) == true,
              Snippet.allowed(text), let window=surface.window, window.isKeyWindow,
              window.attachedSheet == nil, window.makeFirstResponder(surface) else { return false }

        #if canImport(SwiftTerm)
        if let native {
            guard owner?.browsingTerminals == false,owner?.draftTarget == nil || owner?.draftTarget == id,
                  Self.cleanPaste(text) == text, text.rangeOfCharacter(from:.newlines) == nil else { return false }
            // An explicit single-line insertion can originate inside Compose.
            let wrapped = native.usesBracketedPaste
            writeTerminal(wrapped ? "\u{1b}[200~"+text+"\u{1b}[201~" : text)
            return true
        }
        #endif
        web.callAsyncJavaScript("window.activate(); window.insertSnippet(command)",arguments:["command":text],in:nil,in:.page)
        return true
    }
    @objc func applyAppearance() {
        guard started else { return }
        let prefs = UserDefaults.standard
        let preference = prefs.string(forKey:"terminalTheme") ?? "Workspace"
        let theme = preference == "Workspace" ? Appearance.shared.theme.rawValue : preference

        #if canImport(SwiftTerm)
        if let native { native.configure(theme,size:fontSize,defaults:prefs);return }
        #endif
        let options:[String:Any] = [
            "theme":theme, "size":fontSize,
            "font":prefs.string(forKey:"terminalFont") ?? "Automatic",
            "height":prefs.object(forKey:"terminalHeight") as? Double ?? 1.25,
            "cursor":prefs.string(forKey:"terminalCursor") ?? "block",
            "blink":prefs.object(forKey:"terminalBlink") as? Bool ?? true,
            "lines":prefs.object(forKey:"terminalLines") as? Int ?? 5000
        ]
        web.callAsyncJavaScript("window.appearance(options)",arguments:["options":options],in:nil,in:.page)
    }
    func display(_ data:Data,ack:@escaping ()->Void = {}) {

        #if canImport(SwiftTerm)
        if let native { native.render(data);ack();return }
        #endif
        web.callAsyncJavaScript("return window.display(bytes)",arguments:["bytes":data.base64EncodedString()],in:nil,in:.page) { _ in ack() }
    }
    func stop() {
        guard !closed, phase != .disconnecting else { return }
        owner?.search.remove(self)
        phase = .disconnecting
        if started && block == nil { shell.stop() } else { finish(0) }
    }
}

struct TerminalView: NSViewRepresentable {
    let session: Session
    func makeNSView(context:Context) -> TerminalMount {
        TerminalMount(session:session,search:session.owner?.search)
    }
    func updateNSView(_ view:TerminalMount,context:Context) {}
}

@MainActor final class FileTab:Identifiable {
    let id = UUID()
    let left = Browser(fm.homeDirectoryForCurrentUser.path)
    let right:Browser = {
        let home = fm.homeDirectoryForCurrentUser
        let downloads = home.appendingPathComponent("Downloads")
        var directory:ObjCBool = false
        let exists = fm.fileExists(atPath:downloads.path,isDirectory:&directory)
        return Browser(exists && directory.boolValue ? downloads.path : home.path)
    }()
    func pane(_ side:ProjectFolder.Side) -> Browser { side == .left ? left : right }
}

@MainActor final class Tabs: ObservableObject {
    let sharing = ShareCenter()
    let transfers = Transfers()
    weak var switcher:ProjectSwitcher?
    var isForeground = true
    var detachedWindow = false
    var beforeLibrary:String?
    @Published private(set) var fileTabs:[FileTab]
    @Published private(set) var currentFileTab:FileTab
    var left:Browser { currentFileTab.left }
    var right:Browser { currentFileTab.right }
    var filePanes:[Browser] { fileTabs.flatMap { [$0.left,$0.right] } }

    @discardableResult func newFileTab(_ pending:FileTab? = nil) -> FileTab {
        let tab = pending ?? FileTab()
        fileTabs.append(tab)
        selectFileTab(tab)
        return tab
    }
    func showFiles(opening tab:FileTab?) {
        if let tab { newFileTab(tab) }
        else { selected = "Files" }
    }
    func selectFileTab(_ tab:FileTab) {
        guard fileTabs.contains(where:{ $0 === tab }) else { return }
        currentFileTab = tab
        // Transfer direction follows the selection in this pair of panes.
        transfers.rightward = right.selection.isEmpty
        selected = "Files"
    }
    func closeFileTab(_ tab:FileTab) {
        guard let i = fileTabs.firstIndex(where:{ $0 === tab }),fileTabs.count > 1 else { return }
        fileTabs.remove(at:i)
        if currentFileTab === tab { selectFileTab(fileTabs[min(i,fileTabs.count-1)]) }
        tab.left.endWorkspace()
        tab.right.endWorkspace()
    }
    #if OLONGHON_WORKSPACE
    @Published var showMCPSettings = false
    var agentLogProject: UUID?
    var agentLogRun: UUID?
    func openAgentLog(run: UUID? = nil) {
        agentLogProject = projectID
        agentLogRun = run
        selected = "Activity log"
    }
    #endif
    @Published var palette = false
    var showSnippets = false
    private var pendingSnippet: (SnippetTarget,String)?

    func stageSnippet(_ text:String, for target:SnippetTarget) -> Bool {
        guard palette, pendingSnippet == nil, Snippet.allowed(text),
              let session=target.resolve(in:self) else { return false }
        selectTerminal(session)
        guard search.selectedPane === session else { return false }
        pendingSnippet = (target,text)
        palette = false
        return true
    }

    func finishPalette() {
        showSnippets = false
        guard let (target,text)=pendingSnippet else { return }
        pendingSnippet = nil
        // When switching tabs the terminal may mount after the sheet closes.
        // Wait only for its view. Never wait for a login or follow a replacement.
        Task { @MainActor [weak self] in
            guard let self else { return }
            for _ in 0..<40 {
                guard !palette, let session=target.resolve(in:self),
                      search.selectedPane === session, search.acceptsKeys(session) else { break }
                if let window=session.surface.window, window.attachedSheet == nil, window.isKeyWindow {
                    if session.insert(text) { return }
                    break
                }
                try? await Task.sleep(for:.milliseconds(25))
            }
            issue = "The reviewed terminal is no longer ready. Reopen the snippet to try again."
        }
    }
    // The order is also the Command-1 through Command-7 shortcut mapping.
    static let destinations = ["Connections","Keychain","Port forwarding","Files","Activity log","Share","Account"]
    @Published var selected = "Connections" {
        didSet {
            #if OLONGHON_WORKSPACE
            if selected != "Activity log" { agentLogProject = nil; agentLogRun = nil }
            #endif
            if selected != oldValue {
                if draftTarget != nil { draftTarget = nil }
                if expandedPane { expandedPane = false }
                if searching { searching = false }
            }
            if selected == "Projects",oldValue != "Projects" { beforeLibrary = oldValue }
            if let id = UUID(uuidString:selected) { lastTerminal = id }
            if let id = UUID(uuidString:selected), let other = pairs[id] {
                splitLead[id] = id
                splitLead[other] = id
            }
        }
    }
    @Published var unlock:S3UnlockRequest?
    @Published var browsingTerminals = false
    @Published var closingTerminal:Session?
    @Published var addingSSH = false
    @Published var hostSearch = ""
    @Published var hostGroup:String?
    @Published var hostService = "All"
    @Published var favoritesOnly = false
    @Published var railVisible = true
    @Published var stacked = false
    @Published private(set) var expandedPane = false
    func toggleExpandedPane() {
        guard let pane = search.selectedPane,partner(pane) != nil else { return }
        expandedPane.toggle()
    }
    // A tab click targets a pane without changing the order of its pair.
    func selectTerminal(_ pane:Session) {
        guard sessions.contains(where:{ $0 === pane }) else { return }
        searching = false
        showProjectTab(pane)
        search.choosePane(pane)
        if pane.started && search.shouldFocus(pane) { search.focus(pane) }
    }
    // Keep the existing sessions alive. A move across a split partner also
    // sets the left/top pane, without changing the keyboard input target.
    func moveTerminal(_ pane:Session, by delta:Int) {
        guard let start = sessions.firstIndex(where:{ $0 === pane }) else { return }
        let end = start + max(-start,min(delta,sessions.count-1-start))
        guard end != start else { return }
        var order = sessions
        order.insert(order.remove(at:start),at:end)
        let sibling = partner(pane)
        let focus = search.selectedPane
        sessions = order
        guard let sibling,let i=order.firstIndex(where:{ $0 === sibling }),
              (start < end ? (start...end).contains(i) : (end...start).contains(i)) else { return }
        let lead = end < i ? pane : sibling
        if selected == pane.id.uuidString || selected == sibling.id.uuidString {
            guard selected != lead.id.uuidString else { return }
            for item in [pane,sibling] where item.started && item.surface.window != nil {
                item.preserveViewport()
            }
            let draft = draftTarget, expanded = expandedPane, finding = searching
            selected = lead.id.uuidString
            draftTarget = draft
            expandedPane = expanded
            searching = finding
            if let focus { search.restorePane(focus) }
        } else {
            splitLead[pane.id] = lead.id
            splitLead[sibling.id] = lead.id
        }
    }
    func stepTerminal(_ delta:Int) {
        guard let pane = search.selectedPane,let i = sessions.firstIndex(where:{ $0 === pane }),sessions.count > 1 else { return }
        selectTerminal(sessions[(i + sessions.count + delta) % sessions.count])
    }
    @Published var draftTarget:UUID?
    func compose(_ pane:Session) {
        guard pane.phase == .connected, sessions.contains(where:{ $0 === pane }) else { return }
        if draftTarget == pane.id {
            draftTarget = nil
            search.focus(pane)
            return
        }
        selectTerminal(pane)
        guard search.selectedPane === pane else { return }
        if searching { searching = false }
        draftTarget = pane.id
    }
    @Published var searching = false
    let workspaceID = UUID()
    #if OLONGHON_WORKSPACE
    var security = SecurityWatch()
    #endif
    let projectStore:ProjectStore
    init(store:ProjectStore? = nil) {
        projectStore = store ?? .shared
        let tab = FileTab()
        fileTabs = [tab]
        currentFileTab = tab
    }
    @Published var projectID:UUID?
    @Published var saveProject = false
    @Published var editingProject:Project?
    // Bookmarks follow library edits across windows, independently of live sessions.
    var projectFolders:[ProjectFolder] { projectStore.find(projectID)?.folders ?? [] }
    var projectTunnels:[ProjectLink] { projectStore.find(projectID)?.tunnels ?? [] }
    @Published var closedTabs:[ClosedProjectTab] = []
    var lastTerminal:UUID?
    weak var window:NSWindow?
    @Published var revealTunnel:UUID?
    func showTunnel(_ id:UUID) {
        selected = "Port forwarding"
        revealTunnel = id
    }
    func startTunnel(_ tunnel:Tunnel) {
        TunnelManager.shared.start(tunnel,owner:workspaceID)
    }
    let paneMove = PaneMove()
    lazy var search = SessionSearch(self)
    @Published var sessions: [Session] = [] {
        didSet { search.sessionsChanged() }
    }
    @Published var issue: String?
    @Published var pairs: [UUID:UUID] = [:]
    private var splitLead: [UUID:UUID] = [:]
    func isSplitLead(_ session:Session) -> Bool { splitLead[session.id] == session.id }
    func reveal(_ source: Session) {
        selected = (splitLead[source.id] ?? source.id).uuidString
    }
    @Published var recent: [Recent] = []
    func separate(_ session:Session) {
        if let other = pairs.removeValue(forKey:session.id) {
            if expandedPane && (selected == session.id.uuidString || selected == other.uuidString) { expandedPane = false }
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
    func browse(_ host:Host,in pane:Browser? = nil,folder:String? = nil) {
        do {
            let browser = pane ?? right
            if browser.location.fileLink?.host != host || !browser.ready {
                try browser.browse(host,folder:folder,usageID:host.id)
            } else if let folder {
                var next = browser.location
                next.path = folder
                browser.load(next,usageID:host.id)
            }
            selected = "Files"
        } catch {
            ActivityLog.shared.record(.files,"Couldn’t start SFTP",host.logTarget,.failed)
            issue = error.localizedDescription
        }
    }
    func connect(_ host:Host) {
        let matches = sessions.filter { $0.host?.id == host.id }
        if let active = matches.last(where:{ !$0.closed }) { showProjectTab(active) }
        else if let slot = sessions.first(where:{ session in
            guard case .ssh(let link) = session.projectPane else { return false }
            return link.fileStart == nil && link.matches(.ssh(host))
        }) { restart(slot,focus:true) }
        else if let old = matches.last { restart(old,focus:true) }
        else { open(host) }
    }
    func restart(_ old:Session,focus:Bool = false,reuseFolder:Bool = false) {
        guard old.closed,sessions.contains(where:{ $0 === old }) else { return }
        if let block=old.block {
            Task { [weak self] in
                guard let self else { return }
                do {
                    guard let info=try await LocalTerminals.list().first(where:{ $0.id == block.id }) else {
                        throw TerminalFault("This persistent terminal has ended. Choose New persistent terminal to start another.")
                    }
                    guard self.sessions.contains(where:{ $0 === old }) else { return }
                    let fresh = try Session(host:nil,path:info.directory,studio:info.studio == true,block:info)
                    self.install(fresh,in:old,focus:focus)
                } catch { self.issue = error.localizedDescription }
            }
            return
        }
        let folder = reuseFolder ? old.lastLoginFolder : nil
        do {
            if old.dormant != nil || old.projectPane != nil {
                _ = try startPane(old,catalog:.current(),focus:focus,resumeFolder:folder)
                return
            }
            let latest = try old.host?.reconnectHost(saved:Host.saved(),wasSaved:old.savedAtLogin)
            let new = try Session(host:latest,path:old.directory,studio:old.studio,fromFile:old.fileStart,resumeFolder:folder)
            if let latest { ActivityLog.shared.record(.ssh,"Reconnecting",latest.logTarget) }
            install(new,in:old,focus:focus)
            record(new)
        } catch {
            if let host = old.host { ActivityLog.shared.record(.ssh,"Reconnect failed",host.logTarget,.failed) }
            issue = error.localizedDescription
        }
    }
    // Only inherit a local shell's OS-reported directory. A remote OSC 7
    // hint must never become a local working directory or trigger a login.
    var newTabDirectory:String? {
        guard let pane = search.selectedPane, pane.host == nil, pane.dormant == nil,
              !pane.closed, pane.phase != .disconnecting else { return nil }
        return pane.shellFolder ?? pane.directory
    }
    func newLocalTab(studio:Bool? = nil) {
        open(path:newTabDirectory,studio:studio)
    }
    func open(_ host:Host? = nil,path:String? = nil, beside:Session? = nil,studio:Bool? = nil,fromFile:String? = nil) {
        do {
            if let host { ActivityLog.shared.record(.ssh,"Connecting",host.logTarget) }
            let session = try Session(host:host,path:path,studio:studio,fromFile:fromFile)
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
        guard let index = sessions.firstIndex(where:{ $0 === session }) else { return }
        let other = partner(session)
        if let block = session.block { Self.remember(block.id,attached:false) }
        if let pane = session.projectPane {
            // Drop the renderer and process, preserving the split and saved target.
            // A late exit callback must never act on its replacement.
            let placeholder = Session(restoring:pane)
            let focused = search.selectedPane === session
            let wasSelected = selected == session.id.uuidString
            session.stop()
            install(placeholder,in:session,focus:false)
            closedTabs.insert(ClosedProjectTab(pane:pane,index:index,partner:other?.id,stacked:stacked,slot:placeholder.id),at:0)
            closedTabs = Array(closedTabs.prefix(20))
            if wasSelected || focused {
                if let other,!other.closed { showProjectTab(other) }
                else { selected = "Project details" }
            }
            return
        }
        if session.block == nil { closedTabs.insert(ClosedProjectTab(pane:session.layout,index:index,partner:other?.id,stacked:stacked),at:0) }
        closedTabs = Array(closedTabs.prefix(20))
        separate(session)
        session.stop()
        sessions.removeAll { $0.id == session.id }
        if selected == session.id.uuidString { selected = other?.id.uuidString ?? sessions.last?.id.uuidString ?? (projectID == nil ? "Connections" : "Project details") }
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
