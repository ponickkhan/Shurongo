import SwiftUI
import Security

struct SavedConnection: Identifiable, Codable {
    var id = UUID()
    var name = ""
    var location = Location(provider:.s3,path:"")
    var hasKeys = false
    var favorite = false
}

enum VaultKeychain {
    private static func query(_ id:UUID) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:"local.shurongo.workspace.s3",
         kSecAttrAccount as String:id.uuidString]
    }
    static func save(_ keys:SessionKeys, id:UUID) throws {
        try keys.validate()
        let data = try JSONEncoder().encode([keys.access,keys.secret,keys.token])
        var request = query(id)
        request[kSecValueData as String] = data
        request[kSecAttrLabel as String] = "Shurongo • Amazon S3"
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        var status = SecItemAdd(request as CFDictionary,nil)
        if status == errSecDuplicateItem {
            status = SecItemUpdate(query(id) as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        }
        guard status == errSecSuccess else { throw Failure("Couldn’t save keys in Keychain. Unlock your login keychain and try again.") }
    }
    static func read(_ id:UUID) throws -> SessionKeys {
        var request = query(id)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary,&result) == errSecSuccess,
              let data = result as? Data, let values = try? JSONDecoder().decode([String].self,from:data),
              values.count == 3 else { throw Failure("Couldn’t open this Keychain item. Unlock Keychain or edit the connection to replace its keys.") }
        return SessionKeys(access:values[0],secret:values[1],token:values[2])
    }
    static func remove(_ id:UUID) throws {
        let status = SecItemDelete(query(id) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw Failure("Couldn’t remove the saved keys. The connection was kept.") }
    }
}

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
    @Environment(\.dismiss) private var dismiss
    @State var item:SavedConnection
    @State private var login = FileLogin()
    let existing:Bool
    let save:(SavedConnection)->Void
    @State private var address = ""
    @State private var mode = LoginMode.keys
    @State private var keys = SessionKeys()
    @State private var issue = ""
    @State private var checking = false
    var body:some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:item.location.provider == .s3 ? "cloud.fill" : "server.rack").foregroundStyle(Ink.mint).font(.system(size:22)).frame(width:44,height:44).surface(12,color:Ink.accent.opacity(0.17))
                VStack(alignment:.leading,spacing:4) {
                    Text("HOSTS").overline()
                    Text((existing ? "Edit " : "New ")+item.location.providerTitle+" host").font(.title2.bold())
                }
            }
            Text("CONNECTION NAME").overline()
            TextField("Connection name, e.g. Work files",text:$item.name)
            if !existing {
                ChoiceStrip("Service",$item.location.provider,[.s3,.sftp]) { $0 == .s3 ? "Amazon S3" : "SFTP" }
                    .onChange(of:item.location.provider) { _, type in
                    item.location = Location(provider:type,path:type == .sftp ? "." : "")
                    issue = ""
                }
            }
            if item.location.provider == .s3 {
                S3Form(address:$address,profile:$item.location.account,region:$item.location.region,mode:$mode,keys:$keys,endpoint:$item.location.endpoint,stored:item.hasKeys)
                if mode == .keys { Text("Save stores these keys in macOS Keychain on this Mac. Temporary keys still expire.").font(.caption).foregroundStyle(Ink.quiet) }
                if item.hasKeys && mode == .profile { Text("Saving a profile removes this connection’s Keychain entry.").foregroundStyle(Ink.warning) }
            } else {
                FileLoginForm(login:$login,location:$item.location)
            }
            Toggle("Favorite",isOn:$item.favorite)
            if !issue.isEmpty { Text(issue).lineLimit(4).textSelection(.enabled) }
            HStack {
                if item.location.provider == .s3 && (mode == .profile || (item.location.endpoint ?? "").isEmpty) {
                    Button(checking ? "Checking…" : "Check identity") { check() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button("Save") { commit() }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                    .disabled(item.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(26).frame(width:504).formSurface().disabled(checking).interactiveDismissDisabled(checking)
        .onAppear {
            if item.location.provider == .sftp { login.load(item.location) }
            originalEndpoint = item.location.endpoint
            address = item.location.bucket.isEmpty ? "" : item.location.label
            mode = item.hasKeys ? .existing : existing ? .profile : .keys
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
            if mode == .existing { location.credentials = try VaultKeychain.read(item.id) }
            let request = location
            checking = true
            Task {
                defer { checking = false }
                do {
                    let account = try await Task.detached { try S3Client(request).accountID() }.value
                    issue = "Signed in to AWS account " + account
                } catch { issue = error.localizedDescription }
            }
        } catch { issue = error.localizedDescription }
    }
    func commit() {
        do {
            var location = try resolved()
            let keepKeys = location.provider == .s3 && mode != .profile
            if let credentials = location.credentials { try VaultKeychain.save(credentials,id:item.id) }
            if item.hasKeys && !keepKeys { try VaultKeychain.remove(item.id) }
            location.credentials = nil
            item.location = location
            item.hasKeys = keepKeys
            save(item)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
