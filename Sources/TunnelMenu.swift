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

@MainActor final class TunnelMenu:NSObject,NSPopoverDelegate {
    static let shared = TunnelMenu()
    private let manager = TunnelManager.shared
    private let monitor = NWPathMonitor()
    private var item:NSStatusItem?
    private var open:OpenWindowAction?
    private enum Destination { case forwarding(UUID?) }
    private var pending:Destination?
    private let panel = TunnelPanelState(.shared)
    private let popover = NSPopover()
    private let clock = NSWorkspace.shared.notificationCenter

    func start() {
        popover.behavior = .transient
        popover.delegate = self
        manager.event = { id,event in TunnelAlerts.shared.post(id,event) }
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
        if case .forwarding(let id) = pending {
            pending = nil
            navigate(tabs,id)
        }
    }
    private func navigate(_ tabs:Tabs,_ id:UUID?) {
        if let id { tabs.showTunnel(id) }
        else { tabs.selected = "Port forwarding" }
    }
    func show(_ id:UUID?) {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps:true)
        let work = AppDelegate.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        let ownerID = id.flatMap { manager.runs[$0]?.owner }
        let owner = work.first { $0.workspaceID == ownerID }
        let visible = work.filter { $0.isForeground && $0.window != nil }
        if let tabs = owner ?? visible.first(where:{ $0.window?.isKeyWindow == true }) ?? visible.first {
            let window = tabs.switcher?.active.window ?? tabs.window
            tabs.switcher?.activate(tabs)
            navigate(tabs,id)
            window?.deminiaturize(nil)
            window?.makeKeyAndOrderFront(nil)
        } else {
            pending = .forwarding(id)
            open?(id:"workspace")
        }
    }
    private func refresh() {
        panel.reload(keepOrder:popover.isShown)
        guard !panel.entries.isEmpty else {
            popover.performClose(nil)
            if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
            return
        }
        if item == nil {
            item = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            item?.button?.target = self
            item?.button?.action = #selector(togglePanel)
        }
        let count = manager.runs.values.filter { $0.running }.count
        let warning = manager.runs.values.contains { $0.attention != nil || $0.needsReply }
        let reconnecting = manager.runs.values.contains { $0.recovering }
        let label = "Shurongo tunnels · \(count) connected" + (warning ? " · Needs attention" : reconnecting ? " · Reconnecting" : "")
        let symbol = warning ? "exclamationmark.circle" : reconnecting ? "arrow.clockwise" : "cable.connector.horizontal"
        item?.button?.image = NSImage(systemSymbolName:symbol,accessibilityDescription:label)
        item?.button?.imagePosition = .imageLeading
        item?.button?.title = count > 0 ? " \(count)" : ""
        item?.button?.toolTip = label
        item?.button?.setAccessibilityLabel(label)
    }
    @objc private func togglePanel() {
        if popover.isShown { popover.performClose(nil); return }
        refresh()
        guard let button = item?.button else { return }
        let controller = NSHostingController(rootView:TunnelPanel(state:panel) { [weak self] id in self?.show(id) })
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        popover.contentViewController?.view.window?.makeKey()
    }
    func popoverDidClose(_ notification:Notification) {
        popover.contentViewController = nil
    }
}
