#if OLONGHON_WORKSPACE
import Foundation

enum DiagnosticSource: String, CaseIterable, Codable {
    case health = "server.health", log = "logs.search", jobs = "jobs.history", restart = "worker.restart"
    var title: String {
        switch self {
        case .health: return "Worker health"
        case .log: return "Sync error log"
        case .jobs: return "Job history"
        case .restart: return "Restart worker"
        }
    }
    var detail: String {
        switch self {
        case .health: return "App status and worker availability"
        case .log: return "Latest sync error with operator details masked"
        case .jobs: return "Failed job ID, status and reason"
        case .restart: return "Recovery only · Cannot undo a dispatched restart"
        }
    }
    var evidence: String {
        switch self {
        case .health: return "h7"
        case .log: return "l9"
        case .jobs: return "j42"
        case .restart: return ""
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
    // Absence in a previous preview never confers write access.
    var restart: InvestigationRule?
    var tools:[String:ToolRule]?
    var resources:ResourcePolicy?
    var invalid:Bool?
    static let blocked = Self(health:.block,log:.block,jobs:.block,restart:.block,invalid:true)
    subscript(tool:ProjectTool) -> InvestigationRule {
        get {
            if invalid == true { return .block }
            if let binding = tool.resource {
                guard let resources, resources.routes.contains(binding.target.route) else { return .block }
                return resources[binding.target.env,binding.action]
            }
            guard let saved = tools?[tool.Name] else { return .ask }
            if saved.Mode == .block { return .block }
            return saved.Digest == tool.Digest ? saved.Mode : .ask
        }
        set {
            if tools == nil { tools = [:] }
            tools?[tool.Name] = newValue == .ask ? nil : ToolRule(Digest:tool.Digest,Mode:newValue)
            if tools?.isEmpty == true { tools = nil }
        }
    }

    subscript(source: DiagnosticSource) -> InvestigationRule {
        get {
            switch source {
            case .health: return health
            case .log: return log
            case .jobs: return jobs
            case .restart: return restart ?? .ask
            }
        }
        set {
            switch source {
            case .health: health = newValue
            case .log: log = newValue
            case .jobs: jobs = newValue
            case .restart: restart = newValue == .ask ? nil : newValue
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
    case workflow = "Project request"
    case custom = "Lab question"
    case health = "Check worker health"
    case investigation = "Investigate nightly sync"
    case recovery = "Restart failed worker"

    var sources: [DiagnosticSource] {
        switch self {
        case .workflow: return []
        case .health: return [.health]
        case .investigation, .custom: return [.health,.log,.jobs]
        case .recovery: return [.health,.restart]
        }
    }
    var prompt: String {
        switch self {
        case .workflow: return "Use only the connected project tools to complete the user request."
        case .custom: return "Answer the user's question about the disposable North lab. This session is read only."
        case .recovery: return "Restart only the failed sync worker in the disposable North lab. Call worker.restart exactly once with empty arguments. Report only the verified outcome. Do not retry, replay jobs or call other tools."
        case .health: return "Check only the current app and worker health in the disposable North lab. Report both statuses."
        case .investigation: return "Investigate the failed nightly sync in the disposable North lab."
        }
    }
}

enum ToolAccessLimit: Int, CaseIterable {
    case one = 1, five = 5, ten = 10, fifteen = 15
    var seconds: TimeInterval { TimeInterval(rawValue * 60) }
    static func key(_ project: UUID, _ client: InvestigationClient.Kind) -> String {
        "agents.toolAccessMinutes.\(project.uuidString).\(client.rawValue)"
    }
    static func load(_ project: UUID, _ client: InvestigationClient.Kind, defaults:UserDefaults = .standard) -> Self {
        Self(rawValue:defaults.integer(forKey:key(project,client))) ?? .five
    }
}

struct InvestigationPlan {
    let accessLimit:ToolAccessLimit
    let inventory:ProjectInventory?
    let operation: AgentOperation
    let policy: InvestigationPolicy
    let allowed: [DiagnosticSource]
    let extra: [DiagnosticSource]
    let sources: [DiagnosticSource]

    init(_ policy: InvestigationPolicy, includeAsk: Bool, operation: AgentOperation = .investigation, inventory:ProjectInventory? = nil, accessLimit:ToolAccessLimit = .five) {
        self.accessLimit = operation == .workflow ? accessLimit : .five
        self.inventory = inventory
        self.operation = operation
        self.policy = policy
        if operation == .recovery && operation.sources.contains(where:{ policy[$0] == .block || (!includeAsk && policy[$0] == .ask) }) {
            allowed = []; extra = []; sources = []
            return
        }
        allowed = operation.sources.filter { policy[$0] == .allow }
        extra = operation.sources.filter { includeAsk && policy[$0] == .ask }
        sources = operation.sources.filter { policy[$0] == .allow || (includeAsk && policy[$0] == .ask) }
    }
    static func validQuestion(_ value:String) -> Bool {
        !value.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && value.utf8.count <= 1000 && !value.contains("\0")
    }

    var capabilities: [String] {
        if operation == .workflow { return inventory?.selection(policy).keys.sorted() ?? [] }
        return sources.map(\.rawValue)
    }
    var budget: String {
        if operation == .workflow { return "Up to 24 calls · \(accessLimit.rawValue) min" }
        if operation == .recovery { return "1 restart · 2 health checks · 5 min" }
        let n = sources.count
        return "\(n) \(n == 1 ? "read" : "reads") · \(n) KiB · 5 min"
    }
    var approvalText: String {
        var lines = [operation.rawValue, "Allow once · " + extra.map(\.title).joined(separator:", ")]
        if !allowed.isEmpty { lines.append("Already allowed · " + allowed.map(\.title).joined(separator:", ")) }
        lines.append("Filtered results may go to the AI provider. Denying cancels this run.")
        if operation == .recovery {
            lines.append(budget + ". Starts one replacement only if the worker is offline. No saved connections or job replay. Revoking cannot undo a dispatched restart.")
        } else {
            lines.append(budget + ". Read only. No shell, files or saved connections.")
        }
        return lines.joined(separator:"\n\n")
    }
}
#endif
