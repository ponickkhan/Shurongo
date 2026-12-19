#if OLONGHON_WORKSPACE
import Foundation
import Combine
import CryptoKit
import Darwin

// No model content, project names, command lines, credentials or raw errors.
// The snapshot travels with each event so a filtered export remains readable.
struct AgentEvent: Codable {
    let project: UUID
    let agent: String
    let policy: InvestigationPolicy
    var run: UUID?
    var operation: AgentOperation?
    var source: DiagnosticSource?
    var previous: InvestigationRule?
    var bytes: Int?
    var process: Int32?
    var engineVersion: UInt64?
    var localUID = getuid()

    var rules: String {
        let tools = (policy.tools ?? [:]).sorted { $0.key < $1.key }.map { $0.key + " · " + $0.value.Mode.rawValue }
        if operation == .workflow { return (tools + ["Other tools · Ask"]).joined(separator:"   /   ") }
        return DiagnosticSource.allCases.map { $0.title + " · " + policy[$0].rawValue }.joined(separator:"   /   ")
    }
    var search: String {
        [project.uuidString,run?.uuidString ?? "",agent,rules,operation?.rawValue ?? "",
         source?.rawValue ?? "",String(localUID)].joined(separator:" ")
    }
    var label: String {
        let short = String((run ?? project).uuidString.prefix(8))
        return agent + " · " + (operation?.rawValue ?? "Project permissions") + " · " + short
    }
}

// An append-only local journal, separate from optional general activity.
// Each line binds the exact JSON bytes to the preceding digest. A separate
// local head catches truncation on restart. This trusts the macOS account.
@MainActor final class AgentAudit: ObservableObject {
    static let shared: AgentAudit = {
        #if OLONGHON_DIALOG_TEST
        let folder = URL(fileURLWithPath:CommandLine.arguments.last!,isDirectory:true)
        #else
        let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("ShurongoWorkspace/AgentAudit",isDirectory:true)
        #endif
        return AgentAudit(file:folder.appendingPathComponent("events.v1"))
    }()
    @Published private(set) var events: [ActivityEvent] = []
    @Published private(set) var warning: String?
    private let file: URL
    private let preferences: UserDefaults
    private let key: String
    private var head = ""
    private var size: UInt64 = 0
    private enum Problem: Error { case invalid }

    init(file: URL, preferences: UserDefaults = .standard) {
        self.file = file
        self.preferences = preferences
        key = "agent.audit.head." + Self.digest("",Data(file.path.utf8))
        do {
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),
                withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let handle = try locked()
            defer { try? handle.close() }
            let data = try handle.readToEnd() ?? Data()
            let decoder = JSONDecoder()
            var restored = [ActivityEvent]()
            if !data.isEmpty && data.last != 10 { throw Problem.invalid }
            for line in data.split(separator:10,omittingEmptySubsequences:false).dropLast() {
                guard line.count > 65, line[line.startIndex+64] == 32 else { throw Problem.invalid }
                let json = Data(line.dropFirst(65))
                let digest = Self.digest(head,json)
                guard line.prefix(64).elementsEqual(digest.utf8) else { throw Problem.invalid }
                let row = try decoder.decode(ActivityEvent.self,from:json)
                guard row.area == .agents, row.audit != nil else { throw Problem.invalid }
                restored.append(row)
                head = digest
            }
            if let saved = preferences.string(forKey:key), head != saved { throw Problem.invalid }
            size = UInt64(data.count)
            events = restored.reversed()
        } catch {
            warning = "Agent audit unavailable. Check the local journal and its integrity before running agents."
        }
    }

    private static func digest(_ previous:String, _ body:Data) -> String {
        SHA256.hash(data:Data(previous.utf8) + body).map { String(format:"%02x",$0) }.joined()
    }
    private func locked() throws -> FileHandle {
        let fd = open(file.path,O_RDWR | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Problem.invalid }
        var info = stat()
        guard fstat(fd,&info) == 0, info.st_uid == getuid(), info.st_nlink == 1,
              (info.st_mode & S_IFMT) == S_IFREG, (info.st_mode & 0o077) == 0,
              flock(fd,LOCK_EX | LOCK_NB) == 0 else { close(fd); throw Problem.invalid }
        return FileHandle(fileDescriptor:fd,closeOnDealloc:true)
    }
    @discardableResult func append(_ action:String,_ details:AgentEvent,_ outcome:ActivityEvent.Outcome = .info,
                                   at date:Date = Date()) -> Bool {
        guard warning == nil else { return false }
        let event = ActivityEvent(id:UUID(),date:date,area:.agents,action:action,target:details.label,
                                  outcome:outcome,audit:details)
        do {
            let body = try JSONEncoder().encode(event)
            let digest = Self.digest(head,body)
            let record = Data((digest+" ").utf8) + body + Data([10])
            let handle = try locked()
            defer { try? handle.close() }
            guard try handle.seekToEnd() == size else { throw Problem.invalid }
            try handle.write(contentsOf:record)
            try handle.synchronize()
            size += UInt64(record.count)
            head = digest
            preferences.set(head,forKey:key)
            events.insert(event,at:0)
            return true
        } catch {
            warning = "Couldn’t save the agent audit. Further runs are paused. Check storage and reopen the preview."
            return false
        }
    }
}
#endif
