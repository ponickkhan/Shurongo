#if OLONGHON_WORKSPACE
import Foundation

enum DiagnosticSource: String, CaseIterable, Codable {
    case health = "server.health", log = "logs.search", jobs = "jobs.history"
    var title: String {
        switch self {
        case .health: return "Worker health"
        case .log: return "Sync error log"
        case .jobs: return "Job history"
        }
    }
    var evidence: String {
        switch self {
        case .health: return "h7"
        case .log: return "l9"
        case .jobs: return "j42"
        }
    }
}

enum InvestigationRule: String, Codable, CaseIterable {
    case allow = "Allow", ask = "Ask", block = "Block"
}

// Local lab preferences only. Scope is keyed by project UUID and signed CLI
// kind. A live grant, process ID or approval answer is never stored here.
struct InvestigationPolicy: Codable, Equatable {
    var health: InvestigationRule = .ask
    var log: InvestigationRule = .ask
    var jobs: InvestigationRule = .ask
    static let blocked = Self(health:.block,log:.block,jobs:.block)

    subscript(source: DiagnosticSource) -> InvestigationRule {
        get {
            switch source {
            case .health: return health
            case .log: return log
            case .jobs: return jobs
            }
        }
        set {
            switch source {
            case .health: health = newValue
            case .log: log = newValue
            case .jobs: jobs = newValue
            }
        }
    }

    static func key(_ project: UUID, _ client: InvestigationClient.Kind) -> String {
        "olonghon.local-lab.v1.\(project.uuidString).\(client.rawValue)"
    }
    static func load(_ project: UUID, _ client: InvestigationClient.Kind) -> Self {
        let name = key(project,client)
        guard let entry = UserDefaults.standard.object(forKey:name) else { return Self() }
        guard let data = entry as? Data,
              let value = try? JSONDecoder().decode(Self.self,from:data) else { return .blocked }
        return value
    }
    func save(_ project: UUID, _ client: InvestigationClient.Kind) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data,forKey:Self.key(project,client))
    }
}

enum AgentOperation: String, Codable, CaseIterable {
    case health = "Check worker health"
    case investigation = "Investigate nightly sync"

    var sources: [DiagnosticSource] { self == .health ? [.health] : DiagnosticSource.allCases }
    var prompt: String {
        switch self {
        case .health: return "Check only the current app and worker health in the disposable North lab. Report both statuses."
        case .investigation: return "Investigate the failed nightly sync in the disposable North lab."
        }
    }
}

struct InvestigationPlan {
    let operation: AgentOperation
    let policy: InvestigationPolicy
    let allowed: [DiagnosticSource]
    let extra: [DiagnosticSource]
    let sources: [DiagnosticSource]

    init(_ policy: InvestigationPolicy, includeAsk: Bool, operation: AgentOperation = .investigation) {
        self.operation = operation
        self.policy = policy
        allowed = operation.sources.filter { policy[$0] == .allow }
        extra = operation.sources.filter { includeAsk && policy[$0] == .ask }
        sources = operation.sources.filter { policy[$0] == .allow || (includeAsk && policy[$0] == .ask) }
    }
    var capabilities: [String] { sources.map(\.rawValue) }
    var budget: String {
        let n = sources.count
        return "\(n) \(n == 1 ? "read" : "reads") · \(n) KiB · 5 min"
    }
    var approvalText: String {
        var lines = [operation.rawValue, "Allow once · " + extra.map(\.title).joined(separator:", ")]
        if !allowed.isEmpty { lines.append("Already allowed · " + allowed.map(\.title).joined(separator:", ")) }
        lines.append("Filtered results may go to the AI provider. Denying cancels this run.")
        lines.append(budget + ". Read only. No shell, files or saved connections.")
        return lines.joined(separator:"\n\n")
    }
}
#endif
