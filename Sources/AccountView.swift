import SwiftUI
import AuthenticationServices
import UniformTypeIdentifiers

@MainActor private final class GoogleBrowser:NSObject,ASWebAuthenticationPresentationContextProviding {
    let window:NSWindow
    private var session:ASWebAuthenticationSession?
    init(window:NSWindow) { self.window = window }
    func presentationAnchor(for session:ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    func authorize(_ flow:GoogleFlow) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let browser = ASWebAuthenticationSession(url:flow.authorization,callbackURLScheme:flow.config.scheme) { url,error in
                if let url { continuation.resume(returning:url) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    continuation.resume(throwing:CancellationError())
                } else { continuation.resume(throwing:Failure("Couldn’t complete Google sign-in. Please retry.")) }
            }
            browser.presentationContextProvider = self
            // Allow the browser to reuse its Google session.
            browser.prefersEphemeralWebBrowserSession = false
            session = browser
            if !browser.start() { continuation.resume(throwing:Failure("Couldn’t open sign-in in your browser.")) }
        }
    }
}

// Shared across workspace windows.
@MainActor final class AccountStore:ObservableObject {
    static let shared = AccountStore(config:.bundled)
    let api:FirebaseAPI?
    @Published private(set) var user:CloudSession?
    @Published private(set) var busy = false
    @Published var remember = false
    private var restored = false
    private var login:RememberedLogin? { api.map { RememberedLogin($0.config) } }
    var canRetry:Bool { user == nil && login?.enabled == true }
    func restore(retry:Bool = false) {
        guard !busy,user == nil,!restored || retry,let login,login.enabled else { return }
        restored = true
        remember = true
        run { api in
            let token = try login.read()
            let session = try await api.renew(token)
            self.accept(session)
        }
    }
    private func accept(_ session:CloudSession) {
        user = session
        guard let login else { return }
        do {
            if remember { try login.save(session.refresh) }
            else if login.enabled { try login.remove() }
        } catch {
            remember = false
            try? login.remove()
            issue = error.localizedDescription
        }
    }
    @Published var issue = ""
    @Published var note = ""
    init(config:FirebaseConfig?) { api = config.map { FirebaseAPI($0) } }

    func run(_ work:@escaping (FirebaseAPI) async throws -> Void) {
        guard !busy,let api else { return }
        busy = true
        issue = ""
        note = ""
        Task {
            defer { busy = false }
            do { try await work(api) }
            catch is CancellationError {}
            catch { issue = error.localizedDescription }
        }
    }
    func google(chooseAccount:Bool = false) {
        guard let window = NSApp.keyWindow else { return }
        run { api in
            let flow = GoogleFlow(config:api.config,chooseAccount:chooseAccount)
            let callback = try await GoogleBrowser(window:window).authorize(flow)
            self.accept(try await api.google(flow,callback:callback))
        }
    }
    func email(_ address:String,password:String,create:Bool) {
        run { api in
            let user = try await api.login(address,password:password,create:create)
            self.accept(user)
            if create && !user.verified {
                try await api.verify(user)
                self.note = "Verification link sent. Open it, then check verification here."
            }
        }
    }
    func signOut() {
        guard !busy else { return }
        user = nil
        remember = false
        issue = ""
        note = ""
        if let login,login.enabled {
            do { try login.remove() } catch { issue = error.localizedDescription }
        }
    }
    func fresh(_ expected:String) async throws -> CloudSession {
        guard let api,let current = user,current.uid == expected else { throw Failure("Sign in to the same account again.") }
        let next = try await api.renew(current.refresh)
        guard user?.uid == expected,user?.refresh == current.refresh,next.uid == expected else { throw Failure("Your account changed. Try again.") }
        accept(next)
        return next
    }
}

private enum BackupTask:String,Identifiable {
    case save = "Save encrypted backup", open = "Restore from file", upload = "Back up online", download = "Restore online backup", delete = "Delete online backup"
    var id:String { rawValue }
    var writing:Bool { self == .save || self == .upload }
    var online:Bool { self != .save && self != .open }
}

private enum SignInStep { case options, signIn, signUp, reset }
private enum AccountField { case email, password }

private struct GoogleSignInButton:View {
    @ObservedObject var store:AccountStore
    @State private var hovering = false
    @Environment(\.colorScheme) private var scheme
    private static let dark = Bundle.main.url(forResource:"GoogleSignInDark@2x",withExtension:"png")
        .flatMap { NSImage(contentsOf:$0) }
    private static let light = Bundle.main.url(forResource:"GoogleSignIn@2x",withExtension:"png")
        .flatMap { NSImage(contentsOf:$0) }

    var body:some View {
        Button { store.google() } label: {
            if let artwork = scheme == .dark ? Self.dark : Self.light {
                Image(nsImage:artwork).renderingMode(.original).resizable().scaledToFit()
                    .frame(width:188,height:44).contentShape(Capsule())
            } else {
                Text("Sign in with Google").frame(width:188,height:44).background(Ink.subtle,in:Capsule())
            }
        }.buttonStyle(.plain)
            .shadow(color:.black.opacity(hovering ? 0.17 : 0),radius:4,y:2)
            .onHover { hovering = $0 }
            .accessibilityLabel("Sign in with Google")
            .help("Sign in using your browser. Right-click to choose another Google account.")
            .contextMenu {
                Button("Choose a Google account…") { store.google(chooseAccount:true) }
            }
    }
}

struct AccountView:View {
    @ObservedObject var store:AccountStore
    @State private var address = ""
    @State private var password = ""
    @State private var step:SignInStep = .options
    @FocusState private var focus:AccountField?
    @State private var operation:BackupTask?
    @State private var message = ""
    private var email:String { address.trimmingCharacters(in:.whitespacesAndNewlines) }
    private var create:Bool { step == .signUp }
    private var reset:Bool { step == .reset }
    private var valid:Bool { email.contains("@") && (reset || (create ? password.count >= 12 : !password.isEmpty)) }

    @AppStorage("savedHosts.v1") private var hostData = Data()
    @AppStorage("vault.connections.v1") private var fileData = Data()
    @State private var online = false
    @State private var details = false

    var body:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:24) {
                PageHeading("Account","person.crop.circle")
                VStack(alignment:.leading,spacing:12) {
                    if let user = store.user { profile(user) }
                    else if store.api != nil { signIn }
                    else { Label("Local workspace",systemImage:"desktopcomputer").font(.headline) }
                    if step == .options { feedback }
                }.disabled(store.busy)
                Divider()
                backupPanel
            }.frame(maxWidth:760,alignment:.leading).pageInsets().frame(maxWidth:.infinity)
        }.scrollBounceBehavior(.basedOnSize).background(Ink.canvas)
        .onAppear { online = store.user?.verified == true; store.restore() }
        .sheet(isPresented:Binding(get:{ step != .options },set:{ if !$0 { show(.options) } })) {
            VStack(spacing:18) { emailForm; feedback }
                .disabled(store.busy).padding(28).frame(width:400).formSurface()
                .interactiveDismissDisabled(store.busy)
        }
        .sheet(item:$operation) { task in
            BackupSheet(store:store,task:task,owner:task.online ? store.user?.uid ?? "" : "") { message = $0 }
        }
        .onChange(of:operation) { _,new in if new != nil { message = "" } }
        .onChange(of:store.user?.uid) { _,_ in
            message = ""; password = ""; address = ""; step = .options
            online = store.user?.verified == true
        }
        .onChange(of:store.user?.verified) { _,value in online = value == true }
        .onDisappear { password = "" }
    }
    private var signIn:some View {
        HStack(alignment:.center,spacing:24) {
            VStack(alignment:.leading,spacing:9) {
                Text("Working locally").font(.system(size:18,weight:.semibold))
                Text("Sign in to keep an encrypted backup online and restore it on another Mac.")
                    .foregroundStyle(Ink.quiet).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                Toggle("Stay signed in on this Mac",isOn:$store.remember)
                    .help("Keep your session in macOS Keychain until you sign out.").padding(.top,4)
            }.frame(maxWidth:358,alignment:.leading)
            Spacer(minLength:0)
            VStack(spacing:12) {
                GoogleSignInButton(store:store)
                Button("Use email instead") { show(.signIn) }.buttonStyle(.link).foregroundStyle(Ink.mint)
            }
        }
    }
    @ViewBuilder private var feedback:some View {
        if store.busy { ProgressView().controlSize(.small) }
        if !store.issue.isEmpty {
            Text(store.issue).foregroundStyle(Ink.warning).textSelection(.enabled)
            if store.canRetry {
                HStack {
                    Button("Retry sign-in") { store.restore(retry:true) }
                    Button("Forget saved sign-in") { store.signOut() }
                }
            }
        }
        if !store.note.isEmpty { Text(store.note).foregroundStyle(Ink.quiet) }
    }
    private func count(_ value:Int,_ name:String,_ icon:String) -> some View {
        HStack(spacing:8) {
            Image(systemName:icon).foregroundStyle(Ink.symbol)
            Text(String(value)).font(.system(size:16,weight:.semibold)).monospacedDigit()
            Text(name).foregroundStyle(Ink.quiet)
        }.frame(maxWidth:.infinity)
    }
    private var backupPanel:some View {
        let hosts = (try? JSONDecoder().decode([Host].self,from:hostData)) ?? []
        let files = (try? JSONDecoder().decode([SavedConnection].self,from:fileData)) ?? []
        let records = files.compactMap(ConnectionBackup.Record.init)
        let useCloud = online && store.user?.verified == true
        let projects = ProjectStore.shared.projects.count
        let empty = hosts.isEmpty && records.isEmpty && projects == 0
        return VStack(alignment:.leading,spacing:16) {
            HStack {
                Text("Connection backup").font(.system(size:19,weight:.semibold))
                Spacer()
                if store.user?.verified == true {
                    ChoiceStrip("Destination",$online,[false,true]) { $0 ? "Online" : "File" }.frame(width:186)
                }
            }
            VStack(alignment:.leading,spacing:18) {
                HStack(spacing:16) {
                    Image(systemName:useCloud ? "icloud" : "externaldrive").font(.system(size:25,weight:.regular)).foregroundStyle(Ink.symbol)
                    VStack(alignment:.leading,spacing:5) {
                        Text(useCloud ? "Online backup" : "Encrypted file").font(.system(size:15,weight:.semibold))
                        Text(useCloud ? "Keep one snapshot in your account. Backups run manually." : "Choose a folder on your Mac or an external drive.")
                            .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                    }
                    Spacer(minLength:0)
                    if useCloud {
                        Menu {
                            Button("Delete online backup…",role:.destructive) { operation = .delete }
                        } label: { Image(systemName:"ellipsis").frame(width:28,height:26) }.rowOptions("Online backup")
                    }
                }
                HStack(spacing:0) {
                    count(projects,"Projects","rectangle.3.group")
                    Divider()
                    count(hosts.count,"SSH","terminal")
                    Divider()
                    count(records.filter { $0.kind == .sftp }.count,"SFTP","folder")
                    Divider()
                    count(records.filter { $0.kind == .s3 }.count,"S3","externaldrive.connected.to.line.below")
                }.frame(height:24).padding(.vertical,14).surface(9,color:Ink.field)
                    .accessibilityLabel("Connections included in a new backup")
                HStack(spacing:10) {
                    Button(useCloud ? "Back up online…" : "Save to file…") { operation = useCloud ? .upload : .save }
                        .buttonStyle(ActionStyle()).disabled(empty)
                    Button(useCloud ? "Restore online…" : "Restore from file…") { operation = useCloud ? .download : .open }
                        .buttonStyle(ActionStyle(primary:false))
                    Spacer()
                    Button { details.toggle() } label: {
                        HStack { Text("What’s included?"); Image(systemName:details ? "chevron.up" : "chevron.down").font(.caption) }
                    }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }
                if details {
                    Text("Includes project layouts, labels, remote paths, addresses, groups and favorites. Local folders reset to home. Passwords, keys, profiles, custom server settings, templates, tunnel rules and activity stay out.")
                        .foregroundStyle(Ink.quiet).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
                }
            }.padding(20).directoryPanel().disabled(store.busy && useCloud)
            if !message.isEmpty { Label(message,systemImage:"checkmark.circle").foregroundStyle(Ink.live) }
            Label("Keep your backup password safe. You’ll need it to restore your connections.",systemImage:"lock")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }
    }

    private func show(_ next:SignInStep) {
        if next == .options { address = "" }
        password = ""
        store.note = ""
        store.issue = ""
        step = next
        focus = next == .options ? nil : (address.isEmpty || next == .reset ? .email : .password)
    }
    @ViewBuilder private var emailForm:some View {
        Button { show(reset ? .signIn : .options) } label: {
            Label(reset ? "Back to sign in" : "Sign-in options",systemImage:"chevron.left").foregroundStyle(Ink.quiet)
        }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
        Text(reset ? "Reset password" : create ? "Create your account" : "Sign in with email").pageTitle()
        if reset { Text("We’ll send a reset link to your email.").foregroundStyle(Ink.quiet) }
        VStack(alignment:.leading,spacing:10) {
            TextField("Email address",text:$address).textContentType(.emailAddress).focused($focus,equals:.email)
                .onSubmit { if reset { submit() } else { focus = .password } }
            if !reset {
                SecureField("Password",text:$password).textContentType(create ? .newPassword : .password)
                    .focused($focus,equals:.password).onSubmit(submit)
                if create { Text("Use at least 12 characters.").font(.callout).foregroundStyle(Ink.quiet) }
                else { Button("Forgot password?") { show(.reset) }.buttonStyle(.link).foregroundStyle(Ink.mint) }
            }
        }.textFieldStyle(FormInput()).multilineTextAlignment(.leading)
        if !reset { Toggle("Stay signed in on this Mac",isOn:$store.remember) }
        Button(action:submit) {
            Text(reset ? "Send reset link" : create ? "Create account" : "Sign in").frame(maxWidth:.infinity)
        }.buttonStyle(ActionStyle()).disabled(!valid)
        if !reset {
            HStack(spacing:4) {
                Text(create ? "Already have an account?" : "New to Shurongo?").foregroundStyle(Ink.quiet)
                Button(create ? "Sign in" : "Create account") { show(create ? .signIn : .signUp) }.buttonStyle(.link).foregroundStyle(Ink.mint)
            }
        }
    }
    private func submit() {
        guard valid,!store.busy else { return }
        let value = email
        if reset {
            store.run { api in
                try await api.reset(value)
                store.note = "If this email is registered, check your inbox for a reset link."
            }
        } else {
            store.email(value,password:password,create:create)
            password = ""
        }
    }
    @ViewBuilder private func profile(_ user:CloudSession) -> some View {
        HStack(spacing:14) {
            Text(String(user.email.prefix(1)).uppercased()).font(.system(size:22,weight:.semibold))
                .foregroundStyle(Ink.mint).frame(width:52,height:52).background(Ink.highlight,in:Circle())
            VStack(alignment:.leading,spacing:4) {
                Text(user.email).font(.headline).textSelection(.enabled)
                Text(user.verified ? (store.remember ? "Verified · Signed in on this Mac" : "Verified · Signs out when you quit") : "Verify your email to use online backups.").foregroundStyle(Ink.quiet)
            }
            Spacer()
            Button("Sign out",action:store.signOut).buttonStyle(ActionStyle(primary:false))
        }
        if !user.verified {
            HStack {
                Button("Check verification") {
                    store.run { _ in
                        let updated = try await store.fresh(user.uid)
                        if !updated.verified { store.note = "Still waiting for verification. Check your inbox and spam folder." }
                    }
                }.buttonStyle(ActionStyle())
                Button("Resend link") {
                    store.run { api in try await api.verify(user); store.note = "Verification link sent." }
                }.buttonStyle(ActionStyle(primary:false))
            }
        }
    }
}

private struct BackupSheet:View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store:AccountStore
    let task:BackupTask
    let owner:String
    let result:(String)->Void
    @State private var phrase = ""
    @State private var repeatPhrase = ""
    @State private var error = ""
    @State private var waiting = false
    @State private var remote:CloudBackup?
    @State private var file:URL?
    @State private var review:ConnectionBackup?
    @State private var includeProjects = true
    @State private var replacements:[UUID:ProjectLink] = [:]
    @State private var ready = false
    private var title:String {
        if review != nil { return "Review backup" }
        if task == .upload && remote != nil { return "Replace online backup" }
        return task.rawValue
    }
    private var button:String {
        if review != nil { return "Import" }
        if task == .delete { return "Delete backup" }
        if task == .upload { return remote == nil ? "Back up" : "Replace backup" }
        return task == .save ? "Save…" : "Preview"
    }
    private var allowed:Bool {
        guard ready,!waiting else { return false }
        if let review { return !review.records.isEmpty || includeProjects }
        if task == .delete { return true }
        if task.writing { return phrase.count >= 12 && phrase == repeatPhrase }
        return !phrase.isEmpty && (task != .open || file != nil)
    }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(title).font(.system(size:20,weight:.semibold))
            if task.online,let user = store.user { Text(user.email).foregroundStyle(Ink.quiet) }
            if let review {
                Label("Backup created \(review.created.formatted(date:.long,time:.standard))",systemImage:"calendar")
                    .font(.headline)
                Text("\(review.records.count) saved connections. Check the date before restoring. An older backup can still be valid.")
                    .font(.callout).foregroundStyle(Ink.quiet)
                if !review.layouts.isEmpty {
                    Toggle("Include \(review.layouts.count) project layouts",isOn:$includeProjects)
                }
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        if includeProjects && !review.layouts.isEmpty {
                            Text("Match saved targets on this Mac or choose them later in Projects. Local folders reset to home. Same-name projects are skipped.")
                                .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                            let catalog = ProjectCatalog.current()
                            ForEach(review.layouts) { layout in
                                Text(layout.name+" · "+layout.summary).font(.headline)
                                ForEach(layout.links) { link in
                                    HStack {
                                        Text(link.kind.rawValue.uppercased()+" · "+link.name).lineLimit(1)
                                        Spacer()
                                        Menu(replacements[link.id]?.name ?? "Choose later") {
                                            Button("Choose later") { replacements[link.id] = nil }
                                            Divider()
                                            switch link.kind {
                                            case .ssh:
                                                ForEach(catalog.hosts) { host in
                                                    Button(host.title+" · "+host.projectAddress) { replacements[link.id] = .ssh(host) }
                                                }
                                            case .s3,.sftp:
                                                ForEach(catalog.files.filter { ProjectLink.file($0).kind == link.kind }) { entry in
                                                    Button(entry.name+" · "+entry.location.label) { replacements[link.id] = .file(entry) }
                                                }
                                            case .tunnel:
                                                ForEach(catalog.tunnels) { item in
                                                    Button(item.title+" · "+item.target) { replacements[link.id] = .tunnel(item,hosts:catalog.hosts) }
                                                }
                                            }
                                        }.frame(maxWidth:190)
                                    }
                                }
                                ForEach(layout.folders.filter { $0.target != nil }) { folder in
                                    Text(folder.label).foregroundStyle(Ink.quiet)
                                }
                                Divider()
                            }
                        }
                        ForEach(review.records.indices,id:\.self) { index in
                            Text(verbatim:review.records[index].label).textSelection(.enabled)
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
                }.frame(height:review.layouts.isEmpty ? 176 : 254).directoryPanel()
                Text("Adds new entries only. Review the addresses before connecting. Reattach keys or credentials as needed. This Mac’s SSH and AWS defaults may apply.").foregroundStyle(Ink.quiet)
            } else if ready {
                if let remote {
                    Text("Last backup  ·  "+remote.displayTime).font(.callout).foregroundStyle(Ink.quiet)
                }
                if task == .delete {
                    Text("Permanently delete this encrypted backup? Connections on your Mac and exported files will stay in place.")
                } else {
                    if task == .open {
                        Button(file?.lastPathComponent ?? "Choose backup file…",action:choose).buttonStyle(ActionStyle(primary:false))
                    }
                    if task == .upload && remote != nil {
                        Text("This will permanently replace your previous online backup.").foregroundStyle(Ink.warning)
                    }
                    if task.writing {
                        Text("Includes connection names, addresses, remote folders, groups and favorites. Passwords and keys stay on this Mac.").foregroundStyle(Ink.quiet)
                    }
                    Text(task.writing ? "Use a unique backup password of at least 12 characters. Losing it makes this backup unrecoverable, even if you reset your account password." : "Enter the backup password to preview the connections before adding them.").foregroundStyle(Ink.quiet)
                    SecureField("Backup password",text:$phrase).controlSize(.large)
                    if task.writing { SecureField("Repeat backup password",text:$repeatPhrase).controlSize(.large) }
                    if task.writing && !repeatPhrase.isEmpty && repeatPhrase != phrase {
                        Text("The passwords don’t match.").foregroundStyle(Ink.warning)
                    }
                }
            }
            if !error.isEmpty { Text(error).foregroundStyle(Ink.warning) }
            HStack {
                if waiting { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(ActionStyle(primary:false))
                Button(button,action:execute).buttonStyle(ActionStyle(primary:task != .delete)).disabled(!allowed)
            }
        }.padding(24).frame(width:490).formSurface().disabled(waiting).interactiveDismissDisabled(waiting)
            .task { await prepare() }
            .onDisappear { phrase = ""; repeatPhrase = ""; review = nil }
    }
    private func prepare() async {
        guard task.online else { ready = true; return }
        guard let api = store.api else { return }
        waiting = true
        defer { waiting = false }
        do {
            let session = try await store.fresh(owner)
            remote = try await api.download(session)
            if remote == nil && !task.writing { error = "There is no online backup for this account."; return }
            ready = true
        } catch { self.error = error.localizedDescription }
    }
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [UTType(filenameExtension:"shurongo") ?? .data]
        if panel.runModal() == .OK { file = panel.url; error = "" }
    }
    private func execute() {
        guard allowed else { return }
        var destination:URL?
        if task == .save {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Connections.shurongo"
            if panel.runModal() != .OK { return }
            guard let url = panel.url else { return }
            destination = url
        }
        waiting = true
        error = ""
        let key = phrase
        phrase = ""
        repeatPhrase = ""
        Task {
            defer { waiting = false }
            do {
                if task.online && owner != store.user?.uid { throw Failure("Your account changed. Reopen this window.") }
                if let review {
                    let added = try review.merge(includeProjects:includeProjects,replacements:replacements)
                    result(added == 0 ? "No new entries to import." : "Imported \(added) \(added == 1 ? "item" : "items"). Review connections before use.")
                } else if task.writing {
                    let snapshot = try ConnectionBackup.capture()
                    let binding = owner
                    let encrypted = try await Task.detached { try snapshot.encrypt(key,owner:binding) }.value
                    if let destination {
                        try encrypted.write(to:destination,options:.atomic)
                        result("Saved an encrypted backup on this Mac.")
                    } else if let api = store.api,let user = store.user,user.uid == owner {
                        try await api.upload(encrypted,session:user,replacing:remote)
                        result("Online backup saved.")
                    } else { throw Failure("Sign in again to back up online.") }
                } else if task == .delete,let remote,let user = store.user,let api = store.api {
                    try await api.delete(remote,session:user)
                    result("Online backup deleted.")
                } else {
                    let binding = owner,blob = remote?.encrypted,source = file
                    review = try await Task.detached {
                        let data:Data
                        if let blob { data = blob }
                        else if let source {
                            guard try source.resourceValues(forKeys:[.isRegularFileKey]).isRegularFile == true else { throw Failure("Choose a backup file.") }
                            let handle = try FileHandle(forReadingFrom:source)
                            defer { try? handle.close() }
                            data = try handle.read(upToCount:ConnectionBackup.maxBytes+1) ?? Data()
                        } else { throw Failure("Choose a backup file.") }
                        return try ConnectionBackup.decrypt(data,key,owner:binding)
                    }.value
                    return
                }
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
