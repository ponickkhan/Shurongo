#if OLONGHON_WORKSPACE
import Foundation
import Combine
import CryptoKit
import Security

struct AgentTurn: Codable, Identifiable {
    var id: UUID { record.id }
    let question: String
    let answer: String?
    let record: InvestigationRecord
}

struct AgentChat: Codable, Identifiable {
    let id: UUID
    let project: UUID
    let client: String
    var title: String
    var turns = [AgentTurn]()
    var label: String { title.isEmpty ? "New chat" : title }
    var number: String { String(id.uuidString.prefix(6)) }

    // No history in argv, no tool output, and no history from unsuccessful runs.
    func context() -> String {
        var recent = [[String:String]]()
        let clock = ISO8601DateFormatter()
        for turn in turns.reversed() {
            guard turn.record.project == project, turn.record.client == client,
                  ["Completed","Discussion only"].contains(turn.record.outcome), turn.record.auditClosed == true,
                  let answer = turn.answer else { continue }
            let pair = ["mode":turn.record.outcome,"at":clock.string(from:turn.record.date),"question":turn.question,"answer":String(answer.prefix(1600))]
            let proposed = [pair] + recent
            guard let raw = try? JSONEncoder().encode(proposed), raw.count <= 12000 else { break }
            recent = proposed
            if recent.count == 8 { break }
        }
        guard !recent.isEmpty, let data = try? JSONEncoder().encode(recent) else { return "" }
        return String(decoding:data,as:UTF8.self)
    }
}

struct AgentChatVault {
    let root: URL
    let key: () throws -> SymmetricKey
    enum Failure: Error { case unavailable }
    static var local: Self {
        let id = Bundle.main.bundleIdentifier ?? "local.shurongo"
        let root = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent(id+"/AgentChats",isDirectory:true)
        return Self(root:root) {
            let query:[String:Any] = [kSecClass as String:kSecClassGenericPassword,
                kSecAttrService as String:id+".agentChats.v1",kSecAttrAccount as String:"Local conversations",
                kSecAttrSynchronizable as String:false]
            var item:CFTypeRef?
            var lookup=query
            lookup[kSecReturnData as String]=true
            let status = SecItemCopyMatching(lookup as CFDictionary,&item)
            if status == errSecSuccess, let bytes=item as? Data, bytes.count == 32 { return SymmetricKey(data:bytes) }
            guard status == errSecItemNotFound else { throw Failure.unavailable }
            let key = SymmetricKey(size:.bits256)
            var add=query
            add[kSecValueData as String]=key.withUnsafeBytes { Data($0) }
            guard SecItemAdd(add as CFDictionary,nil) == errSecSuccess else { throw Failure.unavailable }
            return key
        }
    }
    private func folder(_ project:UUID,_ client:String) -> URL {
        root.appendingPathComponent(project.uuidString,isDirectory:true)
            .appendingPathComponent(Data(client.utf8).map { String(format:"%02x",$0) }.joined(),isDirectory:true)
    }
    private func file(_ chat:AgentChat) -> URL {
        folder(chat.project,chat.client).appendingPathComponent(chat.id.uuidString+".chat")
    }
    func save(_ chat:AgentChat) throws {
        let dir = folder(chat.project,chat.client)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let bytes = try JSONEncoder().encode(chat)
        guard bytes.count <= 8_000_000, let data = try AES.GCM.seal(bytes,using:key()).combined else { throw Failure.unavailable }
        try data.write(to:file(chat),options:.atomic)
    }
    func load(_ project:UUID,_ client:String) throws -> [AgentChat] {
        let dir=folder(project,client)
        if !FileManager.default.fileExists(atPath:dir.path) { return [] }
        let files=try FileManager.default.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).filter{$0.pathExtension=="chat"}
        guard !files.isEmpty else { return [] }
        let secret=try key()
        return try files.map { url in
            let data=try Data(contentsOf:url)
            guard data.count <= 8_000_100 else { throw Failure.unavailable }
            let bytes=try AES.GCM.open(AES.GCM.SealedBox(combined:data),using:secret)
            let chat=try JSONDecoder().decode(AgentChat.self,from:bytes)
            guard chat.id.uuidString==url.deletingPathExtension().lastPathComponent,
                  chat.project==project,chat.client==client,
                  chat.turns.allSatisfy({ $0.record.project==project && $0.record.client==client }) else { throw Failure.unavailable }
            return chat
        }
    }
    func remove(_ chat:AgentChat) throws { try FileManager.default.removeItem(at:file(chat)) }
}

@MainActor final class AgentChats: ObservableObject {
    static let shared = AgentChats()
    struct Scope: Hashable { let project: UUID; let client: String }
    @Published private(set) var threads = [UUID:AgentChat]()
    @Published private(set) var open = [UUID]()
    @Published private var selected = [Scope:UUID]()
    @Published private(set) var saved = Set<UUID>()
    @Published var drafts = [UUID:String]()
    @Published var includeHistory = [UUID:Bool]()
    @Published var error: String?
    private var loaded = Set<Scope>()
    private let vault:AgentChatVault
    init(vault:AgentChatVault = .local) { self.vault=vault }
    func list(_ scope:Scope) -> [AgentChat] {
        threads.values.filter{$0.project==scope.project && $0.client==scope.client}
            .sorted{($0.turns.last?.record.date ?? .distantPast)>($1.turns.last?.record.date ?? .distantPast)}
    }
    func tabs(_ s:Scope) -> [AgentChat] {
        open.compactMap { threads[$0] }.filter { $0.project==s.project && $0.client==s.client }
    }
    func current(_ s:Scope) -> AgentChat? { selected[s].flatMap{threads[$0]} }
    func prepare(_ s:Scope) {
        if !loaded.contains(s) {
            do {
                for chat in try vault.load(s.project,s.client) where threads[chat.id] == nil {
                    threads[chat.id]=chat; saved.insert(chat.id)
                }
                loaded.insert(s)
            } catch { self.error="Couldn’t unlock saved chats. Temporary chats are still available." }
        }
        if current(s)==nil { create(s) }
    }
    func create(_ s:Scope) {
        let chat=AgentChat(id:UUID(),project:s.project,client:s.client,title:"")
        threads[chat.id]=chat
        select(chat.id)
    }
    func select(_ id:UUID) {
        guard let chat=threads[id] else { return }
        if !open.contains(id) { open.append(id) }
        selected[Scope(project:chat.project,client:chat.client)]=id
    }
    func close(_ id:UUID,delete:Bool=false) {
        guard let chat=threads[id], WorkspaceInvestigation.shared.sessions[id]==nil else {return}
        let scope=Scope(project:chat.project,client:chat.client)
        if delete && saved.contains(id) {
            do { try vault.remove(chat); saved.remove(id) }
            catch { self.error="Couldn’t delete the saved conversation.";return }
        }
        open.removeAll{$0==id}
        if delete || (chat.turns.isEmpty && drafts[id,default:""].isEmpty && !saved.contains(id)) {
            threads[id]=nil; drafts[id]=nil; includeHistory[id]=nil
        }
        if selected[scope]==id {
            if let next=tabs(scope).last { select(next.id) } else { create(scope) }
        }
    }
    func save(_ id:UUID) {
        guard let chat=threads[id] else {return}
        do { try vault.save(chat); saved.insert(id) }
        catch { self.error="Couldn’t save the latest changes on this Mac. The chat is still open in memory." }
    }
    func rename(_ id:UUID,_ text:String) {
        let title=String(text.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").prefix(64))
        guard !title.isEmpty,threads[id] != nil else {return}
        threads[id]?.title=title
        if saved.contains(id) {save(id)}
    }
    func finish(_ id:UUID,_ turn:AgentTurn) {
        guard var chat=threads[id],chat.project==turn.record.project,chat.client==turn.record.client,
              !chat.turns.contains(where:{$0.id==turn.id}) else {return}
        if chat.title.isEmpty { chat.title=String(turn.question.split(whereSeparator:{$0.isWhitespace}).joined(separator:" ").prefix(48)) }
        chat.turns.append(turn)
        threads[id]=chat
        if saved.contains(id) {save(id)}
    }
}
#endif
