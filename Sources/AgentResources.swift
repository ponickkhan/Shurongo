#if OLONGHON_WORKSPACE
import Foundation
import CryptoKit
import Darwin

// Typed actions only. Never infer safety from a tool description or parse
// model-generated command text. Environment and endpoint come from the store.
enum ResourceAction:String,CaseIterable {
    case uptime, disk, service_status, error_count, database_activity, restart_failed
    var label:String {
        switch self {
        case .uptime: return "Host uptime"
        case .disk: return "Root disk usage"
        case .service_status: return "Service status"
        case .error_count: return "Error count"
        case .database_activity: return "Database activity"
        case .restart_failed: return "Restart failed service"
        }
    }
    var service:Bool { [.service_status,.error_count,.restart_failed].contains(self) }
    func baseline(_ environment:SessionEnvironment)->InvestigationRule {
        switch self {
        case .restart_failed: return environment == .production ? .block : .ask
        case .database_activity: return [.production,.staging].contains(environment) ? .ask : .allow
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
    static func key(_ environment:SessionEnvironment,_ action:ResourceAction)->String {
        environment.rawValue+"."+action.rawValue
    }
    subscript(environment:SessionEnvironment,action:ResourceAction)->InvestigationRule {
        get { overrides[Self.key(environment,action)] ?? action.baseline(environment) }
        set { overrides[Self.key(environment,action)] = newValue == action.baseline(environment) ? nil : newValue }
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
    var unavailable = 0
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
    static func resolve(_ project:Project,_ catalog:ProjectCatalog)->Self {
        var result = Self()
        result.files = Set(project.folders.compactMap { $0.target?.id }).count
        result.tunnels = project.tunnels.count
        var seen = Set<UUID>()
        for terminal in project.terminals {
            guard case .ssh(let link) = terminal, seen.insert(link.id).inserted else { continue }
            guard let host = catalog.host(link), let env = host.environment,
                  link.environment == env, host.forwarding == nil,
                  catalog.hosts.filter({ $0.id == link.id }).count == 1,
                  (try? checkHost(host.address)) != nil,
                  host.port.isEmpty || (UInt16(host.port) ?? 0) > 0,
                  host.identityID != nil || host.keyPath != nil else {
                result.unavailable += 1
                continue
            }
            let route = link.fingerprint.map { String(format:"%02x",$0) }.joined()
            result.hosts.append(.init(host:host,env:env,route:route))
        }
        let snapshot = result.hosts
        result.hosts.removeAll { item in
            snapshot.contains { other in
                item.id != other.id && (item.alias == other.alias ||
                (item.env != other.env && item.host.hostname.lowercased() == other.host.hostname.lowercased() &&
                 (UInt16(item.host.port) ?? 22) == (UInt16(other.host.port) ?? 22)))
            }
        }
        result.unavailable += snapshot.count-result.hosts.count
        if result.hosts.count > 64 { result.unavailable += result.hosts.count; result.hosts = [] }
        return result
    }
    var tools:[ProjectTool] {
        hosts.flatMap { target in ResourceAction.allCases.map { ResourceBinding(target:target,action:$0).tool } }
    }
}

struct ResourceBinding:Equatable {
    let target:ResourceHost
    let action:ResourceAction
    var name:String { "shurongo."+target.alias+"."+action.rawValue }
    var tool:ProjectTool {
        let hash = SHA256.hash(data:Data(("v1."+name+"."+target.route).utf8)).map { String(format:"%02x",$0) }.joined()
        return ProjectTool(Name:name,Digest:hash,Description:action.label,ReadOnly:action != .restart_failed,resource:self)
    }
    func service(_ arguments:String)throws ->String {
        let args = try JSONDecoder().decode([String:String].self,from:Data(arguments.utf8))
        guard args["target"] == target.alias, args["action"] == action.rawValue,
              args.count == (action.service ? 3 : 2) else { throw LabError.invalid }
        guard action.service else { return "" }
        guard let unit = args["service"],unit.range(of:#"\A[A-Za-z0-9][A-Za-z0-9_-]{0,62}\z"#,options:.regularExpression) != nil else { throw LabError.invalid }
        return unit
    }
    func details(_ arguments:String)->String? {
        guard let unit = try? service(arguments) else { return nil }
        let label = action.label + (unit.isEmpty ? "" : " · "+unit+".service")
        let effect = action == .restart_failed ? "Starts the service only if it is failed. This can’t be undone." : "Returns a status or count only."
        return "\(target.env.rawValue) · \(target.host.title)\n\(target.host.address):\(target.host.port.isEmpty ? "22" : target.host.port) · \(target.alias)\n\n\(label)\n\n\(effect)"
    }

    func command(_ arguments:String)throws ->String {
        let unit = try service(arguments)+".service"
        let system = "/usr/bin/systemctl --no-pager --no-ask-password"
        switch action {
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

    // Called off the main actor after authorization. Use an explicit identity,
    // no user SSH configuration, no agent, prompts, multiplexing or forwarding.
    func execute(_ arguments:String,gate:SessionGate,current:()->Bool)throws ->String {
        let host = target.host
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
        #if OLONGHON_DIALOG_TEST
        guard host.hostname == "127.0.0.1", host.username == "investigator", path.hasSuffix("/identity"),
              path.contains("/build/chat-test.") else { throw LabError.invalid }
        let known = URL(fileURLWithPath:path).deletingLastPathComponent().appendingPathComponent("known_hosts").path
        args += ["-oGlobalKnownHostsFile=/dev/null","-oUserKnownHostsFile=\""+known+"\""]
        #endif
        args += try SSHIdentity.fileOptions(path)
        process.arguments = args + ["-p",String(UInt16(host.port) ?? 22),host.address,try command(arguments)]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.standardOutput = pipe
        guard current() else { throw LabError.invalid }
        try gate.dispatch(process)
        let deadline = ProcessInfo.processInfo.systemUptime + 10
        while process.isRunning {
            if !gate.live || ProcessInfo.processInfo.systemUptime > deadline {
                process.terminate()
                throw LabError.service
            }
            usleep(20_000)
        }
        guard process.terminationStatus == 0, current(),
              let bytes = try pipe.fileHandleForReading.read(upToCount:65) else { throw LabError.service }
        return try filtered(bytes)
    }
}
#endif
