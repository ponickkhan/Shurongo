import WebKit

// Minimal window and renderer doubles. The controller under test is the app's.
@MainActor final class Renderer: NSView {
    @MainActor final class Configuration {
        let preferences = WKPreferences()
    }
    let configuration = Configuration()
    var commands = [String]()
    var keys = [String]()
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event:NSEvent) { keys.append(event.characters ?? "") }
    func evaluateJavaScript(_ script: String) { precondition(script == "window.activate?.()") }
    func callAsyncJavaScript(_ script: String, arguments: [String:Any], in frame: WKFrameInfo?,
                             in content: WKContentWorld, completionHandler: (Result<Any,Error>)->Void) {
        if script == "return window.sessionSearch.selection()" { completionHandler(.success("job-8472")); return }
        precondition(script == "return window.sessionSearch.command(message)")
        let args = arguments["message"] as! [String:Any]
        commands.append(args["action"] as! String)
        completionHandler(.success(true))
    }
}
@MainActor final class Session {
    enum Phase { case connected, disconnecting }
    let id = UUID()
    let web = Renderer()
    let usesNative = false
    var surface:NSView { web }
    let title = "worker"
    let started = true, canFollow = true
    var closed = false
    var phase = Phase.connected
}
@MainActor final class Tabs {
    let workspaceID = UUID()
    var sessions = [Session(),Session(),Session()]
    var selected = ""
    var searching = false
    var expandedPane = false
    var isForeground = true
    func reveal(_ source: Session) { selected = source.id.uuidString }
    func partner(_ session: Session) -> Session? { session === sessions.first ? sessions[1] : nil }
}

@main struct WorkspaceSmoke {
    @MainActor static func focusRegression() async throws {
        _ = NSApplication.shared
        let tabs = Tabs(), search = SessionSearch(tabs)
        let a = tabs.sessions[0], b = tabs.sessions[1]
        tabs.selected = a.id.uuidString
        let size = NSRect(x:0,y:0,width:920,height:620)
        let window = NSWindow(contentRect:size,styleMask:.borderless,backing:.buffered,defer:false)
        let split = NSSplitView(frame:size)
        window.contentView = split
        let field = Renderer()
        split.addArrangedSubview(a.web)
        split.addArrangedSubview(b.web)
        split.addSubview(field)
        func ping() {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,characters:"p",charactersIgnoringModifiers:"p",isARepeat:false,keyCode:35)!
            window.firstResponder?.keyDown(with:event)
        }
        for vertical in [true,false] {
            split.isVertical = vertical
            _ = window.makeFirstResponder(a.web)
            search.didFocus(a)
            search.followSelection(a)
            try await Task.sleep(for:.milliseconds(25))
            _ = window.makeFirstResponder(field)
            search.receive(["generation":search.generation,"adds":[["id":1,"excerpt":"job-8472 SMTP timeout"]],
                            "removes":[Int](),"snapshot":true,"done":true],from:b)
            search.move(1)
            precondition(!search.acceptsKeys(a) && !search.acceptsKeys(b))
            let beforeJump = b.web.commands.count
            search.jump(search.results[0])
            precondition(!search.acceptsKeys(a) && search.acceptsKeys(b))
            // The controller sends "jump" only after the target accepts focus.
            // Wait for this orientation's command even on a busy Mac.
            let deadline = ContinuousClock.now + .seconds(2)
            while !b.web.commands.dropFirst(beforeJump).contains("jump") {
                precondition(!search.expired && ContinuousClock.now < deadline, "Search jump did not complete")
                try await Task.sleep(for:.milliseconds(10))
            }
            precondition(window.firstResponder === b.web)
            ping()
            // Reopen without a new DOM focus event, then simulate an old event
            // queued by the first pane during reparenting.
            for direct in [false,true] {
                if direct { _ = window.makeFirstResponder(b.web); search.didFocus(b) }
                search.open()
                _ = window.makeFirstResponder(field)
                search.didFocus(a)
                search.close()
                try await Task.sleep(for:.milliseconds(25))
                ping()
            }
        }
        precondition(a.web.keys.isEmpty && b.web.keys == Array(repeating:"p",count:6) && field.keys.isEmpty)
        search.open()
        search.close()
        search.leaveWorkspace()
        tabs.isForeground = false
        _ = window.makeFirstResponder(field)
        search.didFocus(a)
        try await Task.sleep(for:.milliseconds(25))
        precondition(window.firstResponder === field && !search.shouldFocus(b) && !search.acceptsKeys(a) && !search.acceptsKeys(b))
        precondition(!search.focus(a) && !search.focus(b))
        tabs.isForeground = true
        precondition(search.selectedPane === b && search.shouldFocus(b))
        print("PASS background workspace rejects responder changes, stale dismissal and key events")
        search.choosePane(a)
        _ = window.makeFirstResponder(a.web)
        try await Task.sleep(for:.milliseconds(25))
        precondition(window.firstResponder === a.web && search.selectedPane === a)
        precondition(search.acceptsKeys(a) && !search.acceptsKeys(b))
        search.choosePane(b)
        precondition(!search.acceptsKeys(a) && search.acceptsKeys(b))
        tabs.expandedPane = true
        search.didFocus(a)
        precondition(!search.focus(a) && search.selectedPane === b)
        // SwiftUI can create the new placement before detaching the old split.
        // Wait a whole run-loop turn before attaching to expose early focus attempts.
        let old = TerminalMount(session:b, search:search)
        split.addSubview(old)
        let expanded = TerminalMount(session:b, search:search)
        precondition(b.web.superview === old && b.web.window === window, "measurement stole live terminal")
        _ = window.makeFirstResponder(field)
        try await Task.sleep(for:.milliseconds(25))
        precondition(window.firstResponder === field)
        expanded.frame = size
        split.addSubview(expanded)
        old.removeFromSuperview()
        try await Task.sleep(for:.milliseconds(25))
        precondition(b.web.superview === expanded && window.firstResponder === b.web)
        ping()
        precondition(b.web.keys.count == 7 && a.web.keys.isEmpty)
        tabs.expandedPane = false
        let replacement = TerminalMount(session:b,search:search)
        split.addSubview(replacement)
        search.choosePane(a)
        _ = window.makeFirstResponder(a.web)
        try await Task.sleep(for:.milliseconds(25))
        precondition(window.firstResponder === a.web)
        print("PASS delayed split attachment, outgoing view teardown and newer explicit pane selection")
        search.choosePane(b)
        _ = window.makeFirstResponder(b.web)
        search.open()
        _ = window.makeFirstResponder(field)
        search.remove(b)
        b.closed = true
        tabs.sessions[1] = Session()
        search.close()
        try await Task.sleep(for:.milliseconds(25))
        precondition(window.firstResponder !== a.web && window.firstResponder !== tabs.sessions[1].web)
        print("PASS AppKit split responder, both orientations, jump and dismissal pings, replaced session excluded")
    }
    @MainActor static func main() async throws {
        try await focusRegression()
        let tabs = Tabs(), other = Tabs()
        let s = SessionSearch(tabs), second = SessionSearch(other)
        let a = tabs.sessions[0], b = tabs.sessions[1], c = tabs.sessions[2]
        tabs.selected = a.id.uuidString
        precondition(!s.visible && s.results.isEmpty)
        s.followSelection(a)
        second.followSelection(other.sessions[0])
        try await Task.sleep(for:.milliseconds(20))
        precondition(s.mode == .live && s.included.count == 3 && second.generation != s.generation)
        precondition(s.label(b.id) == "worker · Tab 2")
        let token = s.generation
        func packet(_ lines: Range<Int>, snapshot: Bool = true) -> [String:Any] {
            ["generation":token,"adds":lines.map { ["id":$0,"excerpt":"job-8472"] as [String:Any] },
             "removes":[Int](),"snapshot":snapshot,"done":true]
        }
        let p = packet(1..<3)
        second.receive(p,from:a)
        second.receive(p,from:other.sessions[0])
        s.receive(p,from:other.sessions[1])
        precondition(second.results.isEmpty && s.results.isEmpty)
        s.receive(p,from:b)
        s.receive(p,from:a)
        precondition(s.results.map(\.id.source) == [a.id,a.id,b.id,b.id])
        s.move(1)
        precondition(s.selected == s.results.first?.id)
        s.jump(s.results[3])
        precondition(tabs.selected == a.id.uuidString && tabs.partner(a) === b)
        s.toggleFollow()
        s.toggleFollow()
        precondition(c.web.commands == ["start","pause","resume"])
        s.receive(packet(1..<3,snapshot:false),from:c)
        precondition(s.summary == "6 matches in 3 sessions" && s.unread == 2)
        for i in stride(from:3,to:515,by:32) { s.receive(packet(i..<i+32,snapshot:false),from:c) }
        precondition(s.results.count == 500 && s.capped && s.results.last?.id.line == 514)
        s.remove(c)
        c.closed = true
        tabs.sessions[2] = Session()
        s.sessionsChanged()
        s.receive(p,from:c)
        precondition(s.newSources.count == 1 && s.results.isEmpty && !s.included.contains(tabs.sessions[2].id))
        s.filter([a.id])
        s.receive(p,from:a)
        precondition(s.results.isEmpty && s.mode == .snapshot && s.included == [a.id])
        s.toggleCase()
        s.edit("fixture-only")
        s.close(restore:false)
        second.close(restore:false)
        precondition(!s.visible && s.query.isEmpty && s.results.isEmpty && s.included.isEmpty)
        precondition(a.web.commands.last == "clear")
        print("PASS window isolation, duplicate labels, split identity, ordering, counts, cap, reconnect and cancellation")
    }
}
