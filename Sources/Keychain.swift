import SwiftUI

struct IdentityPicker:View {
    @Binding var selected:UUID?
    var fallback = "SSH configuration"
    @State private var adding:KeyAction?
    @AppStorage(SSHIdentity.storage) private var data = Data()
    var body:some View {
        let keys = SSHIdentity.decode(data)
        HStack {
            Picker("SSH identity",selection:$selected) {
            Text(fallback).tag(UUID?.none)
            if let selected,!keys.contains(where:{$0.id == selected}) { Text("Missing key").tag(Optional(selected)) }
            ForEach(keys) { key in Text(key.name).tag(Optional(key.id)) }
            }
            Menu {
                Button("Paste private key…") { adding = .paste }
                Button("Choose key file…") { adding = .link }
                Button("Generate new key…") { adding = .generate }
            } label: { Image(systemName:"plus.circle") }.menuStyle(.borderlessButton).fixedSize().help("Add SSH identity")
        }.sheet(item:$adding) { action in KeyEditor(action:action,onSave:{ selected = $0.id }) }
    }
}

// Capture the requested paste synchronously, before a sheet transition can change the clipboard.
@MainActor private struct PasteResult {
    var key:PastedKey?
    var error = ""
    let version:Int
    init() {
        let board = NSPasteboard.general
        version = board.changeCount
        do {
            guard let text = board.string(forType:.string) else { throw Failure("Copy a private key as text first.") }
            key = try PastedKey(text)
        } catch { self.error = error.localizedDescription }
    }
}

private enum KeyAction:Identifiable {
    case paste, link, generate, edit(SSHIdentity)
    case clipboard(PasteResult)
    var id:String { existing?.id.uuidString ?? mode.rawValue }
    var existing:SSHIdentity? { if case let .edit(key) = self { return key }; return nil }
    var mode:KeyMode {
        switch self {
        case .link: return .link
        case .generate: return .generate
        default: return .paste
        }
    }
}

private enum KeyMode:String,CaseIterable {
    case paste = "Paste key", link = "Choose file", generate = "Generate"
}

// A paste target with no text storage, spelling services or undo history for secret material.
private final class KeyPasteTarget:NSView {
    var receive:()->Void = {}
    var focus:(Bool)->Void = { _ in }
    override var acceptsFirstResponder:Bool { true }
    override func becomeFirstResponder() -> Bool { focus(true); return true }
    override func resignFirstResponder() -> Bool { focus(false); return true }
    override func mouseDown(with event:NSEvent) { window?.makeFirstResponder(self) }
    override func resetCursorRects() { addCursorRect(bounds,cursor:.iBeam) }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self,event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "v" { receive(); return true }
        return super.performKeyEquivalent(with:event)
    }
    @objc func paste(_ sender:Any?) { receive() }
    override func rightMouseDown(with event:NSEvent) {
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        menu.addItem(withTitle:"Paste private key",action:#selector(paste(_:)),keyEquivalent:"v").target = self
        NSMenu.popUpContextMenu(menu,with:event,for:self)
    }
}
private struct PasteSurface:NSViewRepresentable {
    @Binding var focused:Bool
    let receive:()->Void
    func makeNSView(context:Context) -> KeyPasteTarget {
        let view = KeyPasteTarget()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel("Private key. Click here and press Command V to paste the entire key.")
        view.focus = { value in DispatchQueue.main.async { focused = value } }
        DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        return view
    }
    func updateNSView(_ view:KeyPasteTarget,context:Context) { view.receive = receive }
}

private struct KeyEditor:View {
    let action:KeyAction
    var onSave:((SSHIdentity)->Void)? = nil
    @Environment(\.dismiss) var dismiss
    @AppStorage(SSHIdentity.storage) private var data = Data()
    @State private var mode:KeyMode
    @State private var name = ""
    @State private var path = ""
    @State private var phrase = ""
    @State private var confirmation = ""
    @State private var issue = ""
    @State private var remember = false
    @State private var working = false
    @State private var pasted:PastedKey?
    @State private var focused = false
    @State private var clearClipboard = false
    @State private var clipboardVersion = -1

    init(action:KeyAction,onSave:((SSHIdentity)->Void)? = nil) {
        self.action = action
        if case let .clipboard(snapshot) = action {
            _pasted = State(initialValue:snapshot.key)
            _issue = State(initialValue:snapshot.error)
            _clipboardVersion = State(initialValue:snapshot.version)
        }
        self.onSave = onSave
        _mode = State(initialValue:action.mode)
    }
    @State private var encrypt = true
    var plain:Bool { protecting && !encrypt }
    var protecting:Bool { mode == .generate || (mode == .paste && pasted?.encrypted == false) }
    func paste() {
        guard !working else { return }
        encrypt = true; pasted = nil; phrase = ""; confirmation = ""; issue = ""
        let snapshot = PasteResult()
        pasted = snapshot.key
        issue = snapshot.error
        clipboardVersion = snapshot.version
    }
    var pasteBox:some View {
        VStack(alignment:.leading,spacing:9) {
            HStack {
                Text("PRIVATE KEY").overline()
                Spacer()
                if pasted != nil {
                    Button("Clear") { encrypt = true; pasted = nil; phrase = ""; confirmation = ""; issue = "" }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }
            }
            VStack(spacing:9) {
                if let pasted {
                    Label(pasted.format+" private key",systemImage:pasted.encrypted ? "lock.fill" : "key.horizontal").foregroundStyle(Ink.mint)
                    Text("••••••••••••••••••••••••••••").font(.system(size:14,design:.monospaced)).foregroundStyle(Ink.quiet)
                    Text(pasted.encrypted ? "Encrypted · Enter the current passphrase below" : "This key has no passphrase").font(.system(size:13))
                } else {
                    Text("Paste your entire private key here").font(.system(size:16,weight:.medium))
                    Text("-----BEGIN OPENSSH PRIVATE KEY-----\n                 …                 \n-----END OPENSSH PRIVATE KEY-----")
                        .font(.system(size:12,design:.monospaced)).foregroundStyle(Ink.quiet).multilineTextAlignment(.center)
                }
            }.frame(maxWidth:.infinity).frame(height:128)
                .background(Ink.field,in:RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(focused ? Ink.mint : Ink.quiet.opacity(0.6),style:StrokeStyle(lineWidth:1,dash:focused ? [] : [5,4])))
                .overlay(PasteSurface(focused:$focused,receive:paste))
            HStack {
                Button(action:paste) { Label("Paste from clipboard",systemImage:"doc.on.clipboard") }.buttonStyle(ActionStyle(primary:false))
                Spacer()
                if pasted != nil { Toggle("Clear clipboard after saving",isOn:$clearClipboard).font(.callout) }
                else { Text("⌘V  ·  OpenSSH or PEM").font(.callout).foregroundStyle(Ink.quiet) }
            }
        }
    }
    func chooseFile() {
        let panel = NSOpenPanel()
        panel.showsHiddenFiles = true
        panel.directoryURL = fm.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        if panel.runModal() == .OK,let url = panel.url {
            path = url.path
            if name.isEmpty { name = url.lastPathComponent }
            phrase = ""; issue = ""
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:13) {
                Image(systemName:"key").font(.title2).rotationEffect(.degrees(42)).foregroundStyle(Ink.mint).frame(width:42,height:42).surface(12,color:Ink.highlight)
                VStack(alignment:.leading,spacing:3) {
                    Text("KEYCHAIN").overline()
                    Text(action.existing == nil ? "Add SSH key" : "Edit SSH key").font(.system(size:21,weight:.semibold))
                }
            }
            if action.existing == nil {
                ChoiceStrip("Source",$mode,KeyMode.allCases) { $0.rawValue }
                    .onChange(of:mode) { _,_ in encrypt = true; pasted = nil; phrase = ""; confirmation = ""; issue = ""; path = ""; clearClipboard = false }
                if mode == .paste { pasteBox }
                if mode == .link {
                    HStack {
                        Button("Choose private key…",action:chooseFile).buttonStyle(ActionStyle(primary:false))
                        Text(path.isEmpty ? "No file chosen" : (path as NSString).lastPathComponent).lineLimit(1).help(path)
                    }
                    Text("Choose the private file without the .pub extension. It stays in its current location.").foregroundStyle(Ink.quiet)
                }
                if mode == .generate {
                    Label("Create a new Ed25519 key pair",systemImage:"key.horizontal").font(.headline)
                }
            }
            VStack(alignment:.leading,spacing:7) {
                Text("KEY NAME").overline()
                TextField("e.g. Production servers",text:$name).controlSize(.large)
            }
            if action.existing == nil && (mode != .paste || pasted != nil) {
                if protecting {
                    Toggle("Protect this key with a passphrase",isOn:$encrypt)
                        .onChange(of:encrypt) { _,_ in phrase = ""; confirmation = ""; issue = "" }
                }
                if !plain {
                HStack {
                    SecureField(protecting ? "New passphrase" : mode == .link ? "Passphrase, if encrypted" : "Current passphrase",text:$phrase)
                    if protecting { SecureField("Repeat passphrase",text:$confirmation) }
                }.controlSize(.large)
                }
            }
            if plain {
                Label("Anyone who can read this file can use the key. It will be saved unencrypted in ~/.ssh/shurongo.",systemImage:"lock.open")
                    .foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
            } else {
            if action.existing == nil && mode != .link {
                Text("Encrypted keys are saved on this Mac in ~/.ssh/shurongo. Keep a backup of your key and passphrase.").font(.callout).foregroundStyle(Ink.quiet)
            }
            Toggle("Use macOS Keychain for passphrases when signing in",isOn:$remember)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button(mode == .generate ? "Generate key" : "Save key",action:save).buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            }
        }.padding(24).frame(width:530).formSurface().disabled(working).interactiveDismissDisabled(working)
        .onAppear {
            if let key = action.existing { name = key.name; remember = key.useKeychain }
        }
    }
    func save() {
        let label = name.trimmingCharacters(in:.whitespacesAndNewlines)
        let keys = SSHIdentity.decode(data)
        guard label.count <= 100,!label.contains("PRIVATE KEY"),label.rangeOfCharacter(from:.controlCharacters) == nil else { issue = "Use a short name for this key."; return }
        guard !label.isEmpty else { issue = "Enter a name."; return }
        guard !keys.contains(where:{ $0.id != action.existing?.id && $0.name.localizedCaseInsensitiveCompare(label) == .orderedSame }) else { issue = "Choose a different name."; return }
        guard !protecting || phrase == confirmation else { issue = "Passphrases don’t match."; return }
        guard action.existing != nil || mode != .paste || pasted != nil else { issue = "Paste the full private key first."; return }
        guard mode != .link || !path.isEmpty else { issue = "Choose a private key."; return }
        working = true
        let allowPlain = plain, password = plain ? "" : phrase, file = path, rememberKey = remember && !plain, generate = mode == .generate, input = pasted
        Task {
            defer { working = false; phrase = ""; confirmation = "" }
            do {
                var key:SSHIdentity
                if var old = action.existing {
                    old.name = label; old.useKeychain = rememberKey; key = old
                } else {
                    key = try await Task.detached {
                        if let input { return try SSHIdentity.importing(input,name:label,passphrase:password,useKeychain:rememberKey,existing:keys,allowPlain:allowPlain) }
                        if generate { return try SSHIdentity.generate(name:label,passphrase:password,useKeychain:rememberKey,allowPlain:allowPlain) }
                        return try SSHIdentity.link(name:label,path:file,passphrase:password,useKeychain:rememberKey)
                    }.value
                }
                let others = SSHIdentity.decode(data).filter { $0.id != key.id }
                if let same = others.first(where:{ $0.fingerprint == key.fingerprint }) { issue = "Already linked as "+same.name; return }
                data = try JSONEncoder().encode(others + [key])
                let operation = action.existing != nil ? "Updated identity" : generate ? "Generated key" : input != nil ? "Imported key" : "Linked key"
                ActivityLog.shared.record(.keys,operation,"SSH identity",.success)
                if input != nil && clearClipboard && NSPasteboard.general.changeCount == clipboardVersion { NSPasteboard.general.clearContents() }
                pasted = nil
                onSave?(key)
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}

struct KeychainView:View {
    @AppStorage(SSHIdentity.storage) private var data = Data()
    @AppStorage("savedHosts.v1") private var hosts = Data()
    @AppStorage(Tunnel.storage) private var tunnelData = Data()
    @AppStorage("vault.connections.v1") private var saved = Data()
    @State private var action:KeyAction?
    @State private var removal:SSHIdentity?
    @State private var copied:UUID?
    @State private var query = ""
    private var keys:[SSHIdentity] { SSHIdentity.decode(data).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    func uses(_ id:UUID) -> [String] {
        let servers = (try? JSONDecoder().decode([Host].self,from:hosts)) ?? []
        let connections = (try? JSONDecoder().decode([SavedConnection].self,from:saved)) ?? []
        let direct = Tunnel.decode(tunnelData).filter { $0.server?.identityID == id }.map(\.title)
        return direct + servers.filter { $0.identityID == id }.map(\.title) + connections.filter { $0.location.identityID == id }.map(\.name)
    }
    @State private var inspect:UUID?
    @State private var pasteFocus = false
    private func shortcut(_ label:String,_ message:String,_ icon:String,_ mode:KeyAction) -> some View {
        Button { action = mode } label: {
            HStack(spacing:14) {
                Image(systemName:icon).font(.system(size:20)).frame(width:40,height:40).foregroundStyle(Ink.mint).surface(11,color:Ink.highlight)
                VStack(alignment:.leading,spacing:4) {
                    Text(label).font(.system(size:15,weight:.medium))
                    Text(message).font(.system(size:13)).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Image(systemName:"chevron.right").foregroundStyle(Ink.quiet)
            }.padding(18).surface()
        }.buttonStyle(SidebarStyle())
    }
    func pasteNow() { action = .clipboard(PasteResult()) }
    var welcome:some View {
        ScrollView {
            VStack(alignment:.leading,spacing:18) {
                Text("Use one identity across SSH and SFTP. Choose it by name when you add a host.").foregroundStyle(Ink.quiet).font(.system(size:14))
                VStack(spacing:13) {
                    VStack(spacing:10) {
                        Image(systemName:"doc.on.clipboard").font(.system(size:25)).foregroundStyle(Ink.mint)
                        Text("Paste your private key here").font(.system(size:19,weight:.medium))
                        Text("Copy the full OpenSSH or PEM block, including the BEGIN and END lines.").foregroundStyle(Ink.quiet)
                        Text("⌘ V").font(.system(size:13,weight:.medium,design:.monospaced)).padding(.horizontal,10).padding(.vertical,5).surface(6,color:Ink.rail)
                    }.frame(maxWidth:.infinity).padding(.top,20).overlay(PasteSurface(focused:$pasteFocus,receive:pasteNow))
                    Button(action:pasteNow) { Label("Paste from clipboard",systemImage:"clipboard") }.buttonStyle(ActionStyle()).padding(.bottom,20)
                }.frame(maxWidth:.infinity).background(Ink.bar,in:RoundedRectangle(cornerRadius:16))
                    .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(pasteFocus ? Ink.mint.opacity(0.8) : Ink.quiet.opacity(0.46),style:StrokeStyle(lineWidth:1,dash:[6,5])).allowsHitTesting(false))
                HStack(spacing:16) {
                    shortcut("Choose a key file","Link a file on this Mac","folder",.link)
                    shortcut("Generate a key","Create an Ed25519 pair","key.horizontal",.generate)
                }
                Label("Pasted keys stay on this Mac. You can clear the clipboard after saving.",systemImage:"lock").font(.callout).foregroundStyle(Ink.quiet)
            }.padding(1)
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            HStack {
                Text("Keychain").pageTitle()
                Spacer()
                if !keys.isEmpty { SearchBox(text:$query,hint:"Find a key") }
                Button { action = .paste } label: { Label("Add key",systemImage:"plus") }.buttonStyle(ActionStyle())
            }
            if keys.isEmpty {
                welcome
            } else {
                let matches = keys.filter { query.isEmpty || ($0.name+" "+$0.fingerprint+" "+$0.algorithm).localizedCaseInsensitiveContains(query) }
                Text("SSH IDENTITIES  ·  \(matches.count)").overline()
                if matches.isEmpty {
                    ContentUnavailableView("No matching keys",systemImage:"magnifyingglass").centeredPlaceholder()
                } else {
                    ScrollView {
                        LazyVStack(spacing:12) { ForEach(matches) { key in row(key) } }
                    }
                }
            }
        }.padding(32).background(Ink.canvas)
        .sheet(item:$action) { choice in
            KeyEditor(action:choice,onSave:{ key in inspect = key.id; query = "" })
        }
        .alert("Unlink key?",isPresented:Binding(get:{removal != nil},set:{if !$0 { removal = nil }}),presenting:removal) { key in
            Button("Cancel",role:.cancel) {}
            Button("Unlink",role:.destructive) {
                if uses(key.id).isEmpty,let encoded = try? JSONEncoder().encode(keys.filter { $0.id != key.id }) {
                    data = encoded
                    ActivityLog.shared.record(.keys,"Unlinked key","SSH identity",.success)
                }
            }
        } message: { key in Text("Remove \(key.name) from Shurongo? Both key files and any macOS Keychain passphrase will remain on this Mac.") }
    }
    func row(_ key:SSHIdentity) -> some View {
        let linked = uses(key.id)
        return VStack(alignment:.leading,spacing:12) {
            HStack(spacing:12) {
                Image(systemName:"key.fill").foregroundStyle(Ink.mint).frame(width:40,height:40).surface(10,color:Ink.mint.opacity(0.1))
                VStack(alignment:.leading,spacing:4) {
                    Text(key.name).font(.headline)
                    Text(key.algorithm).font(.caption.monospaced()).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(key.publicKey,forType:.string)
                    copied = key.id
                } label: { Label(copied == key.id ? "Copied" : "Copy public key",systemImage:copied == key.id ? "checkmark" : "doc.on.doc") }
                Menu {
                    Button("Edit") { action = .edit(key) }
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath:key.path)]) }
                    Button("Unlink",role:.destructive) { removal = key }.disabled(!linked.isEmpty)
                } label: { Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
            }
            Button {
                inspect = inspect == key.id ? nil : key.id
            } label: {
                HStack {
                    Text(key.fingerprint).font(.system(.callout,design:.monospaced))
                    Spacer()
                    Label("Details",systemImage:inspect == key.id ? "chevron.up" : "chevron.down").foregroundStyle(Ink.mint)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if inspect == key.id {
                VStack(alignment:.leading,spacing:9) {
                    Text("PUBLIC KEY").overline()
                    Text(key.publicKey).font(.system(.callout,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                    Text("PRIVATE KEY LOCATION").overline().padding(.top,6)
                    Text(key.path).textSelection(.enabled)
                    Label(key.useKeychain ? "macOS Keychain enabled for passphrases" : "Passphrases follow SSH configuration",systemImage:"lock")
                }.frame(maxWidth:.infinity,alignment:.leading).padding(14).surface(10,color:Ink.canvas)
            }
            Divider()
            Text(linked.isEmpty ? "No saved connections" : "Used by "+linked.joined(separator:", ")).foregroundStyle(Ink.quiet)
                .help("Choose another identity on linked connections before unlinking.")
        }.padding(18).surface()
    }
}
