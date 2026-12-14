import SwiftUI
import Network

// Keep the window weak so that a background tunnel never retains a workspace.
struct WorkspaceWindow:NSViewRepresentable {
    let tabs:Tabs
    final class Probe:NSView {
        weak var tabs:Tabs?
        private let guardClose = WorkspaceCloseGuard()
        override func viewWillMove(toWindow newWindow:NSWindow?) {
            if let window,window !== newWindow,window.delegate === guardClose {
                window.delegate = guardClose.original
            }
            super.viewWillMove(toWindow:newWindow)
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            tabs?.window = window
            DispatchQueue.main.async { [weak self] in
                guard let self,let window = self.window,window.delegate !== self.guardClose else { return }
                self.guardClose.original = window.delegate
                self.guardClose.projects = self.tabs?.switcher
                window.delegate = self.guardClose
            }
        }
    }
    func makeNSView(context:Context) -> Probe { let view = Probe(); view.tabs = tabs; return view }
    func updateNSView(_ view:Probe,context:Context) {
        if view.tabs !== tabs {
            view.tabs?.window = nil
            view.tabs = tabs
        }
        tabs.window = view.window
    }
}

// SwiftUI remains responsible for the window's lifecycle. Ask once for all
// work in this window, including hidden projects, then honor its own veto.
final class WorkspaceCloseGuard:NSObject,NSWindowDelegate {
    nonisolated(unsafe) weak var original:NSWindowDelegate?
    weak var projects:ProjectSwitcher?
    nonisolated override func responds(to selector:Selector!) -> Bool {
        super.responds(to:selector) || original?.responds(to:selector) == true
    }
    nonisolated override func forwardingTarget(for selector:Selector!) -> Any? {
        if let original,original.responds(to:selector) { return original }
        return super.forwardingTarget(for:selector)
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        if let messages = projects?.windowWarnings,!messages.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Close this window and its workspaces?"
            alert.informativeText = messages.joined(separator:"\n\n")
            alert.addButton(withTitle:"Keep open")
            alert.addButton(withTitle:"Close window")
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
        }
        return original?.windowShouldClose?(sender) ?? true
    }
}

@MainActor final class TunnelMenu:NSObject,NSMenuDelegate {
    static let shared = TunnelMenu()
    private let manager = TunnelManager.shared
    private let monitor = NWPathMonitor()
    private var item:NSStatusItem?
    private var open:OpenWindowAction?
    private var pending:UUID?
    private let menu = NSMenu()
    private var tracking = false
    private let clock = NSWorkspace.shared.notificationCenter

    func start() {
        menu.delegate = self
        menu.autoenablesItems = false
        manager.changed = { [weak self] in self?.refresh() }
        clock.addObserver(self,selector:#selector(sleeping(_:)),name:NSWorkspace.willSleepNotification,object:nil)
        clock.addObserver(self,selector:#selector(awake(_:)),name:NSWorkspace.didWakeNotification,object:nil)
        manager.network(false)
        monitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async { self?.manager.network(path.status == .satisfied) }
        }
        monitor.start(queue:DispatchQueue(label:"shurongo.tunnel.network"))
        refresh()
    }
    @objc private func sleeping(_ notification:Notification) { manager.sleep() }
    @objc private func awake(_ notification:Notification) {
        manager.network(monitor.currentPath.status == .satisfied)
        manager.wake()
    }
    func register(_ tabs:Tabs,_ action:OpenWindowAction) {
        open = action
        if let pending { self.pending = nil; tabs.showTunnel(pending) }
    }
    private func show(_ id:UUID) {
        NSApp.activate(ignoringOtherApps:true)
        let work = AppDelegate.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        let owner = work.first { $0.workspaceID == manager.runs[id]?.owner }
        let visible = work.filter { $0.isForeground && $0.window != nil }
        if let tabs = owner ?? visible.first(where:{ $0.window?.isKeyWindow == true }) ?? visible.first {
            let window = tabs.switcher?.active.window ?? tabs.window
            tabs.switcher?.activate(tabs)
            tabs.showTunnel(id)
            window?.deminiaturize(nil)
            window?.makeKeyAndOrderFront(nil)
        } else {
            pending = id
            open?(id:"workspace")
        }
    }
    private var listed:[Tunnel] {
        let saved = manager.saved()
        return (saved.filter { $0.pinned == true || manager.runs[$0.id] != nil } +
                manager.runs.values.map(\.tunnel).filter { run in !saved.contains { $0.id == run.id } })
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
    private func refresh() {
        guard !tracking else { return }
        guard !listed.isEmpty else {
            if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            item?.menu = menu
        }
        let count = manager.runs.values.filter { $0.active }.count
        let warning = manager.runs.values.contains { $0.attention != nil || $0.needsReply }
        let label = "Shurongo · \(count) active tunnels" + (warning ? " · Needs attention" : "")
        let symbol = warning ? "exclamationmark.circle" : "arrow.left.arrow.right"
        item?.button?.image = NSImage(systemSymbolName:symbol,accessibilityDescription:label)
        item?.button?.imagePosition = .imageLeading
        item?.button?.title = count > 0 ? " \(count)" : ""
        item?.button?.toolTip = label
        item?.button?.setAccessibilityLabel(label)
    }
    func menuWillOpen(_ menu:NSMenu) { tracking = true }
    func menuDidClose(_ menu:NSMenu) {
        tracking = false
        DispatchQueue.main.async { self.refresh() }
    }
    func menuNeedsUpdate(_ menu:NSMenu) {
        menu.removeAllItems()
        menu.addItem(.sectionHeader(title:"Shurongo tunnels"))
        for tunnel in listed {
            let id = tunnel.id
            let run = manager.runs[id]
            let title = tunnel.title+"  ·  "+(run?.status ?? "Stopped")
            let row = NSMenuItem(title:title,action:nil,keyEquivalent:"")
            row.image = NSImage(systemSymbolName:run?.running == true ? "checkmark.circle" : "circle",accessibilityDescription:nil)
            let detail = NSMenu()
            detail.autoenablesItems = false
            row.submenu = detail
            menu.addItem(row)
            func info(_ text:String) {
                let item = NSMenuItem(title:text,action:nil,keyEquivalent:"")
                item.isEnabled = false
                detail.addItem(item)
            }
            info(tunnel.listenerLabel+" → "+tunnel.destinationLabel)
            if let status = run?.detail { info(status) }
            if let check = run?.report { info(check.label+" · "+check.date.formatted(date:.abbreviated,time:.standard)) }
            detail.addItem(.separator())
            if tunnel.rule.kind != .remote {
                add(detail,"Copy local address","doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tunnel.endpoint,forType:.string)
                }
            }
            if let run,run.active {
                if run.running && tunnel.checksMySQL {
                    add(detail,run.checking ? "Checking…" : "Check MySQL","cylinder",enabled:!run.checking) {
                        self.manager.check(id)
                    }
                }
                add(detail,"Stop","stop.circle") {
                    if self.manager.runs[id] === run { self.manager.stop(id) }
                }
            } else if run?.attention == .login || run?.attention == .trust {
                add(detail,"Sign in with Shurongo…","person.crop.circle") { self.show(id) }
            } else {
                let verb = run == nil ? "Start" : "Retry"
                let once = tunnel.keepRunning != true
                add(detail,once ? verb+" and keep running until quit" : verb,"play.circle") {
                    self.manager.start(tunnel,owner:nil,untilQuit:once)
                }
            }
            add(detail,"Show in Shurongo","macwindow") { self.show(id) }
        }
        menu.addItem(.separator())
        add(menu,"Quit Shurongo","power") { NSApp.terminate(nil) }
    }
    private func add(_ menu:NSMenu,_ title:String,_ symbol:String,enabled:Bool = true,perform:@escaping ()->Void) {
        let item = NSMenuItem(title:title,action:#selector(invoke(_:)),keyEquivalent:"")
        item.image = NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
        item.representedObject = perform
        item.isEnabled = enabled
        item.target = self
        menu.addItem(item)
    }
    @objc private func invoke(_ sender:NSMenuItem) { (sender.representedObject as? ()->Void)?() }
}
