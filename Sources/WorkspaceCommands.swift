#if SHURONGO_STUDIO
import ShurongoStudio
#endif
import SwiftUI

private struct WorkspaceKey:FocusedValueKey { typealias Value = Tabs }
extension FocusedValues {
    var shurongoWorkspace:Tabs? {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

private struct ComposeCommand: View {
    @ObservedObject var pane:Session
    @ObservedObject var tabs:Tabs
    var body:some View {
        Button(tabs.draftTarget == pane.id ? "Close Composer" : "Compose Command…") {
            tabs.compose(pane)
        }.keyboardShortcut("j").disabled(pane.phase != .connected || tabs.palette)
    }
}

private struct TerminalSearchCommands: View {
    @ObservedObject var tabs: Tabs
    var body: some View {
        Button("Find Across Sessions…") { tabs.search.open() }
            .keyboardShortcut("f",modifiers:[.command,.shift]).disabled(tabs.sessions.isEmpty || tabs.draftTarget != nil)
        if let pane = tabs.search.selectedPane {
            Button("Next Terminal") { tabs.stepTerminal(1) }
                .keyboardShortcut(.tab,modifiers:.control).disabled(tabs.sessions.count < 2)
            Button("Previous Terminal") { tabs.stepTerminal(-1) }
                .keyboardShortcut(.tab,modifiers:[.control,.shift]).disabled(tabs.sessions.count < 2)
            if let other = tabs.partner(pane) {
                Button("Focus Other Pane") { tabs.selectTerminal(other) }
                    .keyboardShortcut("]",modifiers:[.option,.command])
                Button(tabs.expandedPane ? "Restore Split" : "Maximize Pane") { tabs.toggleExpandedPane() }
                    .keyboardShortcut(.return,modifiers:[.command,.shift])
            }
            if pane.dormant == nil {
                ComposeCommand(pane:pane,tabs:tabs)
                #if canImport(SwiftTerm)
                if let studio=pane.native {
                    Button("Select Last Output") {
                        if !studio.selectSemanticCommandOutput() { NSSound.beep() }
                    }.keyboardShortcut("o",modifiers:[.command,.shift]).disabled(tabs.draftTarget != nil)
                    Button("Previous Prompt") {
                        if let row=studio.previousSemanticPromptRow() { studio.scrollTo(row:row) }
                    }.keyboardShortcut(.upArrow,modifiers:[.command,.option])
                    Button("Next Prompt") {
                        if let row=studio.nextSemanticPromptRow() { studio.scrollTo(row:row) }
                        else { studio.scroll(toPosition:1) }
                    }.keyboardShortcut(.downArrow,modifiers:[.command,.option])
                }
                #endif
                Menu("Terminal Text Size") {
                    Button("Larger") { pane.zoomText(1) }.keyboardShortcut("=")
                    Button("Smaller") { pane.zoomText(-1) }.keyboardShortcut("-")
                    Button("Reset to Settings") { pane.zoomText(0) }.keyboardShortcut("0")
                }
            }
        }
        Button("Reopen Closed Tab") { tabs.reopenTab() }
            .keyboardShortcut("t",modifiers:[.command,.shift]).disabled(tabs.closedTabs.isEmpty)
        if tabs.projectID != nil {
            Button("Close Project") { tabs.switcher?.requestClose(tabs) }
        }
        if let pane = tabs.search.selectedPane { FollowSelectionCommand(pane:pane) }
    }
}

private struct FollowSelectionCommand: View {
    @ObservedObject var pane: Session
    var body: some View {
        Button("Follow Selection Across Sessions") { pane.owner?.search.followSelection(pane) }
            .keyboardShortcut("l",modifiers:[.command,.shift]).disabled(!pane.canFollow || pane.closed)
    }
}

#if SHURONGO_STUDIO
extension Tabs {
    func openStudio() {
        if !StudioWorkspace.revealIfOpen() { selected = "Studio" }
    }
}
#endif

struct WorkspaceCommands:Commands {
    #if SHURONGO_STUDIO
    @FocusedValue(\.studioActions) private var studioActions
    #endif
    @FocusedValue(\.shurongoWorkspace) private var workspace
    @Environment(\.openWindow) private var openWindow
    var body:some Commands {
        CommandGroup(replacing:.appInfo) {
            Button("About Shurongo") { openWindow(id:"about") }
            Button("Check for Updates…") {
                openWindow(id:"updates")
                if UpdateInstaller.shared.target == nil { Task { await UpdateCenter.shared.check(manual:true) } }
            }
        }
        CommandGroup(replacing:.appSettings) {
            #if OLONGHON_WORKSPACE
            Button("Notification Settings…") {
                SecurityChannels.shared.project=workspace?.projectID
                openWindow(id:"notification-settings")
            }
            Button("Project MCP Settings…") { workspace?.showMCPSettings = true }.disabled(workspace?.projectID == nil)
            #endif
            Button("Usage & Privacy…") { openWindow(id:"usage") }
            Button("Terminal Settings…") { openWindow(id:"terminal-settings") }.keyboardShortcut(",")
        }
        CommandMenu("Workspace") {
            Button("Command Palette…") { workspace?.palette = true }
                .keyboardShortcut("k").disabled(workspace == nil)
            if let workspace { TerminalSearchCommands(tabs:workspace) }
            Button("Projects") { workspace?.selected = "Projects" }.disabled(workspace == nil)
            Button("New Project…") { workspace?.editingProject = Project(name:"") }.disabled(workspace == nil)
            Button("Save Layout as Project…") { workspace?.saveProject = true }.disabled(workspace == nil)
            Button("New Local Shell") { workspace?.newLocalTab() }
                .keyboardShortcut(workspace?.selected == "Studio" ? nil:KeyboardShortcut("t")).disabled(workspace == nil)
            #if SHURONGO_STUDIO
            if let studioActions {
                Menu("Studio") { studioActions }
            } else {
                Button("Open Studio Workspace") { workspace?.openStudio() }
                    .keyboardShortcut("o",modifiers:[.option,.command]).disabled(workspace == nil)
            }
            #endif
            Button("New Studio Shell") { workspace?.newLocalTab(studio:true) }
                .keyboardShortcut("t",modifiers:[.command,.option]).disabled(workspace == nil)
            Button("New Persistent Studio…") { workspace?.confirmPersistentStudio() }.disabled(workspace == nil)
            Divider()
            ForEach(Array(Tabs.destinations.enumerated()),id:\.offset) { index,title in
                Button(title) { workspace?.selected = title }
                    .keyboardShortcut(workspace?.selected == "Studio" ? nil:KeyboardShortcut(KeyEquivalent(Character(String(index+1)))))
                    .disabled(workspace == nil)
            }
            Divider()
            Button("Toggle Sidebar") { workspace?.railVisible.toggle() }
                .keyboardShortcut("s",modifiers:[.control,.command]).disabled(workspace == nil)
            Menu("Appearance") {
                Picker("Mode",selection:Binding(get:{ Appearance.shared.mode },set:{ Appearance.shared.setMode($0) })) {
                    ForEach(Appearance.Mode.displayOrder,id:\.self) { mode in
                        Label(mode.title,systemImage:mode.symbol).tag(mode)
                    }
                }.pickerStyle(.inline)
                Divider()
                ForEach(WorkspaceTheme.allCases,id:\.self) { theme in
                    Button(theme.rawValue) { Appearance.shared.select(theme) }
                }
            }
        }
        CommandGroup(replacing:.help) {
            Button("Get Started") {
                workspace?.switcher?.home()
                workspace?.switcher?.active.selected = "Get started"
            }.disabled(workspace == nil)
            Button("About Shurongo") { openWindow(id:"about") }
            Button("Shurongo Guide") { openWindow(id:"guide") }
                .keyboardShortcut("/",modifiers:[.command,.shift])
        }
    }
}

struct QuickGuide:View {
    private func topic(_ title:String,_ symbol:String,_ text:String) -> some View {
        HStack(alignment:.top,spacing:14) {
            Image(systemName:symbol).font(.system(size:17)).foregroundStyle(Ink.mint)
                .frame(width:38,height:38).surface(11,color:Ink.highlight)
            VStack(alignment:.leading,spacing:6) {
                Text(title).font(.headline)
                Text(text).font(.system(size:14)).foregroundStyle(Ink.quiet).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            }
            Spacer(minLength:0)
        }.padding(16).surface()
    }
    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:12) {
                Text("Shurongo guide").pageTitle()
                topic("Search   ⌘K","magnifyingglass","Click Search under the workspace name to find projects, connections and commands. Use ↑ and ↓ to choose a result, Return to open it or Escape to cancel. Hover over a control to see its action.")
                topic("Terminal   ⌘T","terminal","Open a local shell with ⌘T. Try Studio with ⌥⌘T for a Git prompt and inline hints. Select the last output with ⇧⌘O and copy with ⌘C. In Terminal Settings (⌘,), choose a theme or apply the Slate preset. SSH uses the server’s own shell and history.")
                topic("Compose   ⌘J","square.and.pencil","In a connected terminal, draft a command on your Mac. Tab completes a suggestion. Return inserts the line for you to review before you run it. Remember in this tab keeps drafts in memory until disconnect. Leave it off for private commands.")
                topic("Connections   ⌘1","server.rack","Choose New connection for SSH, SFTP or Amazon S3. For a one-time terminal, paste user@host:port into Quick SSH. Confirm a new server’s fingerprint with its administrator before trusting it.")
                topic("Projects","rectangle.3.group","Save related terminals, file locations and tunnels together. From Overview, choose Start workspace to review what to connect. Disconnecting keeps a saved terminal in place. Use ••• beside the project name to edit or close it. Switch projects at the top left to keep work running.")
                #if OLONGHON_WORKSPACE
                topic("Security","checkmark.shield","Choose a Linux server and run a read-only check. Always On installs a scheduled watch on the server so it can alert you when your Mac is offline. Mac monitoring continues after you close the window while Shurongo is running and your Mac is awake. Open the menu bar shield to review or stop watches. Open Change history for saved comparisons. Choose Alert rules for SSH failures and usage limits. Enable Record metrics for background history. Use Channels to set up phone alerts or review pending deliveries. No AI client is needed.")
                topic("Monitor","waveform.path.ecg","Choose a Linux server in your project. Refresh once or start live readings over SSH. Sort processes by CPU or memory. Ask about this server opens a draft in Agents. Sending it requests a separate reading under your project rules.")
                topic("Agent chats","bubble.left.and.bubble.right","Use + for a separate issue. Choose the clock to search history. Save chat keeps an encrypted copy on this Mac. Temporary chats close when you quit. Check Include history before sending a follow-up.")
                topic("Agents","person.2","Choose Claude Code or Codex in a project. Review saved SSH hosts under Action permissions. Start with a read such as uptime. Use Allow, Ask or Block for each environment. Olonghon applies these rules to Shurongo tools in linked chats. Results go to your AI provider. Revoke access stops further requests. Review decisions in Activity log.")
                #endif
                topic("Account & backup   ⌘7","person.crop.circle","At the bottom of the sidebar, choose Account to export or restore an encrypted backup. You can use local backups without signing in.")
                topic("Snippets   ⌘K","chevron.left.forwardslash.chevron.right","Choose Snippets and try a command like tail -n {{lines:number}} {{file}}. Fill in the values and review the terminal and server. Insert at an empty prompt and press Return in that terminal when ready. Keep secrets out of saved snippets.")
                topic("Production terminals","terminal","Edit a saved SSH host and set Environment to Production. New sessions ask before pasting text with line breaks. Change this in Terminal Settings.")
                topic("Find across sessions   ⇧⌘F","rectangle.on.rectangle","Search open terminals in this window. Select a single-line ID and press ⇧⌘L to follow new matches. Use ↑ and ↓ in the search field and press Return to open the original line. Press Escape in the panel to clear it. ⌘F searches one terminal.")
                topic("Choose an identity   ⌘2","key","Link an existing private key, paste a key or generate one. Keep passphrase protection on. Never send your private key to a server.")
                topic("Create a tunnel   ⌘3","arrow.left.arrow.right","Enter a server or select a saved host. Choose Save & Start, then use the local address in your database app. Enable Keep running after window closes to manage it from the menu bar.")
                topic("Recover a tunnel","arrow.clockwise","Enable Reconnect after network loss to retry the same port up to five times. Reopen your database client connection after a drop. For a local tunnel, select MySQL under Manual destination check and click the waveform icon to test for a greeting.")
                topic("Activity log   ⌘5","clock.arrow.circlepath","Choose Failed to find errors. Expand a row for the full target and timestamp. Export saves just the visible events. Use the sliders button to pause recording or clear the log.")
                topic("Share files   ⌘6","arrow.left.arrow.right","Create a code for each send. In Receive, paste a trusted code and click Download. Start more transfers while others run. Keep both apps open until they finish.")
                topic("SFTP with a password","lock","Choose Connections → New connection → SFTP → Password. Enter your server address, username and password, then choose Save & Connect. Verify new fingerprints with your server administrator.")
                topic("Edit text files","square.and.pencil","In Files, choose New → New file or double-click a local or SFTP text file. Use ⌘F to find text and ⌘S to save. Right-click → Open With sends a temporary copy to another app. Save and close it there, then review and save here.")
                topic("Browse and transfer files   ⌘4","folder","Choose Locations to open S3, SFTP or a project folder. Use + to open another pair of panes. Select files or folders with ⌘-click or ⌘A. Check hidden items and the destination. Use Transfers to pause, stop or review work across projects.")
                topic("Appearance",Appearance.shared.mode.symbol,"Click the icon beside Account. Choose the sun for Light, the moon for Dark or the display for System. System follows macOS using your preferred light and dark themes.")
                topic("First launch on another Mac","macwindow","Open Shurongo from Applications. If macOS can’t verify the developer and you trust this copy, choose System Settings → Privacy & Security → Open Anyway next to Shurongo. Confirm when prompted. Stop if macOS reports malware or damage.")
                topic("Check for updates","arrow.down.circle","Choose Shurongo → Check for Updates for release notes and daily checks. Update Now downloads in the background. Choose Install & Restart when ready and let Shurongo reopen automatically. This works even if you installed with Homebrew.")
                topic("Before you close","exclamationmark.triangle","Closing the workspace ends terminals and their forwards. Saved tunnels with Keep running enabled stay in the menu bar until stopped or you quit. Saved file transfers reopen paused. Reconnect in Files and open Transfers to resume. Share sessions end when you quit.")
            }.padding(24)
        }.frame(minWidth:490,minHeight:400).background(Ink.canvas).foregroundStyle(Ink.white)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
    }
}

// Track active work without retaining closed windows.
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
    static var upgradeOnQuit = false
    static let workspaces = NSMapTable<Tabs,Transfers>.weakToWeakObjects()
    private var systemAppearance:NSKeyValueObservation?
    func applicationDidFinishLaunching(_ notification:Notification) {
        #if !STUDIO_PREVIEW
        TunnelMenu.shared.start()
        #if OLONGHON_WORKSPACE
        SecurityChannels.shared.resume()
        #endif
        #endif
    }
    func applicationWillFinishLaunching(_ notification:Notification) {
        #if !STUDIO_PREVIEW
        if Bundle.main.bundleURL.pathExtension == "app" {
            TunnelAlerts.shared.install { id in TunnelMenu.shared.show(id) }
        }
        #endif
        // Observe the app, not a window whose color scheme the workspace can override.
        followSystemAppearance()
        systemAppearance = NSApp.observe(\.effectiveAppearance,options:[.new]) { [weak self] _,_ in
            Task { @MainActor in self?.followSystemAppearance() }
        }
    }
    private func followSystemAppearance() {
        let dark = NSApp.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua
        Appearance.shared.systemChanged(dark:dark)
    }
    func applicationDidBecomeActive(_ notification:Notification) {
        followSystemAppearance()
    }
    func applicationWillTerminate(_ notification:Notification) {
        #if SHURONGO_STUDIO
        StudioWorkspace.stop()
        #endif
        #if !STUDIO_PREVIEW
        #if OLONGHON_WORKSPACE
        WorkspaceInvestigation.shared.revoke()
        SecurityBackground.shared.quit()
        #endif
        ProjectStore.shared.quit()
        TunnelManager.shared.quit()
        ActivityLog.shared.flush()
        UpdateInstaller.shared.cancel()
        UpdateInstaller.shared.discard()
        #endif
    }
    static var restartBlockers:[String] {
        let work = workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        var reasons:[String] = []
        if work.contains(where:{ tabs in
            guard let transfers = workspaces.object(forKey:tabs) else { return false }
            return transfers.busy || transfers.current != nil || !transfers.queue.isEmpty
        }) { reasons.append("Finish or stop file transfers") }
        if work.contains(where:{ $0.sharing.active }) { reasons.append("Finish or stop sharing") }
        if work.contains(where:{ $0.sessions.contains { !$0.closed } }) { reasons.append("Close active terminals") }
        if TunnelManager.shared.busy { reasons.append("Stop running tunnels") }
        #if OLONGHON_WORKSPACE
        if SecurityBackground.shared.running { reasons.append("Stop security watches in the menu bar") }
        #endif
        if work.contains(where:{ tabs in
            tabs.filePanes.contains { $0.location.fileLink?.run.phase.active == true }
        }) { reasons.append("Disconnect SFTP in Files") }
        if DraftEditor.pendingForUpdate { reasons.append("Finish editing and save your files") }
        if NSApp.windows.contains(where:{ $0.isVisible && $0.attachedSheet != nil }) {
            reasons.append("Finish open dialogs")
        }
        return reasons
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        let upgrading = Self.upgradeOnQuit
        Self.upgradeOnQuit = false
        let work = Self.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        let transferring = work.contains { $0.sharing.active || Self.workspaces.object(forKey:$0)?.busy == true }
        let connected = TunnelManager.shared.busy || work.contains { tabs in
            tabs.sessions.contains { !$0.closed && $0.block == nil }
        }
        let blockers = upgrading ? Self.restartBlockers : []
        if !blockers.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Finish your work before updating"
            alert.informativeText = blockers.joined(separator:"\n")
            alert.runModal()
            return .terminateCancel
        }
        if TransferBoard.shared.rows.values.contains(where:{ $0.state == .preparing }) {
            let alert = NSAlert()
            alert.messageText = "Saving the transfer queue"
            alert.informativeText = "Wait for the transfer review to finish saving, then quit again."
            alert.runModal()
            return .terminateCancel
        }
        #if SHURONGO_STUDIO
        guard StudioWorkspace.allowQuit() else {return .terminateCancel}
        #endif
        guard DraftEditor.allowQuit() else { return .terminateCancel }
        if upgrading {
            do {
                try UpdateInstaller.shared.startHelper()
                return .terminateNow
            } catch {
                let alert = NSAlert(error:error)
                alert.runModal()
                return .terminateCancel
            }
        }
        #if OLONGHON_WORKSPACE
        let watching=SecurityBackground.shared.running
        #else
        let watching=false
        #endif
        guard transferring || connected || watching else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Shurongo?"
        alert.informativeText = transferring
            ? "File transfers will stop at their last saved checkpoint. Review them in Files → Transfers when you reopen Shurongo. Share sessions and terminals will close."
            : "Quitting closes regular terminals and tunnels. Persistent shells stay running. Running commands may be interrupted."
        if watching {
            let message="Mac watches will stop. Always On continues on the server. Close the window instead to keep monitoring from the menu bar."
            alert.informativeText = connected || transferring ? alert.informativeText+"\n\n"+message : message
        }
        alert.addButton(withTitle:"Keep Working")
        alert.addButton(withTitle:"Quit")
        guard alert.runModal() == .alertSecondButtonReturn else { return .terminateCancel }
        guard TunnelManager.shared.busy else { return .terminateNow }
        TunnelManager.shared.quit()
        Task { @MainActor in
            while TunnelManager.shared.busy { try? await Task.sleep(for:.milliseconds(50)) }
            sender.reply(toApplicationShouldTerminate:true)
        }
        return .terminateLater
    }
}

struct AboutPanel:View {
    @Environment(\.openWindow) private var openWindow
    var body:some View {
        VStack(spacing:12) {
            Image(nsImage:NSApplication.shared.applicationIconImage).resizable().interpolation(.high)
                .frame(width:88,height:88).accessibilityHidden(true)
            VStack(spacing:4) {
                Text("Shurongo").pageTitle()
                if let version = ReleaseVersion.installed {
                    Text("Version "+version.label).foregroundStyle(Ink.quiet).textSelection(.enabled)
                }
            }
            Text("SSH, SFTP, Amazon S3 and port forwarding for Mac.").font(.system(size:14))
            Text("Named after সুড়ঙ্গ, the Bangla word for tunnel.").foregroundStyle(Ink.quiet)
            #if OLONGHON_WORKSPACE
            Link("Agent permissions powered by Olonghon ↗",destination:URL(string:"https://github.com/ponickkhan/olonghon")!)
                .foregroundStyle(Ink.mint)
            #endif
            Button("Check for Updates…") {
                openWindow(id:"updates")
                if UpdateInstaller.shared.target == nil { Task { await UpdateCenter.shared.check(manual:true) } }
            }.buttonStyle(ActionStyle(primary:false)).padding(.vertical,6)
            Divider()
            HStack(spacing:20) {
                Link("GitHub ↗",destination:URL(string:"https://github.com/ponickkhan/Shurongo")!)
                Link("MIT license ↗",destination:URL(string:"https://github.com/ponickkhan/Shurongo/blob/main/LICENSE")!)
                Button("User guide") { openWindow(id:"guide") }.buttonStyle(.plain)
            }.foregroundStyle(Ink.mint)
        }.multilineTextAlignment(.center).padding(28).frame(width:440)
            .background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.mint)
            .preferredColorScheme(Appearance.shared.theme.isLight ? .light : .dark)
    }
}
