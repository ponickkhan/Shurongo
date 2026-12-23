import Foundation
import Combine

struct ActivityEvent:Codable,Identifiable {
    enum Area:String,Codable,CaseIterable {
        case ssh = "SSH", files = "Files", transfers = "Transfers", tunnels = "Tunnels", hosts = "Hosts", keys = "Keychain"
        #if OLONGHON_WORKSPACE
        case agents = "Agents"
        #endif
        // Keep the original raw value for older logs and JSON exports.
        var displayName:String { self == .hosts ? "Connections" : rawValue }
    }
    enum Outcome:String,Codable,CaseIterable {
        case info = "Info", success = "Success", failed = "Failed", stopped = "Stopped"
    }
    let id:UUID
    let date:Date
    let area:Area
    let action:String
    let target:String
    let outcome:Outcome
    #if OLONGHON_WORKSPACE
    var audit: AgentEvent?
    #endif

    func matches(_ query:String,area:Area?,outcome:Outcome?,since:Date?) -> Bool {
        if let area,area != self.area { return false }
        if let outcome,outcome != self.outcome { return false }
        if let since,date < since { return false }
        #if OLONGHON_WORKSPACE
        if let audit, !query.isEmpty, audit.search.localizedCaseInsensitiveContains(query) { return true }
        #endif
        return query.isEmpty || [action,target,self.area.displayName,self.area.rawValue,self.outcome.rawValue].contains { $0.localizedCaseInsensitiveContains(query) }
    }
}

struct ActivityDay:Identifiable {
    let id:Date
    let events:[ActivityEvent]
    static func sections(_ events:[ActivityEvent],calendar:Calendar = .current) -> [ActivityDay] {
        Dictionary(grouping:events) { calendar.startOfDay(for:$0.date) }
            .map { ActivityDay(id:$0.key,events:$0.value) }.sorted { $0.id > $1.id }
    }
}

// Only store selected metadata. No credentials, paths, shell streams or raw errors.
extension Host {
    var logTarget:String { hostname + (port.isEmpty ? "" : ":" + port) }
}
extension Location {
    var logTarget:String {
        switch provider {
        case .local: return "This Mac"
        case .sftp: return "SFTP · " + Host(address:account,port:sftpPort.map(String.init) ?? "").logTarget
        case .s3: return bucket.isEmpty ? "Amazon S3" : "S3 · " + bucket
        }
    }
}
extension Tunnel {
    var logTarget:String { rule.kind.rawValue + " · Port " + (UInt16(rule.listen).map(String.init) ?? "invalid") }
}

@MainActor final class ActivityLog:ObservableObject {
    static let limit = 500
    #if TESTING || OLONGHON_PREVIEW
    static let shared = ActivityLog(file:nil)
    #else
    static let shared = ActivityLog(file:fm.urls(for:.applicationSupportDirectory,in:.userDomainMask).first?
        .appendingPathComponent("Shurongo/Activity/events.json"))
    #endif
    @Published private(set) var events:[ActivityEvent] = []
    @Published private(set) var warning:String?
    @Published var enabled:Bool {
        didSet { if file != nil { preferences.set(!enabled,forKey:"activity.disabled") } }
    }
    private let preferences:UserDefaults
    var persistsOnDisk:Bool { file != nil }
    private let file:URL?
    private let writer = DispatchQueue(label:"shurongo.activity",qos:.utility)
    init(file:URL?,preferences:UserDefaults = .standard) {
        self.preferences = preferences
        self.file = file
        enabled = file == nil || !preferences.bool(forKey:"activity.disabled")
        guard let file,fm.fileExists(atPath:file.path) else { return }
        do {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .millisecondsSince1970
            let stored = try decoder.decode([ActivityEvent].self,from:Data(contentsOf:file))
            events = Array(stored.prefix(Self.limit))
        } catch { warning = "The saved log could not be read. Clear it to start a new log on disk." }
    }
    func record(_ area:ActivityEvent.Area,_ action:String,_ target:String,_ outcome:ActivityEvent.Outcome = .info) {
        guard enabled else { return }
        let safe = String(target.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(256))
        events.insert(ActivityEvent(id:UUID(),date:Date(),area:area,action:action,target:safe,outcome:outcome),at:0)
        if events.count > Self.limit { events.removeLast() }
        if warning == nil { persist() }
    }
    func clear() {
        events.removeAll()
        warning = nil
        persist()
    }
    func flush() { writer.sync {} }

    private func persist() {
        guard let file else { return }
        let snapshot = events
        writer.async {
            do {
                if snapshot.isEmpty {
                    if fm.fileExists(atPath:file.path) { try fm.removeItem(at:file) }
                    return
                }
                let folder = file.deletingLastPathComponent()
                try fm.createDirectory(at:folder,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .millisecondsSince1970
                try encoder.encode(snapshot).write(to:file,options:.atomic)
                try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
            } catch {
                DispatchQueue.main.async { self.warning = "Couldn’t update the log on disk. Recent changes may only be visible in this session." }
            }
        }
    }
    static func export(_ events:[ActivityEvent]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(events)
    }
}
