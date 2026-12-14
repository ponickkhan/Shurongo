import SwiftUI

enum LoginMode:String,CaseIterable {
    case keys = "Access keys", profile = "AWS profile", existing = "Saved keys"
}

struct S3Form: View {
    @Binding var address:String
    @Binding var profile:String
    @Binding var region:String
    @Binding var mode:LoginMode
    @Binding var keys:SessionKeys
    @Binding var endpoint:String?
    @State private var advanced = false
    let stored:Bool
    @State private var profiles:[String] = []
    @State private var message = ""
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("FOLDER ADDRESS").overline()
            TextField("s3://bucket/folder/ or leave blank to browse",text:$address)
            Text("ACCOUNT").overline().padding(.top,6)
            ChoiceStrip("Sign in",$mode,LoginMode.allCases.filter { $0 != .existing || stored }) { $0.rawValue }
            if mode == .profile {
                HStack {
                    TextField("Default AWS account",text:$profile)
                    Menu("Choose") {
                        Button("Default account") { profile = "" }
                        ForEach(profiles,id:\.self) { option in Button(option) { profile = option } }
                    }.fixedSize()
                }
                Text("Choose a profile with access keys saved on this Mac.").font(.caption).foregroundStyle(Ink.quiet)
            } else if mode == .keys {
                HStack {
                    SecureField("Access key ID",text:$keys.access)
                    Button("Paste AWS exports") {
                        do {
                            let result = try SessionKeys.parse(NSPasteboard.general.string(forType:.string) ?? "")
                            keys = result.0
                            if !result.1.isEmpty { region = result.1 }
                            message = "Keys filled in. The clipboard is unchanged."
                        } catch { message = error.localizedDescription }
                    }
                }
                SecureField("Secret access key",text:$keys.secret)

                if !message.isEmpty { Text(message).font(.caption) }
            } else {
                Label("Unlock with macOS Keychain when opened",systemImage:"lock").foregroundStyle(Ink.quiet)
            }
            DisclosureGroup("Region, temporary token and custom server",isExpanded:$advanced) {
                VStack(spacing:9) {
                    TextField("Region • automatic for AWS",text:$region)
                    if mode == .keys {
                        SecureField("Session token, if temporary",text:$keys.token)
                        TextField("Custom server • https://storage.example.com",text:Binding(get:{endpoint ?? ""},set:{endpoint = $0}))
                    }
                }.padding(.top,8)
            }.font(.callout)
            if mode != .profile, let endpoint, !endpoint.isEmpty {
                Label("Using "+endpoint,systemImage:"network").foregroundStyle(Ink.warning).lineLimit(2)
            }
        }.onAppear { advanced = !(endpoint ?? "").isEmpty || !region.isEmpty }
        .task(id:mode) {
            if mode == .profile { profiles = await Task.detached { Location.profiles() }.value }
        }.onChange(of:keys.access) { _,access in if access.hasPrefix("ASIA") { advanced = true } }
    }
}

struct ConnectionEditor: View {
    @EnvironmentObject private var tabs:Tabs
    @Environment(\.dismiss) private var dismiss
    @State var item:SavedConnection
    @State private var login = FileLogin()
    let existing:Bool
    let copying:Bool
    let useProfile:Bool
    @FocusState private var nameFocused:Bool
    let groups:[String]
    let save:(SavedConnection)->Void
    @State private var address = ""
    @State private var mode = LoginMode.keys
    @State private var keys = SessionKeys()
    @State private var issue = ""
    @State private var checking = false
    var body:some View {
        VStack(alignment:.leading,spacing:item.location.provider == .sftp ? 12 : 16) {
            HStack(spacing:12) {
                ConnectionMark(kind:item.location.provider == .s3 ? .s3 : .sftp)
                Text((copying ? "Duplicate " : existing ? "Edit " : "New ")+item.location.providerTitle+" connection")
                    .font(.system(size:20,weight:.semibold)).tracking(-0.4)
            }
            VStack(alignment:.leading,spacing:6) {
                Text("Connection name").font(.system(size:13,weight:.medium)).foregroundStyle(Ink.quiet)
                TextField(item.location.provider == .sftp ? "Use server name" : "Work files",text:$item.name)
                    .accessibilityLabel("Connection name").focused($nameFocused)
            }
            if item.location.provider == .s3 {
                S3Form(address:$address,profile:$item.location.account,region:$item.location.region,mode:$mode,keys:$keys,endpoint:$item.location.endpoint,stored:item.hasKeys)
                if mode == .keys { Text(copying ? "Enter new keys for this copy or choose an AWS profile." : "Save stores these keys in macOS Keychain on this Mac. Temporary keys still expire.").font(.caption).foregroundStyle(Ink.quiet) }
                if item.hasKeys && mode == .profile { Text("Saving a profile removes this connection’s Keychain entry.").foregroundStyle(Ink.warning) }
            } else {
                FileLoginForm(login:$login,location:$item.location,saving:true,stored:item.hasPassword == true,copying:copying)
            }
            HStack(spacing:14) {
                Text("Group").foregroundStyle(Ink.quiet)
                HostGroupField(name:Binding(get:{ item.group ?? "" },set:{ item.group = $0 }),groups:groups)
                Toggle("Favorite",isOn:$item.favorite)
            }
            if !issue.isEmpty { Text(issue).lineLimit(4).foregroundStyle(item.location.provider == .sftp ? Ink.warning : Ink.white).textSelection(.enabled) }
            HStack {
                TestConnectionButton {
                    let location = try resolved()
                    if location.provider == .sftp {
                        let saved = login.usePassword && login.password.isEmpty && login.remember && item.hasPassword == true
                        if saved && (item.location.account != location.account || item.location.sftpPort != location.sftpPort) {
                            throw Failure("Enter the password for the new account or turn off Remember password.")
                        }
                        return .files(location,password:login.password,savedID:saved ? item.id : nil)
                    }
                    return .files(location,password:"",savedID:mode == .existing ? item.id : nil)
                }
                if item.location.provider == .s3 && (mode == .profile || (item.location.endpoint ?? "").isEmpty) {
                    Button(checking ? "Checking…" : "Check identity") { check() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                if item.location.provider == .sftp {
                    if copying {
                        SaveCopyActions(commit:commit)
                    } else {
                        Button("Save") { commit() }.buttonStyle(ActionStyle(primary:false))
                        Button("Save & Connect") { commit(connect:true) }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                    }
                } else {
                    Button(copying ? "Save copy" : "Save") { commit() }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                        .disabled(item.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(26).frame(width:item.location.provider == .sftp ? 548 : 504).formSurface().disabled(checking).interactiveDismissDisabled(checking)
        .onAppear {
            if item.location.provider == .sftp {
                login.load(item.location)
                login.remember = item.hasPassword == true
                login.localFolder = item.localFolder ?? ""
                if item.location.path == "." { item.location.path = "" }
            }
            originalEndpoint = item.location.endpoint
            address = item.location.bucket.isEmpty ? "" : item.location.label
            mode = item.hasKeys ? .existing : (existing || useProfile) && !item.usesAccessKeys ? .profile : .keys
            if copying { nameFocused = true }
        }
        .onChange(of:item.location) { _,_ in issue = "" }
        .onChange(of:keys) { _,_ in issue = "" }
        .onChange(of:mode) { _,_ in issue = "" }
        .onChange(of:address) { _,_ in issue = "" }
        .onChange(of:item.location.endpoint) { _,_ in
            if mode == .keys && !keys.access.isEmpty {
                keys = SessionKeys()
                issue = "Server changed. Enter keys for the new server."
            }
        }
    }
    func resolved() throws -> Location {
        if item.location.provider == .sftp {
            return try login.resolve(item.location)
        }
        var result = try Location.s3(address,profile:mode == .profile ? item.location.account : "",region:item.location.region,credentials:mode == .keys ? keys : nil)
        guard result.account.isEmpty || mode == .profile else { throw Failure("Remove --profile to use saved keys.") }
        if mode != .profile {
            try S3Client.validateEndpoint(item.location.endpoint ?? "")
            if mode == .existing && item.location.endpoint != originalEndpoint {
                throw Failure("Enter new keys to change the server.")
            }
            result.endpoint = item.location.endpoint
        }
        return result
    }
    @State private var originalEndpoint:String?
    func check() {
        do {
            var location = try resolved()
            let savedID = mode == .existing ? item.id : nil
            checking = true
            Task {
                defer { checking = false }
                do {
                    if let savedID {
                        let destination = location
                        location.credentials = try await Task.detached { try VaultKeychain.read(savedID,for:destination) }.value
                    }
                    let request = location
                    let account = try await Task.detached { try S3Client(request).accountID() }.value
                    issue = "Signed in to AWS account " + account
                } catch { issue = error.localizedDescription }
            }
        } catch { issue = error.localizedDescription }
    }
    func commit(connect:Bool = false) {
        do {
            var location = try resolved()
            if location.provider == .sftp {
                let local = try login.localPath()
                let remember = login.usePassword && login.remember
                let host = Host(address:location.account,port:location.sftpPort.map(String.init) ?? "")
                if remember {
                    if !login.password.isEmpty {
                        try SFTPKeychain.save(login.password,id:item.id,host:host)
                    } else if item.hasPassword != true || item.location.account != location.account || item.location.sftpPort != location.sftpPort {
                        throw Failure("Enter the password for this account or turn off Remember password.")
                    }
                } else if item.hasPassword == true {
                    try SFTPKeychain.remove(item.id)
                }
                item.hasPassword = remember ? true : nil
                item.localFolder = local
                if item.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { item.name = host.hostname }
            }
            let keepKeys = location.provider == .s3 && mode != .profile
            if let credentials = location.credentials { try VaultKeychain.save(credentials,id:item.id,for:location) }
            if item.hasKeys && !keepKeys { try VaultKeychain.remove(item.id) }
            location.credentials = nil
            item.group = HostDirectory.groupName(item.group ?? "",among:groups)
            item.location = location
            item.askForKeys = nil
            item.hasKeys = keepKeys
            let entry = item
            let password = login.usePassword && connect ? login.password : ""
            login.password = ""
            save(entry)
            dismiss()
            if connect { DispatchQueue.main.async { tabs.openFiles(entry,in:tabs.right,password:password) } }
        } catch { issue = error.localizedDescription }
    }
}

struct S3UnlockRequest:Identifiable {
    let id = UUID()
    let entry:SavedConnection
    let pane:Browser
    let opening:FileTab?
    // The project may point into a different bucket or prefix on this account.
    // Verify against the saved connection, not that per-bookmark destination.
    let source:ProjectLink
    func matches(_ record:SavedConnection) -> Bool {
        record.id == entry.id && source.matches(.file(record))
    }
}

extension Tabs {
    func openFiles(_ item:SavedConnection,in pane:Browser,password:String = "",opening:FileTab? = nil,source:ProjectLink? = nil) {
        guard !pane.loading else {
            issue = "Wait for the current folder to load or disconnect first."
            return
        }
        if item.location.provider == .sftp {
            do {
                try pane.browseSFTP(item.location,name:item.name,savedID:item.hasPassword == true ? item.id : nil,password:password,usageID:item.id)
                let pair = opening ?? currentFileTab
                let other = pane === pair.right ? pair.left : pair.right
                if let path = item.localFolder,other.location.provider == .local,!other.loading {
                    other.load(Location(path:path))
                }
                showFiles(opening:opening)
            } catch { issue = error.localizedDescription }
        } else if item.usesAccessKeys {
            guard item.location.provider == .s3 else { issue = "Check the saved connection type."; return }
            unlock = S3UnlockRequest(entry:item,pane:pane,opening:opening,source:source ?? .file(item))
        } else {
            pane.load(item.location,usageID:item.id)
            showFiles(opening:opening)
        }
    }
}

struct S3UnlockSheet:View {
    let request:S3UnlockRequest
    @AppStorage("vault.connections.v1") private var stored = Data()
    @EnvironmentObject private var tabs:Tabs
    @State private var issue = ""
    @State private var entering = false
    @State private var remember = false
    @State private var keys = SessionKeys()
    @State private var busy = true
    private var entry:SavedConnection { request.entry }
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:"lock.icloud").font(.title).foregroundStyle(Ink.mint)
                VStack(alignment:.leading,spacing:3) {
                    Text(entry.name).font(.title2.bold()).lineLimit(1)
                    Text(entry.location.endpoint.flatMap { $0.isEmpty ? nil : $0 } ?? "Amazon S3").foregroundStyle(Ink.quiet).textSelection(.enabled)
                }
            }
            if busy {
                HStack { ProgressView().controlSize(.small); Text("Waiting for macOS Keychain…") }
            } else if entering {
                HStack {
                    SecureField("Access key ID",text:$keys.access)
                    Button("Paste AWS exports") {
                        do {
                            keys = try SessionKeys.parse(NSPasteboard.general.string(forType:.string) ?? "").0
                            issue = ""
                        } catch { issue = error.localizedDescription }
                    }
                }
                SecureField("Secret access key",text:$keys.secret)
                SecureField("Session token, if temporary",text:$keys.token)
                Toggle(entry.hasKeys ? "Save replacement keys in macOS Keychain" : "Save keys in macOS Keychain",isOn:$remember)
                Text(!entry.hasKeys ? "This copy needs its own access keys." : remember ? "This replaces the saved keys for this host." : "Use these keys for this session only. Saved keys stay unchanged.")
                    .font(.callout).foregroundStyle(Ink.quiet)
            }
            if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true).textSelection(.enabled) }
            HStack {
                Button("Cancel") { tabs.unlock = nil }.keyboardShortcut(.cancelAction).disabled(busy && entering && remember)
                Spacer()
                if !busy {
                    if entering {
                        if entry.hasKeys { Button("Back") { entering = false; remember = false; keys = SessionKeys(); issue = "" } }
                        Button(remember ? "Save and connect" : "Connect once") { Task { await connect(read:false) } }
                            .buttonStyle(ActionStyle()).disabled(keys.access.isEmpty || keys.secret.isEmpty)
                    } else {
                        Button("Enter keys…") { entering = true; issue = "" }.buttonStyle(ActionStyle(primary:false))
                        Button("Retry") { Task { await connect(read:true) } }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }.padding(24).frame(width:480).formSurface().interactiveDismissDisabled(busy)
            .task {
                if entry.askForKeys == true { entering = true; busy = false }
                else { await connect(read:true) }
            }
    }

    @MainActor private func connect(read:Bool) async {
        guard tabs.unlock?.id == request.id else { return }
        busy = true
        issue = ""
        defer { busy = false }
        do {
            let id = entry.id
            let saved = try JSONDecoder().decode([SavedConnection].self,from:stored)
            guard saved.contains(where:request.matches) else { throw Failure("This connection changed. Open it again to continue.") }
            let credentials:SessionKeys
            let destination = entry.location
            if read {
                credentials = try await Task.detached(priority:.userInitiated) { try VaultKeychain.read(id,for:destination) }.value
            } else {
                credentials = keys
                try credentials.validate()
                if remember {
                    try await Task.detached(priority:.userInitiated) { try VaultKeychain.save(credentials,id:id,for:destination) }.value
                    if entry.askForKeys == true {
                        var entries = try JSONDecoder().decode([SavedConnection].self,from:stored)
                        guard let index = entries.firstIndex(where:{ request.matches($0) && $0.askForKeys == true }) else {
                            try VaultKeychain.remove(id)
                            throw Failure("The connection changed. Reopen it to save your keys.")
                        }
                        entries[index].askForKeys = nil
                        entries[index].hasKeys = true
                        stored = try JSONEncoder().encode(entries)
                    }
                }
            }
            guard tabs.unlock?.id == request.id,!Task.isCancelled else { return }
            let current = try JSONDecoder().decode([SavedConnection].self,from:stored)
            guard current.contains(where:request.matches) else { throw Failure("This connection changed. Open it again to continue.") }
            var target = entry.location
            target.credentials = credentials
            request.pane.load(target,usageID:id)
            tabs.showFiles(opening:request.opening)
            tabs.unlock = nil
        } catch let error as S3BindingError {
            entering = true
            remember = false
            keys = SessionKeys()
            issue = error.localizedDescription
        } catch { issue = error.localizedDescription }
    }
}
