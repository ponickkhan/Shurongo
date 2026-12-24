import Observation
import WebKit

struct SearchHit: Identifiable, Equatable {
    struct ID: Hashable {
        let source: UUID
        let line: Int
        let generation: String
    }
    let id: ID
    let excerpt: String
    let snapshot: Bool
}

/// A workspace owns its own transient search. No session output goes into the host model.
@MainActor @Observable final class SessionSearch {
    enum Mode: String { case snapshot = "Follow", live = "Pause", paused = "Resume" }
    @ObservationIgnored private weak var tabs: Tabs?
    @ObservationIgnored private var work: Task<Void,Never>?
    @ObservationIgnored private var jumpTask: Task<Void,Never>?
    @ObservationIgnored private var policies: [UUID:WKPreferences.InactiveSchedulingPolicy] = [:]
    private(set) var visible = false
    private(set) var query = ""
    private(set) var sensitive = false
    private(set) var mode = Mode.snapshot
    private(set) var generation = ""
    private(set) var included = Set<UUID>()
    private var known = Set<UUID>()
    private(set) var results = [SearchHit]()
    private(set) var pending = Set<UUID>()
    private(set) var alternate = Set<UUID>()
    private(set) var failed = Set<UUID>()
    private(set) var partial = false
    private(set) var expired = false
    private(set) var capped = false
    private(set) var selected: SearchHit.ID?
    private(set) var focusRequest = 0
    var editing = false
    var reading = false
    var unread = 0
    private var pane: UUID?
    private var returnPane: UUID?
    private var restoring: UUID?
    private var focusEpoch = 0
    private var target: UUID?
    private var revealed: SearchHit.ID?

    init(_ tabs: Tabs) { self.tabs = tabs }
    var sources: [Session] { tabs?.sessions.filter { !$0.closed && $0.phase != .disconnecting } ?? [] }
    var newSources: [Session] { sources.filter { !known.contains($0.id) } }
    var valid: Bool { !query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && query.utf16.count <= 512 }
    var summary: String {
        let n = results.count, k = Set(results.map(\.id.source)).count
        if n == 0 { return pending.isEmpty ? "No matches" : "Searching…" }
        return "\(n) \(n == 1 ? "match" : "matches") in \(k) \(k == 1 ? "session" : "sessions")"
    }
    func label(_ id: UUID) -> String {
        guard let list = tabs?.sessions, let i = list.firstIndex(where: { $0.id == id }) else { return "Closed" }
        let title = list[i].title
        return list.filter { $0.title == title }.count > 1 ? "\(title) · Tab \(i+1)" : title
    }
    private var primary: Session? { tabs?.sessions.first { $0.id.uuidString == tabs?.selected } }
    func active(_ first: Session) -> Session {
        if let second = tabs?.partner(first), second.id == pane { return second }
        return first
    }
    private func isVisible(_ session: Session) -> Bool {
        guard tabs?.isForeground == true,let first = primary, !session.closed, session.phase != .disconnecting else { return false }
        if tabs?.expandedPane == true { return active(first) === session }
        return first === session || tabs?.partner(first) === session
    }
    private func ownsResponder(_ session: Session) -> Bool {
        guard let view = session.surface.window?.firstResponder as? NSView else { return false }
        return view === session.surface || view.isDescendant(of:session.surface)
    }
    // DOM focusin is asynchronous and may outlive the layout which triggered it.
    // Only the window's current responder can change the selected pane.
    func didFocus(_ session: Session) {
        guard isVisible(session), ownsResponder(session), !editing, restoring == nil,
              target == nil || target == session.id else { return }
        pane = session.id
        returnPane = session.id
    }
    // An explicit click supersedes delayed jump and dismissal callbacks.
    // Restore only the intended identity. A disconnected pane cannot take keyboard input.
    func restorePane(_ session:Session) {
        pane = session.id
        returnPane = session.id
    }
    func choosePane(_ session: Session) {
        // Explicit selection also cancels a pending jump when the chosen slot is offline.
        guard isVisible(session) || selectedPane === session else { return }
        focusEpoch += 1
        restoring = nil
        jumpTask?.cancel()
        target = nil
        editing = false
        pane = session.id
        returnPane = session.id
    }
    func acceptsKeys(_ session: Session) -> Bool {
        guard isVisible(session), !editing else { return false }
        // A previously focused WebView can still be first responder during a tab change.
        return (restoring ?? target ?? selectedPane?.id) == session.id
    }
    func shouldFocus(_ session: Session) -> Bool {
        guard let first = primary, isVisible(session), !editing, tabs?.searching == false else { return false }
        return (restoring ?? target ?? active(first).id) == session.id
    }
    @discardableResult func focus(_ session: Session) -> Bool {
        guard isVisible(session), let window = session.surface.window,
              window.makeFirstResponder(session.surface) else { return false }
        pane = session.id
        returnPane = session.id
        if !session.usesNative { session.web.evaluateJavaScript("window.activate?.()") }
        return true
    }
    func beginEditing() {
        if !editing, let first = primary {
            let current = [first,tabs?.partner(first)].compactMap { $0 }.first { !$0.closed && ownsResponder($0) }
            returnPane = target ?? restoring ?? current?.id ?? active(first).id
            pane = returnPane
        }
        focusEpoch += 1
        restoring = nil
        jumpTask?.cancel()
        target = nil
        editing = true
    }
    func open() {
        guard let tabs, !tabs.sessions.isEmpty else { return }
        if primary == nil { tabs.selected = (sources.first ?? tabs.sessions[0]).id.uuidString }
        beginEditing()
        tabs.searching = false
        if !visible { resetScope() }
        visible = true
        focusRequest += 1
    }
    var selectedPane: Session? { primary.map(active) }
    func followSelection(_ session: Session) {
        guard session.canFollow else { return }
        let token = generation

        #if canImport(SwiftTerm)
        if let native=session.native {
            if let value=native.getSelection(),!value.isEmpty,value.utf16.count <= 512 {
                open();resetScope();query = value;sensitive = false;restart(live:true)
            }
            return
        }
        #endif
        session.web.callAsyncJavaScript("return window.sessionSearch.selection()",arguments:[:],in:nil,in:.page) {
            [weak self,weak session] answer in
            guard let self, let session, self.generation == token, self.sources.contains(where: { $0 === session }),
                  let value = try? answer.get() as? String, !value.isEmpty else { return }
            self.open()
            self.resetScope()
            self.sensitive = false
            self.query = value
            self.restart(live:true)
        }
    }
    private func resetScope() {
        known = Set(sources.map(\.id))
        included = known
    }
    func sessionsChanged() {
        if tabs?.sessions.isEmpty == true { close(restore:false) }
        else if visible && query.isEmpty { resetScope() }
    }
    func filter(_ ids: Set<UUID>) {
        included = ids.intersection(sources.map(\.id))
        known.formUnion(included)
        restart()
    }
    func edit(_ value: String) {
        query = value
        if query.isEmpty { resetScope() }
        restart(delay:true)
    }
    func toggleCase() { sensitive.toggle(); restart() }
    func toggleFollow() {
        guard valid, !included.isEmpty else { return }
        switch mode {
        case .snapshot: restart(live:true)
        case .live, .paused:
            mode = mode == .live ? .paused : .live
            for source in sources where included.contains(source.id) && policies[source.id] != nil {
                send(mode == .live ? "resume" : "pause",to:source)
            }
        }
    }
    // Preserve the query, matches and Follow stream, but release first
    // responder and cancel deferred jumps before detaching the workspace.
    func leaveWorkspace() {
        focusEpoch += 1
        restoring = nil
        jumpTask?.cancel()
        target = nil
        editing = false
    }
    func close(restore: Bool = true) {
        guard visible else { return }
        let destination = target ?? returnPane ?? pane
        focusEpoch += 1
        let epoch = focusEpoch
        restoring = nil
        visible = false
        editing = false
        query = ""
        sensitive = false
        included.removeAll()
        known.removeAll()
        restart()
        guard restore, let id = destination, let session = sources.first(where: { $0.id == id }),
              isVisible(session) else { return }
        // Escape runs inside the field editor's command dispatch. AppKit may
        // reassign first responder during removal of that editor or a split.
        restoring = id
        focus(session)
        DispatchQueue.main.async { [weak self,weak session] in
            guard let self, self.focusEpoch == epoch else { return }
            defer { self.restoring = nil }
            guard let session, self.shouldFocus(session), !self.visible else { return }
            self.focus(session)
        }
    }
    private func detach(_ session: Session) {
        guard let policy = policies.removeValue(forKey:session.id) else { return }
        send("clear",to:session)
        if !session.usesNative { session.web.configuration.preferences.inactiveSchedulingPolicy = policy }
    }
    func unavailable(_ session: Session) {
        if visible && valid && included.contains(session.id) { partial = true }
    }
    func remove(_ session: Session) {
        let id = session.id
        detach(session)
        included.remove(id)
        known.remove(id)
        pending.remove(id)
        failed.remove(id)
        alternate.remove(id)
        results.removeAll { $0.id.source == id }
        if selected?.source == id { selected = nil }
        if revealed?.source == id { revealed = nil }
        if target == id { jumpTask?.cancel(); target = nil }
        if restoring == id { restoring = nil; focusEpoch += 1 }
        if pane == id { pane = nil }
        if included.isEmpty {
            mode = .snapshot
            unread = 0
            reading = false
        }
    }
    func searchAgain() {
        if included.isEmpty { resetScope() }
        restart()
    }
    func restart(live: Bool = false, delay: Bool = false) {
        work?.cancel()
        jumpTask?.cancel()
        for source in tabs?.sessions ?? [] { detach(source) }
        generation = (tabs?.workspaceID.uuidString ?? "") + UUID().uuidString
        results = []
        pending = []
        alternate = []
        failed = []
        partial = false
        expired = false
        capped = false
        reading = false
        unread = 0
        target = nil
        selected = nil
        revealed = nil
        mode = live ? .live : .snapshot
        guard visible, valid else { return }
        pending = included
        work = Task { [weak self] in
            if delay { try? await Task.sleep(for:.milliseconds(110)) }
            guard !Task.isCancelled, let self else { return }
            for source in self.sources { self.ready(source) }
        }
    }
    func ready(_ session: Session) {
        guard session.started, pending.contains(session.id), policies[session.id] == nil else { return }
        if session.usesNative { policies[session.id] = WKPreferences.InactiveSchedulingPolicy.none } else {
        let preferences = session.web.configuration.preferences
        policies[session.id] = preferences.inactiveSchedulingPolicy
        // A detached tab must still process writes and the short history scan timers.
        preferences.inactiveSchedulingPolicy = .none
        }
        send("start",to:session)
        if mode == .paused { send("pause",to:session) }
    }
    private func send(_ action: String, to source: Session, line: Int? = nil) {
        let token = generation, id = source.id
        var args: [String:Any] = ["action":action,"generation":token]
        if action == "start" {
            args["query"] = query
            args["sensitive"] = sensitive
            args["live"] = mode != .snapshot
        }
        args["id"] = line

        #if canImport(SwiftTerm)
        if let native=source.native {
            if !native.command(action,token:token,needle:query,sensitive:sensitive,live:mode != .snapshot,line:line) { expired = true }
            return
        }
        #endif
        source.web.callAsyncJavaScript("return window.sessionSearch.command(message)",arguments:["message":args],in:nil,in:.page) {
            [weak self] result in
            guard let self, self.generation == token, self.included.contains(id), action != "clear" else { return }
            if (try? result.get() as? Bool) != true {
                if action == "jump" { self.expired = true }
                else { self.pending.remove(id); self.failed.insert(id) }
            }
        }
    }
    func receive(_ packet: [String:Any], from session: Session) {
        let id = session.id
        guard visible, packet["generation"] as? String == generation, included.contains(id),
              policies[id] != nil, sources.contains(where: { $0 === session }) else { return }
        if packet["reset"] as? Bool == true {
            remove(session)
            known.insert(id)
            expired = true
            return
        }
        if packet["alternate"] as? Bool == true { alternate.insert(id); pending.remove(id) }
        else { alternate.remove(id) }
        if packet["done"] as? Bool == true { pending.remove(id) }
        if packet["expired"] as? Bool == true { expired = true }
        if packet["capped"] as? Bool == true { capped = true }
        guard let adds = packet["adds"] as? [[String:Any]], adds.count <= 32,
              let removes = packet["removes"] as? [Int], removes.count <= 500,
              !adds.isEmpty || !removes.isEmpty else { return }
        let dropped = Set(removes)
        var list = results.filter { $0.id.source != id || !dropped.contains($0.id.line) }
        let snapshot = packet["snapshot"] as? Bool == true
        let hits = adds.compactMap { item -> SearchHit? in
            guard let line = item["id"] as? Int, let excerpt = item["excerpt"] as? String, excerpt.utf16.count <= 240 else { return nil }
            return SearchHit(id:.init(source:id,line:line,generation:generation),excerpt:excerpt,snapshot:snapshot)
        }
        if snapshot {
            let before = Set(sources.prefix { $0.id != id }.map(\.id)).union([id])
            let i = list.firstIndex { !$0.snapshot || !before.contains($0.id.source) } ?? list.endIndex
            list.insert(contentsOf:hits,at:i)
        } else {
            list.append(contentsOf:hits)
            if reading { unread += hits.count }
        }
        if list.count > 500 { list.removeFirst(list.count - 500); capped = true }
        if let selected, !list.contains(where: { $0.id == selected }) { self.selected = nil }
        results = list
    }
    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        let i = results.firstIndex { $0.id == selected } ?? (delta > 0 ? -1 : results.count)
        selected = results[max(0,min(i+delta,results.count-1))].id
        reading = true
    }
    func jump(_ hit: SearchHit) {
        let ref = hit.id
        guard let tabs, generation == ref.generation, results.contains(hit),
              let source = sources.first(where: { $0.id == ref.source }), !alternate.contains(source.id) else { return }
        jumpTask?.cancel()
        if let old = sources.first(where: { $0.id == revealed?.source && $0 !== source }) {
            send("deselect",to:old)
        }
        selected = ref
        revealed = ref
        reading = true
        focusEpoch += 1
        restoring = nil
        target = source.id
        returnPane = source.id
        pane = source.id
        editing = false
        if primary !== source && primary.flatMap({ tabs.partner($0) }) !== source { tabs.reveal(source) }
        jumpTask = Task { [weak self,weak source] in
            for _ in 0..<30 {
                try? await Task.sleep(for:.milliseconds(16))
                guard !Task.isCancelled, let self, let source else { return }
                if let first = self.primary, first === source || self.tabs?.partner(first) === source,
                   self.focus(source) {
                    self.target = nil
                    self.send("jump",to:source,line:ref.line)
                    return
                }
            }
            self?.target = nil
            self?.expired = true
        }
    }
}
