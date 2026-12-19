#if OLONGHON_WORKSPACE
import Foundation

// A reference identifies a row observed in this workflow. It is not an approval.
struct DockerTarget {
    let alias:String
    let name:String
    let id:String
    let state:String
    let expires:TimeInterval

    static func validID(_ id:String)->Bool {
        id.range(of:#"\A[0-9a-f]{64}\z"#,options:.regularExpression) != nil
    }
    static func validName(_ name:String)->Bool {
        name.range(of:#"\A[A-Za-z0-9][A-Za-z0-9_.-]{0,190}\z"#,options:.regularExpression) != nil
    }
    func details(_ binding:ResourceBinding)->String {
        let host = binding.target.host
        let effect = binding.action == .docker_start ? "Starts the configured workload with its existing privileges." : "May interrupt work and disconnect clients."
        return "\(binding.target.env.rawValue) · \(host.title)\n\(host.address):\(host.port.isEmpty ? "22" : host.port)\n\n\(binding.action.label) · \(name)\n\(id.prefix(12)) · \(state)\n\n\(effect) Revoking access cannot undo this change."
    }
}

struct DockerSession {
    private var targets = [String:DockerTarget]()
    private var uncertain = Set<String>()
    mutating func withhold(_ row:DockerTarget) { uncertain.insert(row.id) }
    mutating func page(_ rows:[AgentDiscovery.Row],alias:String,offset:Int,enabled:Bool)throws ->String {
        let now = ProcessInfo.processInfo.systemUptime
        var candidates = [String:DockerTarget]()
        let sanitized = try rows.enumerated().map { index,item -> AgentDiscovery.Row in
            var row = item
            guard let id = row.removeValue(forKey:"internalID"),DockerTarget.validID(id),
                  let name = row["container"],DockerTarget.validName(name),let state = row["state"] else { throw LabError.invalid }
            if enabled,!uncertain.contains(id),index >= offset,index < offset+24,["running","created","exited"].contains(state) {
                let ref = String(UUID().uuidString.lowercased().replacingOccurrences(of:"-",with:"").prefix(12))
                guard candidates[ref] == nil,targets[ref] == nil else { throw LabError.invalid }
                row["ref"] = ref
                candidates[ref] = DockerTarget(alias:alias,name:name,id:id,state:state,expires:now+120)
            }
            return row
        }
        let result = try AgentDiscovery.page(sanitized,offset:offset)
        struct Page:Decodable { let items:[AgentDiscovery.Row] }
        let page = try JSONDecoder().decode(Page.self,from:Data(result.utf8))
        let refreshed = Set(page.items.compactMap { $0["container"] })
        targets = targets.filter { $0.value.expires > now && ($0.value.alias != alias || !refreshed.contains($0.value.name)) }
        if targets.count > 4096 { targets.removeAll() }
        for item in page.items {
            if let ref = item["ref"] { targets[ref] = candidates[ref] }
        }
        return result
    }

    mutating func take(_ binding:ResourceBinding,_ input:String)throws ->DockerTarget {
        let args = try JSONDecoder().decode([String:String].self,from:Data(input.utf8))
        let action = binding.action
        let extra = action == .docker_exec ? "command" : action == .docker_logs ? "tail" : nil
        guard action.usesContainer,args.count == 4 + (extra.flatMap { args[$0] } == nil ? 0 : 1),
              args["action"] == action.rawValue,
              let ref = args["ref"],let row = targets.removeValue(forKey:ref),
              !uncertain.contains(row.id),row.expires > ProcessInfo.processInfo.systemUptime,row.alias == binding.target.alias,
              args["target"] == row.alias,args["container"] == row.name,
              action == .docker_start ? ["created","exited"].contains(row.state) :
                action == .docker_logs ? ["running","exited"].contains(row.state) : row.state == "running"
        else { throw LabError.invalid }
        return row
    }
}

struct DockerSnapshot {
    static let format = "{{.Id}}|{{.Name}}|{{.State.Status}}|{{.State.StartedAt}}|{{.State.FinishedAt}}|{{.HostConfig.AutoRemove}}|{{with index .State \"Health\"}}{{.Status}}{{else}}none{{end}}"
    let state:String
    let started:String
    let finished:String
    let health:String

    init(_ data:Data,target:DockerTarget,action:ResourceAction = .docker_restart)throws {
        let fields = String(decoding:data,as:UTF8.self).trimmingCharacters(in:.newlines)
            .split(separator:"|",omittingEmptySubsequences:false).map(String.init)
        let stamp = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]{1,9})?Z\z"#
        if action == .docker_exec {
            guard fields.count == 12,fields[7] == "false",fields[8] != "host",fields[9] != "host",
                  fields[10] != "host",fields[11] == "none" else { throw LabError.service }
        } else if fields.count != 7 { throw LabError.service }
        guard fields[0] == target.id,fields[1] == "/"+target.name,
              ["created","running","exited"].contains(fields[2]),
              fields[3].range(of:stamp,options:.regularExpression) != nil,
              fields[4].range(of:stamp,options:.regularExpression) != nil,
              fields[5] == "false" || (action.dockerDiagnostic && fields[5] == "true"),["none","healthy","unhealthy","starting"].contains(fields[6])
        else { throw LabError.service }
        state = fields[2]; started = fields[3]; finished = fields[4]; health = fields[6]
    }

    func verifies(_ action:ResourceAction,after before:DockerSnapshot)->Bool {
        if action == .docker_stop {
            return before.state == "running" && state == "exited" && started == before.started &&
                finished != before.finished && !finished.hasPrefix("0001-")
        }
        guard action == .docker_start ? ["created","exited"].contains(before.state) :
                action == .docker_restart && before.state == "running" else { return false }
        return state == "running" && started != before.started && !started.hasPrefix("0001-") &&
            (health == "healthy" || (health == "none" && before.health == "none"))
    }
}

extension ResourceBinding {
    func inspectDocker(_ row:DockerTarget,gate:SessionGate,current:()->Bool)throws ->DockerSnapshot {
        guard action.usesContainer,row.alias == target.alias,DockerTarget.validID(row.id) else { throw LabError.invalid }
        let isolation = "|{{.HostConfig.Privileged}}|{{.HostConfig.PidMode}}|{{.HostConfig.IpcMode}}|{{.HostConfig.NetworkMode}}|{{if index .HostConfig \"CapAdd\"}}extra{{else}}none{{end}}"
        let format = DockerSnapshot.format + (action == .docker_exec ? isolation : "")
        let cmd = AgentDiscovery.dockerCLI+" container inspect --format '"+format+"' "+row.id
        return try DockerSnapshot(runSSH(cmd,input:nil,limit:512,gate:gate,current:current),target:row,action:action)
    }

    func changeDocker(_ row:DockerTarget,before:DockerSnapshot,gate:SessionGate,current:()->Bool)throws ->String {
        guard action.dockerChange,row.alias == target.alias,DockerTarget.validID(row.id),
              before.state == row.state,row.expires > ProcessInfo.processInfo.systemUptime else { throw LabError.invalid }
        // Never interpolate a name, a client command or a short ID into SSH.
        let verb = String(action.rawValue.dropFirst("docker_".count))
        let output = try runSSH(AgentDiscovery.dockerCLI+" "+verb+" "+row.id,input:nil,limit:128,timeout:20,gate:gate,current:current)
        guard String(decoding:output,as:UTF8.self) == row.id+"\n" else { throw LabError.service }
        for attempt in 0...5 {
            let after = try inspectDocker(row,gate:gate,current:current)
            if after.verifies(action,after:before) {
                let health = action == .docker_stop ? "" : after.health == "healthy" ? ", healthy" : ", no health check"
                return "Verified Docker \(verb) · \(row.name) · \(after.state)\(health)"
            }
            guard action != .docker_stop,after.state == "running",after.health == "starting",
                  attempt < 5,gate.live else { break }
            Thread.sleep(forTimeInterval:1)
        }
        throw LabError.service
    }
}
#endif

#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
func verifyDocker(_ host:ResourceHost)throws {
    var policy = ResourcePolicy()
    let old = ChangePolicy(profile:.balanced,discover:true)
    policy.setChanges(old,environment:.development)
    precondition(policy[.development,.docker_start] == .block)
    for env in SessionEnvironment.allCases {
        policy.setChanges(ChangePolicy(profile:.balanced,discover:true,containerChanges:true),environment:env)
        let silent = env == .development || env == .local
        precondition(policy[env,.docker_start] == (silent ? .allow : .ask))
        precondition(policy[env,.docker_stop] == .ask && policy[env,.docker_restart] == .ask)
        policy[env,.docker_restart] = .allow
        precondition(policy[env,.docker_restart] == .ask)
    }
    policy.setChanges(ChangePolicy(profile:.autonomous,discover:true,containerChanges:true),environment:.development)
    precondition(policy[.development,.docker_restart] == .allow)
    policy[.development,.docker_containers] = .block
    precondition(policy[.development,.docker_start] == .block && policy[.development,.docker_stop] == .block)
    let id = String(repeating:"a",count:64), alias = host.alias
    let rows = [["container":"web","state":"running","internalID":id]]
    var session = DockerSession()
    let read = try session.page(rows,alias:alias,offset:0,enabled:false)
    precondition(!read.contains(id) && !read.contains("ref"))
    let page = try session.page(rows,alias:alias,offset:0,enabled:true)
    precondition(!page.contains(id))
    struct Page:Decodable { let items:[AgentDiscovery.Row] }
    let ref = try JSONDecoder().decode(Page.self,from:Data(page.utf8)).items[0]["ref"]!
    let args = #"{"container":"web","action":"docker_restart","target":"\#(alias)","ref":"\#(ref)"}"#
    let binding = ResourceBinding(target:host,action:.docker_restart)
    let target = try session.take(binding,args)
    precondition((try? session.take(binding,args)) == nil)
    let a = "2026-01-01T00:00:01Z",b = "2026-01-01T00:00:02.123Z",zero = "0001-01-01T00:00:00Z"
    func inspect(_ name:String,_ state:String,_ start:String,_ end:String,_ health:String)throws ->DockerSnapshot {
        try DockerSnapshot(Data("\(id)|/\(name)|\(state)|\(start)|\(end)|false|\(health)\n".utf8),target:target)
    }
    let before = try inspect("web","running",a,zero,"healthy")
    let bad = try inspect("web","running",b,zero,"unhealthy")
    let good = try inspect("web","running",b,zero,"healthy")
    let stopped = try inspect("web","exited",a,b,"none")
    precondition((try? inspect("other","running",a,zero,"healthy")) == nil)
    precondition(!before.verifies(.docker_restart,after:before) && !bad.verifies(.docker_restart,after:before))
    precondition(good.verifies(.docker_restart,after:before) && stopped.verifies(.docker_stop,after:before))
    session.withhold(target)
    let withheld = try session.page(rows,alias:alias,offset:0,enabled:true)
    precondition(!withheld.contains("ref"))
    precondition(!DockerTarget.validID("abc") && !DockerTarget.validName("web;other"))
    print("PASS Docker opt-in, environment rules, one-use discovery, identity, restart, health and stop evidence")
}
#endif
