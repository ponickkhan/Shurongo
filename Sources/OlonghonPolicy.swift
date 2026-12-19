#if OLONGHON_WORKSPACE
import Foundation

// These are local user settings. No environment, risk estimate, grant or
// expected result from MCP is accepted as input to the engine.
enum ChangeProfile:String,CaseIterable,Codable {
    case off = "Off", protected = "Protected", balanced = "Balanced", autonomous = "Autonomous", custom = "Custom"
}

struct ChangePolicy:Codable,Equatable {
    var profile:ChangeProfile = .off
    var fields = ""
    var services = ""
    var automaticRows = 0
    var automaticStart = false
    // Absent on previously saved policies, which keep their manual scope.
    var discover:Bool?
    var containerChanges:Bool?
    var containerLogs:Bool?
    var containerExec:Bool?
    func enables(_ action:ResourceAction)->Bool {
        guard automatic else { return false }
        switch action {
        case .docker_logs: return containerLogs == true
        case .docker_exec: return containerExec == true
        default: return action.dockerChange && managesContainers
        }
    }
    var managesContainers:Bool { automatic && containerChanges == true }
    var automatic:Bool { discover == true && profile != .off }

    var normalized:ChangePolicy {
        var value = self
        if automatic { value.fields = ""; value.services = ""; value.automaticStart = false }
        if !automatic {
            value.containerChanges = nil
            value.containerLogs = nil
            value.containerExec = nil
        }
        return value
    }
    static func names(_ source:String)->[String] {
        source.isEmpty ? [] : source.split(separator:",",omittingEmptySubsequences:false).map {
            String($0).trimmingCharacters(in:.whitespaces)
        }
    }
    var columns:[String] { Self.names(fields) }
    var units:[String] { Self.names(services) }
    func valid(_ env:SessionEnvironment)->Bool {
        guard profile != .off else { return true }
        guard profile != .autonomous || [.local,.development].contains(env),
              (0...10).contains(automaticRows), fields.utf8.count <= 512, services.utf8.count <= 512,
              automatic || !columns.isEmpty || !units.isEmpty else { return false }
        if automatic { return fields.isEmpty && services.isEmpty }
        return columns.allSatisfy {
            let parts = $0.split(separator:".",omittingEmptySubsequences:false)
            return parts.count == 2 && parts[1] != "id" && parts.allSatisfy { QueryScope.identifier(String($0)) }
        } && units.allSatisfy { ServiceChange.validUnit($0) }
    }
    func threshold(_ env:SessionEnvironment)->Int {
        guard env != .production else { return 0 }
        switch profile {
        case .off,.protected: return 0
        case .balanced: return env == .staging ? 0 : 1
        case .autonomous: return 10
        case .custom: return automaticRows
        }
    }
    func canStart(_ env:SessionEnvironment)->Bool {
        guard env != .production else { return false }
        switch profile {
        case .off,.protected: return false
        case .balanced,.autonomous: return env != .staging
        case .custom: return automaticStart
        }
    }
    func adjustments(_ policy:ResourcePolicy,env:SessionEnvironment)->[ResourceAction] {
        guard profile != .off,!automatic else { return [] }
        var actions:[ResourceAction] = []
        if !columns.isEmpty { actions.append(.sql) }
        if !units.isEmpty {
            actions.append(.terminal)
            if canStart(env) { actions.append(.restart_failed) }
        }
        return actions.filter { policy[env,$0] == .ask }
    }
    func summary(_ env:SessionEnvironment)->String {
        if profile == .off { return "SQL writes and service changes from the terminal are blocked." }
        if env == .production { return "Ask before a single-row update or service change. Block inserts and batches." }
        var parts:[String] = []
        if threshold(env) > 0 && (automatic || !columns.isEmpty) {
            parts.append("updates with an expected value (up to \(threshold(env)) per call)")
        }
        if canStart(env) && (!units.isEmpty || (automatic && profile == .autonomous)) { parts.append("service starts") }
        return parts.isEmpty ? "Ask before every supported change." : "Allow "+parts.joined(separator:" and ")+" without asking. Review other changes."
    }
}

struct ServiceChange {
    let verb,unit:String
    static func validUnit(_ unit:String)->Bool {
        unit.range(of:#"\A[A-Za-z0-9][A-Za-z0-9_-]{0,62}\z"#,options:.regularExpression) != nil
    }
    init?(_ source:String) {
        let words = source.split(separator:" ").map(String.init)
        guard words.count == 3, words[0] == "systemctl", ["start","restart","reload"].contains(words[1]),
              words[2].hasSuffix(".service"),Self.validUnit(String(words[2].dropLast(8))) else { return nil }
        verb = words[1]
        unit = String(words[2].dropLast(8))
    }
    var preview:String { "systemctl "+verb+" "+unit+".service" }
    var command:String {
        let ctl = "/usr/bin/systemctl --no-pager --no-ask-password "
        return ctl+verb+" "+unit+".service && "+ctl+"is-active --quiet "+unit+".service && /usr/bin/printf 1"
    }
}

struct RiskDecision {
    let mode:InvestigationRule
    // Only fixed, non-sensitive reason strings can reach the journal.
    let reason:String
    init(_ mode:InvestigationRule,_ reason:String) { self.mode = mode; self.reason = reason }
}

enum OlonghonPolicy {
    // The inventory permission is a prerequisite. Existing discovery grants
    // never opt into lifecycle operations on upgrade.
    static func docker(_ action:ResourceAction,policy:ResourcePolicy,env:SessionEnvironment)->InvestigationRule {
        let settings = policy.changes(env)
        guard settings.enables(action),settings.valid(env) else { return .block }
        let listing = policy[env,.docker_containers]
        let override = policy.overrides[ResourcePolicy.key(env,action)]
        let terminal = action == .docker_exec ? policy[env,.terminal] : .allow
        if listing == .block || override == .block || terminal == .block { return .block }
        guard listing == .allow,terminal == .allow,override != .ask,[.development,.local].contains(env) else { return .ask }
        switch settings.profile {
        case .autonomous: return .allow
        case .balanced: return action == .docker_start || action.dockerDiagnostic ? .allow : .ask
        case .custom: return override == .allow ? .allow : .ask
        case .protected,.off: return .ask
        }
    }

    static func diagnostic(_ plan:DockerDiagnostic,policy:ResourcePolicy,env:SessionEnvironment)->RiskDecision {
        var mode = policy[env,plan.action]
        if let parent = plan.inherits {
            let inherited = policy[env,parent]
            if inherited == .block { return RiskDecision(.block,parent.label+" is blocked") }
            if inherited == .ask && mode == .allow { mode = .ask }
        }
        if plan.sensitive && mode == .allow { mode = .ask }
        return RiskDecision(mode,plan.reason)
    }

    static func recovery(_ unit:String,policy:ResourcePolicy,env:SessionEnvironment)->RiskDecision {
        let limits = policy.changes(env)
        guard limits.valid(env),(limits.automatic || limits.units.contains(unit)),policy[env,.restart_failed] != .block,
              policy[env,.service_status] != .block else { return RiskDecision(.block,"Service outside recovery policy") }
        let silent = (!limits.automatic || limits.profile == .autonomous) && limits.canStart(env) && policy[env,.restart_failed] == .allow && policy[env,.service_status] == .allow
        return RiskDecision(silent ? .allow : .ask,"Start failed service")
    }
    static func evaluate(_ plan:AgentPlan, policy:ResourcePolicy, env:SessionEnvironment)->RiskDecision {
        let changes = policy.changes(env)
        let sql = policy[env,.sql], terminal = policy[env,.terminal]
        func apply(_ base:InvestigationRule,_ automatic:Bool,_ reason:String)->RiskDecision {
            if base == .block { return RiskDecision(.block,"Blocked by the action rule") }
            if base == .ask { return RiskDecision(.ask,reason+" · Ask is enabled") }
            return RiskDecision(automatic ? .allow : .ask,reason)
        }
        switch plan {
        case .sql: return RiskDecision(sql,"SQL read")
        case .terminal(let pipeline):
            if let parent = pipeline.inherits {
                let rule = policy[env,parent]
                if rule == .block || terminal == .block { return RiskDecision(.block,parent.label+" is blocked") }
                return apply(terminal,rule == .allow,parent.label+" rule")
            }
            return RiskDecision(terminal,"Diagnostic pipeline")
        case .write(let write):
            guard changes.profile != .off, changes.valid(env),
                  write.scope == policy.scope(env),
                  (changes.automatic || write.fields.allSatisfy({ changes.columns.contains(write.table+"."+$0) })) else {
                return RiskDecision(.block,"Outside the writable columns")
            }
            if changes.automatic && (AgentDiscovery.sensitive(write.table) || write.fields.contains(where:AgentDiscovery.sensitive)) {
                return RiskDecision(.block,"Restricted identifier")
            }
            if env == .production && (write.insert || write.count > 1) {
                return RiskDecision(.block,"Production prohibits inserts and batches")
            }
            if write.insert { return apply(sql,false,"Insert · new record") }
            if env == .production { return apply(sql,false,"Production update") }
            guard write.guarded else { return apply(sql,false,"Update without an expected value") }
            let automatic = write.count <= changes.threshold(env)
            let rows = write.count == 1 ? "1 row" : "\(write.count) rows"
            let detail = changes.threshold(env) == 0 ? "review required" : "automatic limit \(changes.threshold(env))"
            return apply(sql,automatic,"Guarded update · "+rows+" · "+detail)
        case .service(let operation):
            guard changes.profile != .off, changes.valid(env),(changes.automatic || changes.units.contains(operation.unit)) else {
                return RiskDecision(.block,"Outside the permitted services")
            }
            let recovery = policy[env,.restart_failed], status = policy[env,.service_status]
            if recovery == .block || status == .block { return RiskDecision(.block,"Service access is blocked") }
            let silent = (!changes.automatic || changes.profile == .autonomous) && changes.canStart(env) && operation.verb == "start" && recovery == .allow && status == .allow
            return apply(terminal,silent,"Service "+operation.verb+(silent ? " · within automatic limits" : " · review required"))
        }
    }
}
#endif

#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
func verifyChangePolicy()throws {
    var policy = ResourcePolicy()
    func sql(_ q:String)throws -> AgentPlan {
        var parser = try AgentSQL(q,scope:QueryScope())
        return try parser.plan()
    }
    func rule(_ p:AgentPlan,_ env:SessionEnvironment = .development)->InvestigationRule {
        OlonghonPolicy.evaluate(p,policy:policy,env:env).mode
    }
    let one = try sql("update jobs set state = 'ready' where id = 1 and state = 'held'")
    let two = try sql("update jobs set state = 'ready' where id in (1, 2) and state = 'held'")
    let other = try sql("update jobs set secret = 2 where id = 1")
    let blind = try sql("update jobs set state = 'ready' where id = 1")
    let insert = try sql("insert into jobs (id, state) values (8, 'ready')")
    let service = AgentPlan.service(ServiceChange("systemctl start sync.service")!)
    let restart = AgentPlan.service(ServiceChange("systemctl restart sync.service")!)
    let outside = AgentPlan.service(ServiceChange("systemctl start other.service")!)
    let balanced = ChangePolicy(profile:.balanced,fields:"jobs.state",services:"sync")
    precondition(balanced.adjustments(policy,env:.production).isEmpty)
    precondition(balanced.adjustments(policy,env:.development) == [.sql,.terminal,.restart_failed])
    for env in SessionEnvironment.allCases {
        policy[env,.sql] = .allow
        policy[env,.terminal] = .allow
        policy[env,.restart_failed] = .allow
        precondition(rule(one,env) == .block && rule(service,env) == .block)
        policy.setChanges(balanced,environment:env)
        precondition(rule(restart,env) == .ask && rule(outside,env) == .block && rule(other,env) == .block)
    }
    precondition(rule(one) == .allow && rule(two) == .ask && rule(blind) == .ask && rule(insert) == .ask)
    precondition(rule(one,.staging) == .ask && rule(service,.staging) == .ask)
    precondition(rule(one,.production) == .ask && rule(two,.production) == .block && rule(insert,.production) == .block)
    precondition(rule(service) == .allow && rule(service,.production) == .ask)
    policy[.development,.restart_failed] = .block
    precondition(rule(service) == .block)
    policy.setChanges(ChangePolicy(profile:.custom,fields:"jobs.state",automaticRows:2),environment:.development)
    precondition(rule(two) == .allow)
    policy[.development,.sql] = .ask
    precondition(rule(two) == .ask)
    policy[.development,.sql] = .block
    precondition(rule(one) == .block)
    policy[.development,.sql] = .allow
    policy.setChanges(ChangePolicy(profile:.protected,fields:"jobs.state"),environment:.development)
    precondition(rule(one) == .ask)
    precondition(!ChangePolicy(profile:.autonomous,fields:"jobs.state").valid(.production))
    precondition(!ChangePolicy(profile:.custom,fields:"jobs.*").valid(.development))
    policy.setScope(QueryScope(database:"other",schema:"reports"),environment:.development)
    precondition(policy.changes(.development).profile == .off)
    for bad in ["update jobs set state = 'done'","delete from jobs","drop table jobs",
                "update jobs set id = 42 where id = 1","update jobs set state = 1 where id = 1 or id = 2",
                "update jobs set state = 1 where id in (1,1)","update jobs set state = 1 where id = 1; select * from jobs",
                "update jobs set state = 1 where id in (1,2,3,4,5,6,7,8,9,10,11)",
                "update jobs set state = 1 where id = 1 and amount = 2",
                "insert into jobs (id,state) values (1,now())","update other.jobs set state = 1 where id = 1"] {
        precondition((try? sql(bad)) == nil)
    }
    for bad in ["systemctl start sync.service; date","systemctl restart sync.service | wc -l","systemctl stop sync.service","systemctl start --all"] {
        precondition(ServiceChange(bad) == nil && (try? AgentCommand(bad)) == nil)
    }
    precondition((try? one.verified(Data("1\n1\n1\n".utf8))) == nil)
    precondition((try? service.verified(Data("0".utf8))) == nil)
    print("PASS profile limits, explicit IDs, protected writes, service scope, legacy rules and commit receipts")
}
#endif
