#if OLONGHON_WORKSPACE
import SwiftUI

/// Own the polling state, never the window, terminals or agent session.
/// Multiple windows on the same project share one SSH poll per server.
@MainActor final class SecurityBackground:NSObject {
    static let shared=SecurityBackground()
    private var watches=[UUID:SecurityWatch]()
    private var owners=[UUID:Set<UUID>]()
    private var item:NSStatusItem?
    private var openWindow:OpenWindowAction?
    private var pending=[UUID:UUID]()
    private var activity:NSObjectProtocol?
    private let showMenu:Bool
    init(showMenu:Bool=true) { self.showMenu=showMenu }

    var running:Bool { watches.values.contains { $0.watching } }
    func hasWatch(_ project:UUID)->Bool { watches[project]?.watching==true }
    func isLast(_ project:UUID)->Bool { owners[project]?.count==1 }

    func attach(_ project:UUID,owner:UUID,make:@MainActor ()->SecurityWatch = { SecurityWatch() })->SecurityWatch {
        owners[project,default:[]].insert(owner)
        if let watch=watches[project] { return watch }
        let watch=make()
        watches[project]=watch
        watch.changed={ [weak self, weak watch] in
            guard let self, let watch, self.watches[project] === watch else { return }
            if !watch.watching && self.owners[project]==nil {
                // Finish publishing the final reading (including a connection-loss
                // notice) before clearing the session. A window can reopen meanwhile.
                Task { @MainActor [weak self,weak watch] in
                    guard let self,let watch,self.watches[project] === watch,
                          self.owners[project]==nil,!watch.watching else { return }
                    self.remove(project)
                }
            }
            self.refresh()
        }
        return watch
    }

    func detach(_ project:UUID,owner:UUID,windowClosed:Bool) {
        guard owners[project]?.remove(owner) != nil,owners[project]?.isEmpty==true else { return }
        owners[project]=nil
        if windowClosed, let watch=watches[project],watch.watching {
            watch.discardManualChecks()
        } else { remove(project) }
        refresh()
    }
    private func remove(_ project:UUID) {
        let watch=watches.removeValue(forKey:project)
        watch?.changed=nil
        watch?.close()
        pending[project]=nil
    }
    func quit() {
        for project in Array(watches.keys) { remove(project) }
        owners.removeAll()
        refresh()
    }

    func register(_ tabs:Tabs,_ action:OpenWindowAction) {
        openWindow=action
        if let project=tabs.projectID,let host=pending.removeValue(forKey:project) {
            tabs.security.selected=host
            tabs.selected="Security"
        }
    }
    func open(session:UUID,host:UUID) {
        guard let project=watches.first(where:{ $0.value.session==session })?.key else { return }
        show(project,host)
    }
    private func show(_ project:UUID,_ host:UUID) {
        guard ProjectStore.shared.find(project) != nil else { return }
        NSApp.activate(ignoringOtherApps:true)
        let work=AppDelegate.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        if let tabs=work.first(where:{ $0.projectID==project }),
           let window=tabs.switcher?.active.window ?? tabs.window {
            tabs.switcher?.activate(tabs)
            tabs.security.selected=host
            tabs.selected="Security"
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        } else {
            pending[project]=host
            openWindow?(id:"project",value:ProjectWindow(id:project))
        }
    }

    private struct Destination {
        let project,host:UUID
        let watch:UUID
    }
    @objc private func choose(_ sender:NSMenuItem) {
        guard let destination=sender.representedObject as? Destination,
              let watch=watches[destination.project],watch.session==destination.watch else { return }
        if sender.tag==1 { watch.stop(destination.host) }
        else { show(destination.project,destination.host) }
    }

    private func refresh() {
        guard showMenu else { return }
        guard running else {
            if let item { NSStatusBar.system.removeStatusItem(item); self.item=nil }
            if let activity { ProcessInfo.processInfo.endActivity(activity); self.activity=nil }
            return
        }
        if activity==nil {
            activity=ProcessInfo.processInfo.beginActivity(options:[.userInitiatedAllowingIdleSystemSleep],
                reason:"Run the security checks requested in Shurongo")
        }
        if item==nil { item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength) }
        let menu=NSMenu()
        menu.addItem(withTitle:"Shurongo Security",action:nil,keyEquivalent:"")
        var attention=false, count=0
        for project in watches.keys.sorted(by:{ $0.uuidString < $1.uuidString }) {
            guard let watch=watches[project] else { continue }
            for server in watch.servers.values.sorted(by:{ $0.target.host.title < $1.target.host.title }) where server.interval != nil {
                let review=server.needsReview || server.history.gaps>0
                attention = attention || review
                count+=1
                let name=ProjectStore.shared.find(project)?.name ?? "Project"
                let destination=Destination(project:project,host:server.target.id,watch:watch.session)
                menu.addItem(.separator())
                let title=name+" · "+server.target.host.title+" · "+server.target.env.rawValue
                let entry=menu.addItem(withTitle:title,action:#selector(choose(_:)),keyEquivalent:"")
                entry.target=self
                entry.representedObject=destination
                entry.image=NSImage(systemSymbolName:review ? "exclamationmark.triangle" : "shield",accessibilityDescription:nil)
                let stop=menu.addItem(withTitle:"Stop watching",action:#selector(choose(_:)),keyEquivalent:"")
                stop.target=self
                stop.tag=1
                stop.representedObject=destination
                stop.indentationLevel=1
            }
        }
        let title="Shurongo Security · \(count) watching"+(attention ? " · Needs review" : "")
        item?.button?.image=NSImage(systemSymbolName:attention ? "exclamationmark.shield" : "checkmark.shield",accessibilityDescription:title)
        item?.button?.toolTip=title
        item?.menu=menu
    }
}
#endif
