#if OLONGHON_WORKSPACE
import Foundation
import CryptoKit
import Darwin

// The saved host determines the environment. The model can request an action
// using a constrained language but cannot choose a policy or connection.
enum ResourceAction:String,CaseIterable {
    case sql, terminal, postgres_catalog, linux_services, docker_containers
    case docker_start, docker_stop, docker_restart, docker_logs, docker_exec
    case uptime, disk, server_metrics, service_status, horizon_status, error_count, database_activity, restart_failed
    var label:String {
        switch self {
        case .postgres_catalog: return "PostgreSQL catalog"
        case .linux_services: return "Linux services"
        case .docker_containers: return "Docker containers"
        case .docker_logs: return "Container logs"
        case .docker_exec: return "Container commands"
        case .docker_start: return "Start container"
        case .docker_stop: return "Stop container"
        case .docker_restart: return "Restart container"
        case .sql: return "SQL"
        case .terminal: return "Terminal"
        case .uptime: return "Host uptime"
        case .disk: return "Root disk usage"
        case .server_metrics: return "Server metrics"
        case .service_status: return "Service status"
        case .horizon_status: return "Laravel Horizon · Supervisor status"
        case .error_count: return "Error count"
        case .database_activity: return "Database activity"
        case .restart_failed: return "Restart failed service"
        }
    }
    var dockerDiagnostic:Bool { self == .docker_logs || self == .docker_exec }
    var usesContainer:Bool { dockerChange || dockerDiagnostic }
    var dockerChange:Bool { [.docker_start,.docker_stop,.docker_restart].contains(self) }
    var inventory:Bool { [.postgres_catalog,.linux_services,.docker_containers].contains(self) }
    var dynamic:Bool { self == .sql || self == .terminal }
    var service:Bool { [.service_status,.error_count,.restart_failed].contains(self) }
    func baseline(_ environment:SessionEnvironment)->InvestigationRule {
        switch self {
        case .postgres_catalog,.linux_services,.docker_containers,.docker_start,.docker_stop,.docker_restart,.docker_logs,.docker_exec: return .block
        case .sql,.terminal: return environment == .production ? .block : .ask
        case .restart_failed: return environment == .production ? .block : .ask
        case .database_activity: return [.production,.staging].contains(environment) ? .ask : .allow
        case .server_metrics: return .ask
        case .error_count: return environment == .production ? .ask : .allow
        default: return .allow
        }
    }
}

// Grants cover the reviewed route fingerprints only. A replacement route
// or an edited environment needs fresh consent even if its alias is reused.
struct ResourcePolicy:Codable,Equatable {
    var routes:Set<String> = []
    var overrides:[String:InvestigationRule] = [:]
    var scopes:[String:QueryScope]?
    var changePolicies:[String:ChangePolicy]?
    func changes(_ env:SessionEnvironment)->ChangePolicy { changePolicies?[env.rawValue] ?? ChangePolicy() }
    mutating func setChanges(_ value:ChangePolicy,environment:SessionEnvironment) {
        guard value.valid(environment) else { return }
        if value.profile == .off {
            if changes(environment).profile != .off && self[environment,.restart_failed] == .allow {
                self[environment,.restart_failed] = .ask
            }
            changePolicies?[environment.rawValue] = nil
            if changePolicies?.isEmpty == true { changePolicies = nil }
        } else {
            if changePolicies == nil { changePolicies = [:] }
            changePolicies?[environment.rawValue] = value
        }
    }
    func scope(_ env:SessionEnvironment)->QueryScope { scopes?[env.rawValue] ?? QueryScope() }
    mutating func setScope(_ scope:QueryScope,environment:SessionEnvironment) {
        guard scope.valid, scope != self.scope(environment) else { return }
        if scopes == nil { scopes = [:] }
        scopes?[environment.rawValue] = scope
        setChanges(ChangePolicy(),environment:environment)
        // Changing the data source must not silently move an Allow grant.
        if self[environment,.sql] == .allow { self[environment,.sql] = .ask }
    }
    static func key(_ environment:SessionEnvironment,_ action:ResourceAction)->String {
        environment.rawValue+"."+action.rawValue
    }
    subscript(environment:SessionEnvironment,action:ResourceAction)->InvestigationRule {
        get {
            let settings = changes(environment)
            let active = settings.automatic && settings.valid(environment)
            let override = overrides[Self.key(environment,action)]
            if action == .horizon_status { return self[environment,.service_status] }
            if action == .server_metrics {
                let disk = self[environment,.disk]
                if disk == .block || override == .block { return .block }
                return override == .allow && disk == .allow ? .allow : .ask
            }
            if action.usesContainer {
                return OlonghonPolicy.docker(action,policy:self,env:environment)
            }
            if action.inventory {
                guard active else { return .block }
                if action == .postgres_catalog { return self[environment,.sql] }
                if action == .linux_services { return self[environment,.service_status] }
                return override ?? .allow
            }
            if let override { return override }
            if active && (action.dynamic || action == .restart_failed) {
                return environment == .production ? .ask : .allow
            }
            return action.baseline(environment)
        }
        // Preserve an explicit block or request for review across profile changes.
        set { overrides[Self.key(environment,action)] = newValue }
    }
    mutating func reset(_ env:SessionEnvironment) {
        setChanges(ChangePolicy(),environment:env)
        for action in ResourceAction.allCases { overrides[Self.key(env,action)] = nil }
    }
}

struct ResourceHost:Equatable,Identifiable {
    let host:Host
    let env:SessionEnvironment
    let route:String
    var id:UUID { host.id }
    var alias:String { env.rawValue.lowercased()+"_"+id.uuidString.lowercased().replacingOccurrences(of:"-",with:"").prefix(10) }
}

struct ResourceCatalog:Equatable {
    var hosts:[ResourceHost] = []
    var issues:[AgentSSHProblem] = []
    var files = 0
    var tunnels = 0
    var environments:[SessionEnvironment] {
        SessionEnvironment.allCases.filter { env in hosts.contains { $0.env == env } }
    }
    static func load(_ id:UUID)->Self {
        guard let bytes = UserDefaults.standard.data(forKey:ProjectStore.key),
              let all = try? JSONDecoder().decode([Project].self,from:bytes),
              all.filter({ $0.id == id }).count == 1, let project = all.first(where:{ $0.id == id }), project.valid else { return Self() }
        return resolve(project,.current())
    }
    static func resolve(_ project:Project,_ catalog:ProjectCatalog,defaults:UserDefaults = .standard)->Self {
        var result = Self()
        result.files = Set(project.folders.compactMap { $0.target?.id }).count
        result.tunnels = project.tunnels.count
        let links = project.terminals.compactMap { pane -> ProjectLink? in
            if case .ssh(let link) = pane { return link }
            return nil
        }
        let grouped = Dictionary(grouping:catalog.hosts,by: \.id)
        let slots = Dictionary(grouping:links,by: \.id)
        let identities = Set(SSHIdentity.decode(defaults.data(forKey:SSHIdentity.storage) ?? Data()).map(\.id))
        var seen = Set<UUID>()
        for link in links where seen.insert(link.id).inserted {
            let matches = grouped[link.id] ?? []
            guard matches.count == 1, let host = matches.first else {
                let message = matches.isEmpty ? "Saved host removed. Choose a replacement in Terminals." :
                    "Duplicate saved host IDs. Choose a different host in Terminals."
                result.issues.append(.init(link:link,host:nil,reason:message))
                continue
            }
            var reasons = AgentSSHProblem.requirements(host,identities:identities)
            let current = ProjectLink.ssh(host)
            if slots[link.id]?.contains(where:{ !$0.matches(current) || $0.environment != host.environment }) == true {
                reasons.append("The saved connection changed. Review it and update the project link.")
            }
            guard reasons.isEmpty, let env = host.environment else {
                result.issues.append(.init(link:link,host:host,reason:reasons.joined(separator:" ")))
                continue
            }
            let route = link.fingerprint.map { String(format:"%02x",$0) }.joined()
            result.hosts.append(.init(host:host,env:env,route:route))
        }
        let snapshot = result.hosts
        result.hosts = snapshot.filter { item in
            if let conflict = snapshot.first(where: { other in
                item.id != other.id && (item.alias == other.alias ||
                (item.env != other.env && item.host.hostname.lowercased() == other.host.hostname.lowercased() &&
                 (UInt16(item.host.port) ?? 22) == (UInt16(other.host.port) ?? 22)))
            }) {
                let alias = item.alias == conflict.alias
                let message = alias ? "Same agent alias as \(conflict.host.title). Replace one terminal." :
                    "Same server as \(conflict.host.title), marked \(conflict.env.rawValue). Check both environments."
                result.issues.append(.init(link:slots[item.id]?.first ?? .ssh(item.host),host:alias ? nil : item.host,reason:message))
                return false
            }
            return true
        }
        if result.hosts.count > 64 {
            result.issues += result.hosts.map { .init(link:.ssh($0.host),host:nil,reason:"Project exceeds the 64-host limit. Remove unused terminals.") }
            result.hosts = []
        }
        return result
    }
    var tools:[ProjectTool] {
        hosts.flatMap { target in ResourceAction.allCases.map { ResourceBinding(target:target,action:$0).tool } }
    }
}

protocol SSHDispatchGate: AnyObject {
    var live:Bool { get }
    func dispatch(_ process:Process) throws
}
extension SessionGate: SSHDispatchGate {}

extension ResourceHost {
    // Called off the main actor after authorization. Use an explicit identity,
    // no user SSH configuration, no agent, prompts, multiplexing or forwarding.
    func runSSH(_ remote:String,input payload:String?,limit:Int,timeout:TimeInterval = 10,watchInput:Data?=nil,gate:SSHDispatchGate,current:()->Bool)throws ->Data {
        try checkHost(host.address)
        let path:String
        if let id = host.identityID { path = try SSHIdentity.resolve(id).path }
        else if let key = host.keyPath { path = key; _ = try SSHIdentity.digest(key) }
        else { throw LabError.invalid }
        let process = Process(),pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh")
        process.environment = ["PATH":"/usr/bin:/bin","SSH_ASKPASS_REQUIRE":"never","LC_ALL":"C"]
        var args = ["-F","/dev/null","-T","-oBatchMode=yes","-oStrictHostKeyChecking=yes","-oUpdateHostKeys=no",
                    "-oForwardAgent=no","-oIdentityAgent=none","-oClearAllForwardings=yes","-oControlPath=none",
                    "-oConnectTimeout=4","-oNumberOfPasswordPrompts=0","-oPreferredAuthentications=publickey"]
        #if OLONGHON_DIALOG_TEST || SECURITY_WATCH_LAB
        guard host.hostname == "127.0.0.1", host.username == "investigator", path.hasSuffix("/identity"),
              path.contains("/build/chat-test.") else { throw LabError.invalid }
        let known = URL(fileURLWithPath:path).deletingLastPathComponent().appendingPathComponent("known_hosts").path
        args += ["-oGlobalKnownHostsFile=/dev/null","-oUserKnownHostsFile=\""+known+"\""]
        #endif
        args += try SSHIdentity.fileOptions(path)
        process.arguments = args + ["-p",String(UInt16(host.port) ?? 22),host.address,remote]
        if let watchInput {
            // Send the server watch and its destination credentials only on stdin.
            // A bounded, prefilled local socket avoids temp files and pipe deadlocks.
            guard payload==nil,gate is MonitorGate,watchInput.count<=98304 else { throw LabError.invalid }
            var pair=[Int32](repeating:0,count:2)
            guard socketpair(AF_UNIX,SOCK_STREAM,0,&pair)==0 else { throw LabError.service }
            let reader=FileHandle(fileDescriptor:pair[0],closeOnDealloc:true)
            defer { Darwin.close(pair[1]) }
            var size:Int32=131072
            guard setsockopt(pair[1],SOL_SOCKET,SO_SNDBUF,&size,socklen_t(MemoryLayout<Int32>.size))==0,
                  watchInput.withUnsafeBytes({ Darwin.send(pair[1],$0.baseAddress,$0.count,MSG_DONTWAIT) })==watchInput.count
            else { throw LabError.service }
            process.standardInput=reader
        } else if let sql = payload {
            let input = Pipe()
            guard sql.utf8.count < 4096 else { throw LabError.invalid }
            try input.fileHandleForWriting.write(contentsOf:Data(sql.utf8))
            try input.fileHandleForWriting.close()
            process.standardInput = input
        } else { process.standardInput = FileHandle.nullDevice }
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        let reader = pipe.fileHandleForReading
        defer { try? reader.close() }
        let fd = reader.fileDescriptor
        guard fcntl(fd,F_SETFL,O_NONBLOCK) != -1, current() else { throw LabError.invalid }
        try gate.dispatch(process)
        defer { if process.isRunning { process.terminate() } }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        var bytes = Data(), buffer = [UInt8](repeating:0,count:min(16384,limit+1))
        var eof = false
        while !eof || process.isRunning {
            guard gate.live, ProcessInfo.processInfo.systemUptime <= deadline else { throw LabError.service }
            if !eof {
                let n = Darwin.read(fd,&buffer,buffer.count)
                if n > 0 {
                    guard bytes.count+n <= limit else { throw LabError.service }
                    bytes.append(contentsOf:buffer.prefix(n))
                    continue
                }
                if n == 0 { eof = true }
                else if errno != EAGAIN && errno != EINTR { throw LabError.service }
            }
            usleep(20_000)
        }
        guard process.terminationStatus == 0, current() else { throw LabError.service }
        return bytes
    }
}

struct ResourceBinding:Equatable {
    let target:ResourceHost
    let action:ResourceAction
    var name:String { "shurongo."+target.alias+"."+action.rawValue }
    var tool:ProjectTool {
        let hash = SHA256.hash(data:Data(("v1."+name+"."+target.route).utf8)).map { String(format:"%02x",$0) }.joined()
        return ProjectTool(Name:name,Digest:hash,Description:action.label,ReadOnly:!action.dynamic && !action.dockerChange && action != .docker_exec && action != .restart_failed,resource:self)
    }
    func dynamicPlan(_ arguments:String,scope:QueryScope)throws ->AgentPlan {
        let args = try JSONDecoder().decode([String:String].self,from:Data(arguments.utf8))
        guard args.count == 3, args["action"] == action.rawValue, args["target"] == target.alias else { throw LabError.invalid }
        switch action {
        case .sql:
            guard let query = args["query"],query.utf8.count <= 480 else { throw LabError.invalid }
            var parser = try AgentSQL(query,scope:scope)
            return try parser.plan()
        case .terminal:
            guard let source = args["command"] else { throw LabError.invalid }
            if let op = ServiceChange(source) { return .service(op) }
            return .terminal(try AgentCommand(source))
        default: throw LabError.invalid
        }
    }
    func service(_ arguments:String)throws ->String {
        guard !action.dynamic else { throw LabError.invalid }
        let args = try JSONDecoder().decode([String:String].self,from:Data(arguments.utf8))
        guard args["target"] == target.alias, args["action"] == action.rawValue,
              args.count == (action.service ? 3 : 2) else { throw LabError.invalid }
        guard action.service else { return "" }
        guard let unit = args["service"],unit.range(of:#"\A[A-Za-z0-9][A-Za-z0-9_-]{0,62}\z"#,options:.regularExpression) != nil else { throw LabError.invalid }
        return unit
    }
    func details(_ arguments:String,policy:ResourcePolicy?)->String? {
        if action.inventory {
            guard let policy,(try? offset(arguments)) != nil else { return nil }
            let scope = policy.scope(target.env)
            let subject = action == .postgres_catalog ? scope.database+" / "+scope.schema : action.label
            return "\(target.env.rawValue) · \(target.host.title)\n\(target.host.address)\n\n\(subject)\n\nShare names and status or column metadata with the AI provider. No row data, log text or environment variables."
        }
        if action.dynamic {
            guard let policy, let plan = try? dynamicPlan(arguments,scope:policy.scope(target.env)) else { return nil }
            let decision = OlonghonPolicy.evaluate(plan,policy:policy,env:target.env)
            guard decision.mode != .block else { return nil }
            let warning = plan.changes ? "This changes the host. Revoking access cannot undo it." : "The result may contain sensitive data."
            return "\(target.env.rawValue) · \(target.host.title)\n\(target.host.address):\(target.host.port.isEmpty ? "22" : target.host.port)\n\n"+decision.reason+"\n"+plan.preview+"\n\n"+warning+" Results go to the AI provider."
        }
        guard let unit = try? service(arguments) else { return nil }
        let label = action.label + (unit.isEmpty ? "" : " · "+unit+".service")
        if action == .server_metrics {
            return "\(target.env.rawValue) · \(target.host.title)\n\(target.host.projectAddress)\n\nShare one fresh CPU, memory, root disk and network sample plus up to 12 process names, IDs, CPU and memory figures with the AI provider. Excludes command lines."
        }
        let effect = action == .restart_failed ? "Starts the service only if it is failed. This can’t be undone." : "Returns a status or count only."
        return "\(target.env.rawValue) · \(target.host.title)\n\(target.host.address):\(target.host.port.isEmpty ? "22" : target.host.port) · \(target.alias)\n\n\(label)\n\n\(effect)"
    }

    func command(_ arguments:String)throws ->String {
        let unit = try service(arguments)+".service"
        let system = "/usr/bin/systemctl --no-pager --no-ask-password"
        switch action {
        case .sql,.terminal,.postgres_catalog,.linux_services,.docker_containers,.docker_start,.docker_stop,.docker_restart,.docker_logs,.docker_exec: throw LabError.invalid
        case .server_metrics: return ServerMetrics.command
        case .horizon_status: return HorizonStatus.command
        case .uptime: return "/usr/bin/cut -d. -f1 /proc/uptime"
        case .disk: return #"/bin/df -P / | /usr/bin/awk 'NR==2 { sub(/%$/, "", $5); print $5 }'"#
        case .service_status: return system+" show -p ActiveState --value "+unit
        case .error_count:
            return "/bin/bash -o pipefail -c '/usr/bin/journalctl --quiet --no-pager --since \"15 minutes ago\" -p err -u "+unit+" -o json | /usr/bin/wc -l'"
        case .database_activity:
            return #"/usr/bin/env PGOPTIONS='-c default_transaction_read_only=on -c statement_timeout=2500' /usr/bin/psql -X -w -A -t -h /var/run/postgresql -d postgres -c "SELECT count(*) FROM pg_catalog.pg_stat_activity WHERE state = 'active' AND pid <> pg_catalog.pg_backend_pid()""#
        case .restart_failed:
            return system+" is-failed --quiet "+unit+" && "+system+" start "+unit+" && "+system+" is-active --quiet "+unit+" && /usr/bin/printf 1"
        }
    }
    func filtered(_ bytes:Data)throws ->String {
        if action == .horizon_status { return try HorizonStatus.summary(bytes) }
        if action == .server_metrics { return try ServerMetrics(bytes).report }
        if action.dynamic {
            guard bytes.count <= 4096, let text = String(data:bytes,encoding:.utf8),
                  text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) || [9,10,13].contains($0.value) }) else { throw LabError.invalid }
            if action == .sql {
                guard let rows = try JSONSerialization.jsonObject(with:bytes) as? [[String:Any]],rows.count <= 25 else { throw LabError.invalid }
            }
            return text
        }
        guard bytes.count <= 64, let text = String(data:bytes,encoding:.utf8) else { throw LabError.invalid }
        let value = text.trimmingCharacters(in:.whitespacesAndNewlines)
        switch action {
        case .service_status:
            guard ["active","inactive","failed","activating","deactivating","reloading","maintenance"].contains(value) else { throw LabError.invalid }
            return "Service state: "+value
        case .restart_failed:
            guard value == "1" else { throw LabError.invalid }
            return "Recovery verified. Service is active."
        default:
            guard let n = UInt64(value), String(n) == value else { throw LabError.invalid }
            switch action {
            case .uptime: return "Uptime in seconds: "+value
            case .disk: return "Root disk used: "+value+"%"
            case .database_activity: return "Active PostgreSQL sessions: "+value
            default: return "Errors in the last 15 minutes: "+value
            }
        }
    }

    func runSSH(_ remote:String,input payload:String?,limit:Int,timeout:TimeInterval = 10,gate:SSHDispatchGate,current:()->Bool)throws ->Data {
        try target.runSSH(remote,input:payload,limit:limit,timeout:timeout,gate:gate,current:current)
    }

    func execute(_ arguments:String,plan:AgentPlan?,policy:ResourcePolicy,docker:inout DockerSession,gate:SessionGate,current:()->Bool)throws ->String {
        guard action.dynamic == (plan != nil) else { throw LabError.invalid }
        if action.inventory {
            let start = try offset(arguments)
            let rows = try discover(action,scope:policy.scope(target.env),gate:gate,current:current)
            if action == .docker_containers {
                let enabled = ResourceAction.allCases.contains { $0.usesContainer && policy[target.env,$0] != .block }
                return try docker.page(rows,alias:target.alias,offset:start,enabled:enabled)
            }
            return try AgentDiscovery.page(rows,offset:start)
        }
        let remote = try plan?.remote ?? command(arguments)
        let bytes = try runSSH(remote,input:plan?.input,limit:action == .horizon_status ? HorizonStatus.limit : action == .server_metrics ? ServerMetrics.limit : action.dynamic ? 4096 : 64,gate:gate,current:current)
        if let receipt = try plan?.verified(bytes) { return receipt }
        return try filtered(bytes)
    }
}
#endif
