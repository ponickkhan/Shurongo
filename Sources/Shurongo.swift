#if SHURONGO_STUDIO
import ShurongoStudio
#endif
import SwiftUI
import Darwin

#if !PROJECT_TEST && !OLONGHON_LAB
@main
@MainActor enum ShurongoEntry {
    static func main() {
        #if OLONGHON_WORKSPACE
        if ChatHost.startIfRequested() { return }
        #endif
        // A Dock click during extraction must not reopen the outgoing UI.
        guard !UpdateHandoff.replacing(Bundle.main.bundleURL) else { return }
        Shurongo.main()
    }
}
#endif

struct Shurongo: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #if STUDIO_PREVIEW
    @Environment(\.openWindow) private var openWindow
    // A preview started directly from its executable can miss the initial
    // open-app event. Ask the same WindowGroup once, after scene restoration.
    @MainActor private static var checkedStartup=false
    @MainActor private func ensureWorkspace(){
        guard !Self.checkedStartup else{return}
        Self.checkedStartup=true
        let open=openWindow
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            if !NSApp.windows.contains(where:{$0.canBecomeMain && ($0.isVisible || $0.isMiniaturized)}) {
                open(id:"workspace")
            }
        }
    }
    #endif
    init() {
        signal(SIGPIPE, SIG_IGN)
        #if STUDIO_PREVIEW
        UserDefaults.standard.register(defaults:["workspace.darkTheme":"Carbon","workspace.lightTheme":"Porcelain"])
        #endif
    }
    var body: some Scene {
        #if STUDIO_PREVIEW
        let _ = ensureWorkspace()
        #endif
        WindowGroup("Shurongo",id:"workspace") { Desktop().frame(minWidth:1000,minHeight:540) }
            .windowStyle(.hiddenTitleBar)
            #if STUDIO_PREVIEW
            .defaultSize(width:1460,height:862)
            #else
            .defaultSize(width:1200,height:740)
            #endif
            // macOS combines commands from all scenes. Focus picks the target window.
            .commands { WorkspaceCommands() }
        WindowGroup("Terminal",id:"detached-terminal",for:UUID.self) { request in
            Desktop(incomingTab:request.wrappedValue).frame(minWidth:1000,minHeight:540)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:1040,height:640)
        WindowGroup("Project",id:"project",for:ProjectWindow.self) { request in
            Desktop(openProject:request.wrappedValue?.id).frame(minWidth:1000,minHeight:540)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width:1200,height:740)
        #if OLONGHON_WORKSPACE
        Window("Notification Settings",id:"notification-settings") { SecuritySettings() }
            .windowResizability(.contentSize)
        #endif
        Window("Usage & Privacy",id:"usage") { UsageSettings() }
            .windowResizability(.contentSize)
        Window("Terminal Settings",id:"terminal-settings") { TerminalSettings() }
            .windowResizability(.contentSize)
        Window("About Shurongo",id:"about") { AboutPanel() }
            .windowResizability(.contentSize)
        Window("Software Update",id:"updates") { UpdatePanel() }
            .windowResizability(.contentSize)
        Window("Shurongo Guide",id:"guide") { QuickGuide() }
            .defaultSize(width:560,height:650)
    }
}

struct Connect: View {
    @ObservedObject var pane: Browser
    @State var draft: Location
    @State private var login = FileLogin()
    @State private var address = ""
    @State private var mode = LoginMode.keys
    @State private var keys = SessionKeys()
    @State private var issue = ""
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            Text("Open location").font(.title2.bold())
            ChoiceStrip("Source",$draft.provider,Provider.allCases) { $0.rawValue }
            .onChange(of:draft.provider) { _, type in
                login = FileLogin(); keys = SessionKeys(); address = ""; issue = ""; mode = .keys
                draft = Location(provider:type,path:type == .local ? fm.homeDirectoryForCurrentUser.path : "")
            }
            switch draft.provider {
            case .local:
                HStack {
                    TextField("Absolute path",text:$draft.path)
                    Button("Browse…") {
                        let dialog = NSOpenPanel()
                        dialog.canChooseDirectories = true
                        dialog.canChooseFiles = false
                        if dialog.runModal() == .OK, let url = dialog.url { draft.path = url.path }
                    }
                }
            case .sftp:
                FileLoginForm(login:$login,location:$draft)
                if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning) }
            case .s3:
                S3Form(address:$address,profile:$draft.account,region:$draft.region,mode:$mode,keys:$keys,endpoint:$draft.endpoint,stored:false)
                Text("For one-time access. Use Connections → New connection to save this connection.").font(.caption).foregroundStyle(Ink.quiet)
                if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning) }
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button(draft.provider == .sftp ? "Connect" : "Open") {
                    if draft.provider == .s3 {
                        do {
                            let server = mode == .keys ? draft.endpoint : nil
                            try S3Client.validateEndpoint(server ?? "")
                            draft = try Location.s3(address,profile:mode == .profile ? draft.account : "",region:draft.region,credentials:mode == .keys ? keys : nil)
                            draft.endpoint = server
                        } catch { issue = error.localizedDescription; return }
                    }
                    if draft.provider == .sftp {
                        do {
                            let location = try login.resolve(draft)
                            try pane.browseSFTP(location,password:login.password)
                            login.password = ""
                            dismiss()
                            return
                        }
                        catch { issue = error.localizedDescription; return }
                    }
                    pane.load(draft)
                    dismiss()
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                .disabled(draft.provider == .sftp && login.server.isEmpty)
            }
        }.onChange(of:draft.endpoint) { _,_ in
            if !keys.access.isEmpty { keys = SessionKeys(); issue = "Server changed. Enter keys for the new server." }
        }.padding(26).frame(width:490).formSurface()
        .onAppear {
            if draft.provider == .sftp { login.load(draft); if draft.path == "." { draft.path = "" } }
            if draft.provider == .s3 {
                address = draft.bucket.isEmpty ? "" : draft.label
                if draft.credentials == nil { mode = .profile }
            }
        }
    }
}

struct SidebarStyle: ButtonStyle {
    var radius:CGFloat = 7
    func makeBody(configuration: Configuration) -> some View {
        SidebarRow(configuration:configuration,radius:radius)
    }
    struct SidebarRow: View {
        let configuration: ButtonStyle.Configuration
        let radius:CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var hover = false
        var body: some View {
            configuration.label.background(RoundedRectangle(cornerRadius:radius,style:.continuous).fill(Ink.white.opacity(configuration.isPressed ? 0.14 : hover ? 0.07 : 0)))
                .scaleEffect(!reduceMotion && configuration.isPressed ? 0.985 : 1)
                .animation(reduceMotion ? nil : .smooth(duration:0.13),value:configuration.isPressed)
                .onHover { inside in withAnimation(reduceMotion ? nil : .easeOut(duration:0.10)) { hover = inside } }
        }
    }
}
