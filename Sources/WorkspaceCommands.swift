import SwiftUI

private struct WorkspaceKey:FocusedValueKey { typealias Value = Tabs }
extension FocusedValues {
    var shurongoWorkspace:Tabs? {
        get { self[WorkspaceKey.self] }
        set { self[WorkspaceKey.self] = newValue }
    }
}

struct WorkspaceCommands:Commands {
    @FocusedValue(\.shurongoWorkspace) private var workspace
    @Environment(\.openWindow) private var openWindow
    var body:some Commands {
        CommandGroup(replacing:.appInfo) {
            Button("About Shurongo") { openWindow(id:"about") }
            Button("Check for Updates…") {
                openWindow(id:"updates")
                Task { await UpdateCenter.shared.check(manual:true) }
            }
        }
        CommandGroup(replacing:.appSettings) {
            Button("Terminal Settings…") { openWindow(id:"terminal-settings") }.keyboardShortcut(",")
        }
        CommandMenu("Workspace") {
            Button("Command Palette…") { workspace?.palette = true }
                .keyboardShortcut("k").disabled(workspace == nil)
            Button("New Local Shell") { workspace?.open() }
                .keyboardShortcut("t").disabled(workspace == nil)
            Button("New Studio Shell") { workspace?.open(studio:true) }
                .keyboardShortcut("t",modifiers:[.command,.option]).disabled(workspace == nil)
            Divider()
            ForEach(Array(["Connections","Keychain","Port forwarding","Files","Activity log","Share","Account"].enumerated()),id:\.offset) { index,title in
                Button(title) { workspace?.selected = title }
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1))),modifiers:.command)
                    .disabled(workspace == nil)
            }
            Divider()
            Button("Toggle Sidebar") { workspace?.railVisible.toggle() }
                .keyboardShortcut("s",modifiers:[.control,.command]).disabled(workspace == nil)
            Menu("Appearance") {
                Picker("Mode",selection:Binding(get:{ Appearance.shared.mode },set:{ Appearance.shared.setMode($0) })) {
                    ForEach(Appearance.Mode.allCases,id:\.self) { mode in
                        Text(mode == .automatic ? "Auto (Follow macOS)" : mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.inline)
                Divider()
                ForEach(WorkspaceTheme.allCases,id:\.self) { theme in
                    Button(theme.rawValue) { Appearance.shared.select(theme) }
                }
            }
        }
        CommandGroup(replacing:.help) {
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
                Text("Beta 5   ·   Use test data and keep backups.").foregroundStyle(Ink.warning).padding(.bottom,8)
                topic("Connections   ⌘1","server.rack","Choose New connection for SSH, SFTP or Amazon S3. For a one-time terminal, paste user@host:port into Quick SSH. Confirm a new server’s fingerprint with its administrator before trusting it.")
                topic("Choose an identity   ⌘2","key","Link an existing private key, paste a key or generate one. Keep passphrase protection on. Never send your private key to a server.")
                topic("Create a tunnel   ⌘3","arrow.left.arrow.right","Enter a server or select a saved host. Choose Save & Start, then use the local address in your database app. Keep the workspace open.")
                topic("Activity log   ⌘5","clock.arrow.circlepath","Choose Failed to find errors. Expand a row for the full target and timestamp. Export saves just the visible events. Use the sliders button to pause recording or clear the log.")
                topic("Share files   ⌘6","arrow.left.arrow.right","Create a code for each send. In Receive, paste a trusted code and click Download. Start more transfers while others run. Keep both apps open until they finish.")
                topic("SFTP with a password","lock","Choose Connections → New connection → SFTP → Password. Enter your server address, username and password, then choose Save & Connect. Verify new fingerprints with your server administrator.")
                topic("Edit text files","square.and.pencil","In Files, choose New → New file or double-click a local or SFTP text file. Use ⌘F to find text and ⌘S to save. Right-click → Open With sends a temporary copy to another app. Save and close it there, then review and save here.")
                topic("Browse and transfer files   ⌘4","folder","Choose Saved connections in either pane. Select files with ⌘-click or ⌘A, then review the destination. Disconnect closes a pane. Use Transfers to stop an active copy.")
                topic("Appearance","circle.lefthalf.filled","Choose Auto at the bottom of the sidebar to follow macOS. Use the sun or moon for a fixed appearance. The Theme menu lets you choose your dark palette.")
                topic("Check for updates","arrow.down.circle","Choose Shurongo → Check for Updates to review releases on GitHub or turn off daily checks. Downloads and installation are manual.")
                topic("Before you close","exclamationmark.triangle","Closing the workspace ends sessions and tunnels. Wait for transfers to finish before quitting. The queue is cleared on restart.")
            }.padding(24)
        }.frame(minWidth:490,minHeight:400).background(Ink.canvas).foregroundStyle(Ink.white)
            .preferredColorScheme(Appearance.shared.theme == .clean ? .light : .dark)
    }
}

// Track active work without retaining closed windows.
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
    static var upgradeOnQuit = false
    static let workspaces = NSMapTable<Tabs,Transfers>.weakToWeakObjects()
    private var updateTimer:Timer?
    private var systemAppearance:NSKeyValueObservation?
    func applicationWillFinishLaunching(_ notification:Notification) {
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
        Task { await UpdateCenter.shared.check() }
        updateTimer?.invalidate()
        updateTimer = Timer.scheduledTimer(withTimeInterval:3600,repeats:true) { _ in
            Task { @MainActor in
                if NSApp.isActive { await UpdateCenter.shared.check() }
            }
        }
    }
    func applicationWillTerminate(_ notification:Notification) {
        UpdateInstaller.shared.cancel()
        UpdateInstaller.shared.discard()
    }
    func applicationWillResignActive(_ notification:Notification) {
        updateTimer?.invalidate()
        updateTimer = nil
    }
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        let upgrading = Self.upgradeOnQuit
        Self.upgradeOnQuit = false
        let work = Self.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        let transferring = work.contains { $0.sharing.active || Self.workspaces.object(forKey:$0)?.busy == true }
        let connected = work.contains { tabs in
            tabs.sessions.contains { !$0.closed } || tabs.tunnels.values.contains { $0.phase.active }
        }
        if upgrading && (transferring || connected) {
            let alert = NSAlert()
            alert.messageText = "Finish your work before updating"
            alert.informativeText = "Wait for transfers to finish and close active terminals and tunnels. Then try the update again."
            alert.runModal()
            return .terminateCancel
        }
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
        guard transferring || connected else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit Shurongo?"
        alert.informativeText = transferring
            ? "Quitting interrupts active transfers, clears the queue and closes open sessions. An upload may be incomplete."
            : "Quitting closes active terminals and tunnels. Running commands may be interrupted."
        alert.addButton(withTitle:"Keep Working")
        alert.addButton(withTitle:"Quit")
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
}

struct UpdateNotice:View {
    @ObservedObject private var updates = UpdateCenter.shared
    @Environment(\.openWindow) private var openWindow
    var body:some View {
        if let version = updates.notice {
            Button { openWindow(id:"updates") } label: {
                HStack(spacing:10) {
                    Image(systemName:"arrow.down.circle").font(.system(size:16)).frame(width:20)
                    Text("Update available").font(.system(size:13,weight:.medium))
                    Spacer()
                    Image(systemName:"chevron.right").font(.caption)
                }.padding(.horizontal,12).frame(height:34).foregroundStyle(Ink.mint).contentShape(Rectangle())
            }.buttonStyle(SidebarStyle()).padding(.top,6).help("Review "+version.label)
        }
    }
}

struct UpdatePanel:View {
    @ObservedObject private var updates = UpdateCenter.shared
    @ObservedObject private var install = UpdateInstaller.shared
    private var brew:Bool { BrewUpdate.prefix != nil }
    private var available:ReleaseVersion? { install.ready ?? updates.latest }
    private var title:String {
        if install.running { return "Preparing your update" }
        if install.ready != nil { return "Ready to install" }
        if install.failure != nil { return "Download interrupted" }
        if updates.checking { return "Checking for updates…" }
        if updates.failed { return "Couldn’t check for updates" }
        if available != nil { return "An update is available" }
        return updates.checked == nil ? "Software Update" : "You’re up to date"
    }
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            HStack(spacing:16) {
                Image(nsImage:NSApplication.shared.applicationIconImage).resizable().frame(width:64,height:64)
                VStack(alignment:.leading,spacing:5) {
                    Text(title).font(.system(size:21,weight:.semibold)).tracking(-0.4)
                    Text("Shurongo "+(updates.installed?.label ?? "development build")).foregroundStyle(Ink.quiet)
                }
            }
            VStack(alignment:.leading,spacing:13) {
                if let version = available {
                    HStack {
                        Label(version.label,systemImage:"arrow.down.circle").font(.headline).foregroundStyle(Ink.mint)
                        Spacer()
                        Link("Release notes ↗",destination:version.page)
                    }
                }
                if install.running {
                    if let value = install.progress {
                        ProgressView(value:value)
                        Text("Downloaded "+value.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
                    } else {
                        HStack { ProgressView().controlSize(.small); Text(install.step) }
                    }
                    Text("You can keep working until the update is ready.").foregroundStyle(Ink.quiet)
                } else if install.ready != nil {
                    Text("The download has been verified. Finish transfers, save your work and close active sessions. Shurongo will reopen automatically.")
                } else if let message = install.failure {
                    Label(message,systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning)
                } else if updates.checking {
                    ProgressView().progressViewStyle(.linear)
                } else if updates.failed {
                    Text("Check your internet connection and try again.").foregroundStyle(Ink.quiet)
                } else if available != nil {
                    Text(brew ? "Shurongo will download the update through Homebrew in the background. You decide when to restart." :
                         install.publicKey != nil ? "Shurongo will verify the publisher’s signature before offering to restart." :
                         "This development copy has no release key. Use the official download to enable verified updates.")
                } else {
                    Label(updates.checked == nil ? "Check for new versions on GitHub." : "You have the latest available version.",
                          systemImage:"checkmark.circle").foregroundStyle(Ink.quiet)
                }
            }.fixedSize(horizontal:false,vertical:true).frame(maxWidth:.infinity,alignment:.leading).padding(18).surface(14,color:Ink.bar)
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Check automatically").font(.system(size:14,weight:.medium))
                    Text("Once a day while active. Installs require your approval.").font(.caption).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Toggle("Check automatically",isOn:$updates.automatic).labelsHidden().toggleStyle(.switch)
            }
            Divider()
            HStack {
                if install.running {
                    Spacer()
                    Button("Cancel download") { install.cancel() }.buttonStyle(ActionStyle(primary:false))
                } else if install.ready != nil {
                    Button("Discard download") { install.discard() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    Spacer()
                    Button("Install & Restart") {
                        AppDelegate.upgradeOnQuit = true
                        NSApp.terminate(nil)
                    }.buttonStyle(ActionStyle())
                } else if let version = available,!updates.failed,!updates.checking {
                    if updates.notice != nil {
                        Button("Skip version") { updates.skip(); install.discard() }.buttonStyle(.plain).foregroundStyle(Ink.quiet)
                    }
                    Spacer()
                    if brew || install.publicKey != nil {
                        Button(install.failure == nil ? "Download update" : "Try again") { install.prepare(version) }.buttonStyle(ActionStyle())
                    } else { Link("Download on GitHub",destination:version.page).buttonStyle(ActionStyle()) }
                } else {
                    if let checked = updates.checked {
                        Text("Checked "+checked.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundStyle(Ink.quiet)
                    }
                    Spacer()
                    Button("Check now") { Task { await updates.check(manual:true) } }.buttonStyle(ActionStyle())
                        .disabled(updates.checking || updates.installed == nil)
                }
            }
        }.fixedSize(horizontal:false,vertical:true).padding(26).frame(width:500)
            .background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.mint)
            .preferredColorScheme(Appearance.shared.theme == .clean ? .light : .dark)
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
            Button("Check for Updates…") {
                openWindow(id:"updates")
                Task { await UpdateCenter.shared.check(manual:true) }
            }.buttonStyle(ActionStyle(primary:false)).padding(.vertical,6)
            Divider()
            HStack(spacing:20) {
                Link("GitHub ↗",destination:URL(string:"https://github.com/ponickkhan/Shurongo")!)
                Link("MIT license ↗",destination:URL(string:"https://github.com/ponickkhan/Shurongo/blob/main/LICENSE")!)
                Button("User guide") { openWindow(id:"guide") }.buttonStyle(.plain)
            }.foregroundStyle(Ink.mint)
        }.multilineTextAlignment(.center).padding(28).frame(width:440)
            .background(Ink.canvas).foregroundStyle(Ink.white).tint(Ink.mint)
            .preferredColorScheme(Appearance.shared.theme == .clean ? .light : .dark)
    }
}
