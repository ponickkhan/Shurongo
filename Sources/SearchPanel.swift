import SwiftUI

struct SearchWorkspace: View {
    @EnvironmentObject private var tabs: Tabs
    let primary: Session
    let search: SessionSearch
    var body: some View {
        GeometryReader { space in
            let split = tabs.partner(primary) != nil && !tabs.expandedPane
            let bottom = space.size.width < (split && !tabs.stacked ? 1110 : 790)
            let layout = bottom ? AnyLayout(VStackLayout(spacing:0)) : AnyLayout(HStackLayout(spacing:0))
            layout {
                // Keep the split and its divider in place when the two shells trade positions.
                let pairID = min(primary.id.uuidString,tabs.partner(primary)?.id.uuidString ?? primary.id.uuidString)
                TerminalArea(primary:primary).id(pairID).frame(maxWidth:.infinity,maxHeight:.infinity)
                if search.visible {
                    Divider()
                    SearchPanel(search:search)
                        .frame(width:bottom ? nil : 346,height:bottom ? min(288,space.size.height * 0.43) : nil)
                }
            }
        }.overlay {
            if let target = tabs.draftTarget, let pane = search.selectedPane, pane.id == target {
                ZStack(alignment:.top) {
                    Color.black.opacity(0.18).contentShape(Rectangle()).onTapGesture {
                        tabs.draftTarget = nil
                        search.focus(pane)
                    }
                    CommandDraft(session:pane).id(target).padding(.horizontal,14).padding(.top,48)
                }
            }
        }
        .onChange(of:search.selectedPane?.id) { _,id in
            if tabs.draftTarget != id { tabs.draftTarget = nil }
        }
        .onDisappear { tabs.draftTarget = nil }
    }
}

struct SearchBadge: View {
    let search: SessionSearch
    let id: UUID
    var body: some View {
        if search.visible && search.valid && search.included.contains(id) {
            let count = search.results.lazy.filter { $0.id.source == id }.count
            Text("\(count)").monospacedDigit().font(.caption.weight(.medium))
                .foregroundStyle(count > 0 ? Ink.mint : Ink.quiet)
                .padding(.horizontal,6).padding(.vertical,2).background(Ink.field,in:Capsule())
                .accessibilityLabel("\(count) matching lines")
        }
    }
}

private struct SearchPanel: View {
    @EnvironmentObject private var tabs: Tabs
    let search: SessionSearch
    @State private var scrollTarget: SearchHit.ID?
    @State private var scrollEnd = false
    private var mode: String {
        switch search.mode {
        case .snapshot: return "Snapshot"
        case .live: return "Following"
        case .paused: return "Paused"
        }
    }
    private var controls: some View {
        HStack(spacing:8) {
            HStack(spacing:6) {
                Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
                QueryField(search:search,request:search.focusRequest) { delta in
                    search.move(delta)
                    scrollTarget = search.selected
                }.frame(minWidth:65,maxWidth:.infinity)
                if !search.query.isEmpty {
                    Button { search.edit(""); search.open() } label: { Image(systemName:"xmark.circle.fill") }
                        .help("Clear search").foregroundStyle(Ink.quiet)
                }
                Button { search.toggleCase() } label: {
                    Text("Aa").fontWeight(.semibold).padding(4).foregroundStyle(search.sensitive ? Ink.mint : Ink.quiet)
                        .background(search.sensitive ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:4))
                }.help("Match case").accessibilityLabel("Match case").accessibilityValue(search.sensitive ? "On" : "Off")
            }.padding(.horizontal,8).frame(height:34)
                .background(Ink.field,in:RoundedRectangle(cornerRadius:8))
                .overlay(RoundedRectangle(cornerRadius:8).stroke(search.editing ? Ink.accent : Ink.line))
            Button(search.mode.rawValue) { search.toggleFollow() }.buttonStyle(ActionStyle(primary:search.mode != .live))
                .disabled(!search.valid || search.included.isEmpty)
            Button { search.close() } label: { Image(systemName:"xmark").frame(width:18,height:24) }
                .help("Close search (Esc)").accessibilityLabel("Close search")
        }
    }
    private var scope: some View {
        let sessions = search.sources
        let hosts = sessions.compactMap(\.host).reduce(into:[Host]()) { list,host in
            if !list.contains(where: { $0.id == host.id }) { list.append(host) }
        }
        return Menu {
            Button("All open sessions") { search.filter(Set(sessions.map(\.id))) }
            if !hosts.isEmpty {
                Section("Only this host") {
                    ForEach(hosts) { host in
                        Button("\(host.title) · \(host.address)") {
                            search.filter(Set(sessions.filter { $0.host?.id == host.id }.map(\.id)))
                        }
                    }
                }
            }
            Section("Include sessions") {
                ForEach(sessions) { source in
                    Toggle(search.label(source.id),isOn:Binding(get:{ search.included.contains(source.id) },set:{ on in
                        var ids = search.included
                        if on { ids.insert(source.id) } else { ids.remove(source.id) }
                        search.filter(ids)
                    }))
                }
            }
        } label: {
            Label("\(search.included.count) of \(sessions.count)",systemImage:"line.3.horizontal.decrease.circle")
        }.menuStyle(.borderlessButton).fixedSize().help("Filter by host or session")
    }
    @ViewBuilder private var notices: some View {
        if !search.newSources.isEmpty {
            Button("Include new session\(search.newSources.count == 1 ? "" : "s")") {
                search.filter(search.included.union(search.newSources.map(\.id)))
            }.foregroundStyle(Ink.mint)
        }
        if !search.alternate.isEmpty {
            Text("Full-screen app · paused in " + search.alternate.map(search.label).sorted().joined(separator:", "))
                .foregroundStyle(Ink.quiet).lineLimit(2)
        }
        if search.expired || search.partial || !search.failed.isEmpty {
            HStack {
                Text(search.expired ? "Some lines are no longer available" : "Partial results · session unavailable")
                    .foregroundStyle(Ink.warning)
                Button("Search again") { search.searchAgain() }.foregroundStyle(Ink.mint)
            }
        }
        if search.capped { Text("Limited to the newest 500 matching lines").foregroundStyle(Ink.quiet) }
    }
    // Style only the displayed excerpt. Source text and terminal copy stay unchanged.
    private func excerpt(_ value: String) -> Text {
        var display = AttributedString(value)
        let options: String.CompareOptions = search.sensitive ? [.literal] : [.literal,.caseInsensitive]
        var rest = display.startIndex..<display.endIndex
        while !search.query.isEmpty, let range = display[rest].range(of:search.query,options:options) {
            display[range].foregroundColor = Ink.mint
            display[range].inlinePresentationIntent = .stronglyEmphasized
            rest = range.upperBound..<display.endIndex
        }
        return Text(display)
    }
    private func row(_ hit: SearchHit) -> some View {
        let active = hit.id == search.selected
        let name = search.label(hit.id.source)
        return Button {
            search.jump(hit)
        } label: {
            VStack(alignment:.leading,spacing:5) {
                HStack {
                    Text(verbatim:name).lineLimit(1).font(.caption.weight(.semibold)).foregroundStyle(Ink.mint)
                    Spacer()
                    if active { Image(systemName:"return").foregroundStyle(Ink.quiet) }
                }
                excerpt(hit.excerpt.safeDisplay).font(.system(size:12,design:.monospaced))
                    .lineLimit(3).multilineTextAlignment(.leading).foregroundStyle(Ink.white)
            }.padding(.horizontal,11).padding(.vertical,9)
                .background(active ? Ink.highlight : Color.clear,in:RoundedRectangle(cornerRadius:7))
                .contentShape(Rectangle())
        }.disabled(search.alternate.contains(hit.id.source))
            .accessibilityLabel(Text(verbatim:name + ", " + hit.excerpt.safeDisplay))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
    private var empty: String {
        if search.query.utf16.count > 512 { return "Search up to 512 characters." }
        if search.included.isEmpty { return "Choose a session to search." }
        if !search.valid { return "Find text in open terminals or select a single line to follow it here." }
        if !search.pending.isEmpty { return "Searching retained output…" }
        if search.mode == .live { return "Waiting for a matching line…" }
        return "Try different text or include more sessions."
    }
    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing:2) {
                    ForEach(search.results) { hit in row(hit).id(hit.id) }
                    Color.clear.frame(height:1).id("end")
                }.padding(6)
            }
            .background(ScrollObserver { up in
                if up { search.reading = true }
                else { search.reading = false; search.unread = 0 }
            })
            .onChange(of:search.results.last?.id) { _,last in
                if last != nil && search.mode == .live && !search.reading { proxy.scrollTo("end",anchor:.bottom) }
            }
            .onChange(of:scrollTarget) { _,id in if let id { proxy.scrollTo(id) } }
            .onChange(of:search.generation) { _,_ in scrollTarget = nil }
            .onChange(of:scrollEnd) { _,_ in proxy.scrollTo("end",anchor:.bottom) }
        }
    }
    var body: some View {
        VStack(spacing:0) {
            VStack(alignment:.leading,spacing:9) {
                controls
                HStack(spacing:7) {
                    if search.mode == .live { Circle().fill(Ink.live).frame(width:6,height:6) }
                    Text(search.valid ? search.summary : "Find across sessions").fontWeight(.medium)
                    Spacer(minLength:0)
                    scope
                }.accessibilityElement(children:.contain)
                notices
            }.padding(12)
            Divider()
            if search.results.isEmpty {
                Text(empty).multilineTextAlignment(.center).foregroundStyle(Ink.quiet)
                    .padding(18).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else { list }
            Divider()
            HStack {
                Text(mode).fontWeight(.medium).foregroundStyle(search.mode == .live ? Ink.live : Ink.quiet)
                    .accessibilityLabel("\(mode), \(search.summary)")
                Spacer()
                if search.unread > 0 {
                    Button("\(search.unread) new \(search.unread == 1 ? "match" : "matches") ↓") {
                        search.reading = false
                        search.unread = 0
                        scrollEnd.toggle()
                    }.foregroundStyle(Ink.mint).fontWeight(.semibold)
                } else {
                    Text("↑ ↓ Move    ↩ Open    esc Close").foregroundStyle(Ink.quiet)
                }
            }.font(.caption).padding(.horizontal,12).frame(height:31)
        }.font(.system(size:12)).buttonStyle(.plain).background(Ink.panel)
            .onChange(of:search.mode) { _,_ in
                AccessibilityNotification.Announcement(mode + ", " + search.summary).post()
            }
            .onChange(of:search.selected) { _,id in
                if let id { AccessibilityNotification.Announcement(search.label(id.source) + ", " + search.summary).post() }
            }
            .onExitCommand { search.close() }
            .onDisappear { search.editing = false }
    }
}

// Only user-driven scrolling should detach Follow from the tail. Layout changes
// and incoming rows also move the scroll range, so don't infer intent from height.
private struct ScrollObserver: NSViewRepresentable {
    let moved: (Bool) -> Void
    final class Probe: NSView {
        var moved: ((Bool) -> Void)?
        override func viewDidMoveToWindow() {
            NotificationCenter.default.removeObserver(self)
            guard window != nil else { return }
            NotificationCenter.default.addObserver(self,selector:#selector(scrolled(_:)),name:NSScrollView.didLiveScrollNotification,object:nil)
        }
        @objc func scrolled(_ note: Notification) {
            guard let scroll = note.object as? NSScrollView, scroll.window === window,
                  bounds.contains(convert(NSPoint(x:scroll.bounds.midX,y:scroll.bounds.midY),from:scroll)),
                  let document = scroll.documentView else { return }
            moved?(scroll.documentVisibleRect.maxY < document.bounds.maxY - 3)
        }
    }
    func makeNSView(context: Context) -> Probe { Probe() }
    func updateNSView(_ view: Probe, context: Context) { view.moved = moved }
}

// Use the field editor's command delegate so navigation never reaches the PTY.
private struct QueryField: NSViewRepresentable {
    let search: SessionSearch
    let request: Int
    let move: (Int) -> Void
    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil { (delegate as? Coordinator)?.requestFocus(self) }
        }
    }
    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var field: QueryField
        var lastRequest = -1
        init(_ field: QueryField) { self.field = field }
        // SwiftUI can update the field before mounting it in the split.
        // A request is consumed only when AppKit has installed its editor.
        func requestFocus(_ view: Field) {
            let request = field.request
            guard request != lastRequest, view.window != nil else { return }
            DispatchQueue.main.async { [weak self,weak view] in
                guard let self, let view, let window = view.window, self.lastRequest != request else { return }
                let search = self.field.search
                guard search.visible, search.editing, search.focusRequest == request,
                      window.makeFirstResponder(view), view.currentEditor() != nil else { return }
                self.lastRequest = request
                view.selectText(nil)
            }
        }
        func controlTextDidBeginEditing(_ note: Notification) {
            field.search.beginEditing()
            if let editor = (note.object as? NSTextField)?.currentEditor() as? NSTextView {
                editor.isAutomaticTextReplacementEnabled = false
                editor.isAutomaticQuoteSubstitutionEnabled = false
                editor.isAutomaticDashSubstitutionEnabled = false
                editor.isAutomaticSpellingCorrectionEnabled = false
                editor.isContinuousSpellCheckingEnabled = false
            }
        }
        func controlTextDidEndEditing(_ note: Notification) { field.search.editing = false }
        func controlTextDidChange(_ note: Notification) {
            if let view = note.object as? NSTextField { field.search.edit(view.stringValue) }
        }
        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): field.move(-1)
            case #selector(NSResponder.moveDown(_:)): field.move(1)
            case #selector(NSResponder.insertNewline(_:)):
                let search = field.search
                if let hit = search.results.first(where:{ $0.id == search.selected }) ?? search.results.first { search.jump(hit) }
            case #selector(NSResponder.cancelOperation(_:)): field.search.close()
            default: return false
            }
            return true
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.placeholderString = "Find across sessions"
        field.setAccessibilityLabel("Find across sessions")
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        return field
    }
    func updateNSView(_ field: Field, context: Context) {
        let coordinator = context.coordinator
        coordinator.field = self
        if field.stringValue != search.query { field.stringValue = search.query }
        coordinator.requestFocus(field)
    }
}
