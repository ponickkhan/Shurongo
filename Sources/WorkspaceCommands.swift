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
        CommandMenu("Workspace") {
            ForEach(Array(["Hosts","Keychain","Port forwarding","Files","Activity log"].enumerated()),id:\.offset) { index,title in
                Button(title) { workspace?.selected = title }
                    .keyboardShortcut(KeyEquivalent(Character(String(index+1))),modifiers:.command)
                    .disabled(workspace == nil)
            }
            Divider()
            Button("Toggle Sidebar") { workspace?.railVisible.toggle() }
                .keyboardShortcut("s",modifiers:[.control,.command]).disabled(workspace == nil)
            Menu("Appearance") {
                ForEach(WorkspaceTheme.allCases,id:\.self) { theme in
                    Button(theme.rawValue) { Appearance.shared.theme = theme }
                }
            }
        }
        CommandGroup(replacing:.help) {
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
                Text("Beta 1   ·   Use test data and keep backups.").foregroundStyle(Ink.warning).padding(.bottom,8)
                topic("Connect to a host   ⌘1","server.rack","Choose New host or paste user@host:port into Quick connect. Confirm a new server’s fingerprint with its administrator before trusting it.")
                topic("Choose an identity   ⌘2","key","Link an existing private key, paste a key or generate one. Keep passphrase protection on. Never send your private key to a server.")
                topic("Create a tunnel   ⌘3","arrow.left.arrow.right","Enter a server or select a saved host. Choose Save & Start, then use the local address in your database app. Keep the workspace open.")
                topic("Browse and transfer files   ⌘4","folder","Choose Saved hosts in either pane. Select files with ⌘-click or ⌘A, then review the destination. Disconnect closes a pane. Use Transfers to stop an active copy.")
                topic("Review activity   ⌘5","clock.arrow.circlepath","The local log includes host and bucket names. Use the sliders button to pause recording or clear events. Review exported data before sharing.")
                topic("Before you close","exclamationmark.triangle","Closing the workspace ends sessions and tunnels. Wait for transfers to finish before quitting. The queue is cleared on restart.")
            }.padding(24)
        }.frame(minWidth:490,minHeight:400).background(Ink.canvas).foregroundStyle(Ink.white)
            .preferredColorScheme(Appearance.shared.theme == .clean ? .light : .dark)
    }
}

// Track active work without retaining closed windows.
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate {
    static let workspaces = NSMapTable<Tabs,Transfers>.weakToWeakObjects()
    func applicationShouldTerminate(_ sender:NSApplication) -> NSApplication.TerminateReply {
        let work = Self.workspaces.keyEnumerator().allObjects.compactMap { $0 as? Tabs }
        let transferring = work.contains { Self.workspaces.object(forKey:$0)?.busy == true }
        let connected = work.contains { tabs in
            tabs.sessions.contains { !$0.closed } || tabs.tunnels.values.contains { $0.phase.active }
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
