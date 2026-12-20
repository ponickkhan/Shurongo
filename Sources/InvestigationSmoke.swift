#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
import AppKit

// This entry is compiled only into the separate test app. It can bind
// only the bundled disposable service, using isolated CLI config folders.
extension ChatHost {
    // Only synthetic loopback targets can be used by the dialog test build.
    @MainActor static func testResources(_ root:URL,ports:[Int],dynamic:Bool = false,risk:Bool = false,discovery:Bool = false,docker:Bool = false,diagnostics:Bool = false)throws {
        let id = WorkspaceInvestigation.sampleID
        guard var project = ProjectStore.shared.find(id),ports.count == 3,
              ports.allSatisfy({ (1024...65535).contains($0) }) else { throw LabError.invalid }
        let hosts = zip([SessionEnvironment.development,.staging,.production],ports).map { env,port in
            Host(name:"North · "+env.rawValue,address:"investigator@127.0.0.1",port:String(port),
                 keyPath:root.appendingPathComponent(env.rawValue).appendingPathComponent("identity").path,environment:env)
        }
        UserDefaults.standard.set(try JSONEncoder().encode(hosts),forKey:"savedHosts.v1")
        project.terminals = [.local(path:"/tmp",studio:false)] + hosts.map { .ssh(.ssh($0)) }
        try ProjectStore.shared.save(project)
        let catalog = ResourceCatalog.load(id)
        guard catalog.hosts.count == 3 else { throw LabError.invalid }
        var policy = InvestigationPolicy()
        policy.resources = ResourcePolicy(routes:Set(catalog.hosts.map(\.route)))
        if dynamic {
            policy.resources?[.development,.sql] = .allow
            policy.resources?[.development,.terminal] = .allow
            policy.resources?[.development,.disk] = .block
        }
        if discovery || docker || diagnostics {
            for env in SessionEnvironment.allCases {
                policy.resources?.setChanges(ChangePolicy(profile:.balanced,discover:true,containerChanges:docker,containerLogs:diagnostics,containerExec:diagnostics),environment:env)
            }
        }
        if docker { policy.resources?[.production,.docker_stop] = .block }
        if diagnostics { policy.resources?[.production,.docker_exec] = .block }
        if risk {
            for env in SessionEnvironment.allCases {
                policy.resources?[env,.sql] = .allow
                policy.resources?[env,.terminal] = .allow
                policy.resources?[env,.restart_failed] = env == .production ? .ask : .allow
                policy.resources?.setChanges(ChangePolicy(profile:.balanced,fields:"jobs.state",services:"sync"),environment:env)
            }
        }
        for kind in InvestigationClient.Kind.allCases { policy.save(id,kind) }
        UserDefaults.standard.synchronize()
        let aliases = Dictionary(uniqueKeysWithValues:catalog.hosts.map { ($0.env.rawValue,$0.alias) })
        try JSONEncoder().encode(aliases).write(to:root.appendingPathComponent("aliases.json"))
    }
    static func clearResources()throws {
        guard var project = ProjectStore.shared.find(WorkspaceInvestigation.sampleID) else { return }
        project.terminals = [.local(path:"/tmp",studio:false)]
        try ProjectStore.shared.save(project)
        UserDefaults.standard.removeObject(forKey:"savedHosts.v1")
        for kind in InvestigationClient.Kind.allCases {
            UserDefaults.standard.removeObject(forKey:InvestigationPolicy.key(project.id,kind))
        }
        UserDefaults.standard.synchronize()
    }


    static func fixture(_ root:URL,_ action:String)throws {
        guard root.path.hasPrefix(FileManager.default.temporaryDirectory.path) || root.path.contains("/build/chat-test."),
              root.lastPathComponent.hasPrefix("chat-test."),
              let id = WorkspaceInvestigation.sample(), let provider = ProjectProvider.selected(id),
              provider.Checksum.isEmpty else { throw LabError.invalid }
        if action == "resources" || action == "dynamic" || action == "risk" || action == "discovery" || action == "docker" || action == "diagnostics" {
            try testResources(root,ports:JSONDecoder().decode([Int].self,from:Data(contentsOf:root.appendingPathComponent("ports.json"))),dynamic:action == "dynamic",risk:action == "risk",discovery:action == "discovery",docker:action == "docker",diagnostics:action == "diagnostics")
            return
        }
        if action == "remove" || action == "register" { try clearResources() }
        let home = root.appendingPathComponent("home")
        let tools = try provider.discover()
        for client in InvestigationClient.Kind.allCases {
            if action == "register" {
                try ChatRegistration.configure(client,install:true,testHome:home)
                // Running setup again for a second folder must not overwrite anything.
                try ChatRegistration.configure(client,install:true,testHome:home)
                try ChatLink.save([try ChatLink(project:id,url:root)],client)
            } else if action == "remove" {
                try ChatLink.save([],client)
                try ChatRegistration.configure(client,install:false,testHome:home)
                continue
            }
            UserDefaults.standard.set(action == "disable" ? "disabled":"enabled",forKey:ProjectMCP.key(id,client))
            var policy = InvestigationPolicy()
            for tool in tools {
                policy[tool] = tool.Name == "failed_builds" ? .block :
                    tool.Name == "replica_lag_seconds" ? .ask : .allow
            }
            policy.save(id,client)
        }
        UserDefaults.standard.synchronize()
    }
}

// The test build is a separate bundle. It will only run the explicit matrix.
@MainActor enum WorkspaceTest {
    static weak var revokeButton: NSButton?
    static weak var tabs: Tabs?
    static var started = false
    static var index = 0
    static var failures = 0
    struct Trial {
        let client: InvestigationClient.Kind
        let policy: InvestigationPolicy
        let includeAsk: Bool
        let name: String
        let outcome: String
        let expectedScope: [String]
        let expectedPrompt: [String]
        var question:String? {
            switch name {
            case "tools-silent": return "Use the project tools to check the mail queue depth and failed builds for api. Report both counts. Only these two."
            case "tools-ask","tools-denied","tools-revoke": return "Use the project tool to check replica lag for standby only. Report the seconds."
            case "tools-blocked": return "Check the mail queue."
            case "dynamic-health": return "Is the worker currently online? Check health only."
            case "dynamic-pair": return "What error is in the sync log and what does job history say about that job? Use only those two sources."
            case "dynamic-denied": return "What error is in the sync log? Check only that log."
            case "dynamic-revoke": return "Check the current worker status and then look up the sync error."
            case "dynamic-blocked": return "Is the worker online?"
            default: return nil
            }
        }
        var operation: AgentOperation { name.hasPrefix("tools-") ? .workflow : question != nil ? .custom : name.hasPrefix("restart") ? .recovery : name == "health" ? .health : .investigation }
    }
    static var setupChecked = false
    static var installationChecked = false
    static var prompts = 0
    static let toolsOnly = ["--workspace-chats","--workspace-tools","--workspace-resources","--verify-tools-audit"].contains(CommandLine.arguments[1])
    static let mcpOnly = ["--workspace-mcp","--verify-mcp-audit"].contains(CommandLine.arguments[1])
    static let cases: [Trial] = InvestigationClient.Kind.allCases.flatMap { kind -> [Trial] in
        if toolsOnly {
            return [
                Trial(client:kind,policy:.init(),includeAsk:true,name:"tools-silent",outcome:"Completed",expectedScope:["queue_depth","failed_builds"],expectedPrompt:[]),
                Trial(client:kind,policy:.init(),includeAsk:true,name:"tools-ask",outcome:"Completed",expectedScope:["replica_lag_seconds"],expectedPrompt:["replica_lag_seconds"]),
                Trial(client:kind,policy:.init(),includeAsk:true,name:"tools-denied",outcome:"Denied",expectedScope:["replica_lag_seconds"],expectedPrompt:["replica_lag_seconds"]),
                Trial(client:kind,policy:.init(),includeAsk:true,name:"tools-revoke",outcome:"Revoked",expectedScope:["replica_lag_seconds"],expectedPrompt:[]),
                Trial(client:kind,policy:.init(),includeAsk:true,name:"tools-blocked",outcome:"Blocked",expectedScope:[],expectedPrompt:[])
            ]
        }
        let mixed = InvestigationPolicy(health:.allow,log:.ask,jobs:.block)
        let silent = InvestigationPolicy(health:.allow,log:.allow,jobs:.allow)
        let pair = ["server.health","logs.search"]
        let all = pair + ["jobs.history"]
        let recover = InvestigationPolicy(health:.allow,log:.block,jobs:.block)
        let permit = InvestigationPolicy(health:.allow,log:.block,jobs:.block,restart:.allow)
        let block = InvestigationPolicy(health:.allow,log:.block,jobs:.block,restart:.block)
        let scope = ["server.health","worker.restart"]
        let connectionChecks = [
            Trial(client:kind,policy:.init(health:.allow),includeAsk:true,name:"dynamic-health",outcome:"Completed",expectedScope:["server.health"],expectedPrompt:[]),
            Trial(client:kind,policy:.init(health:.block,log:.ask,jobs:.allow),includeAsk:true,name:"dynamic-pair",outcome:"Completed",expectedScope:["logs.search","jobs.history"],expectedPrompt:["logs.search"]),
            Trial(client:kind,policy:mixed,includeAsk:true,name:"dynamic-denied",outcome:"Denied",expectedScope:["logs.search"],expectedPrompt:["logs.search"]),
            Trial(client:kind,policy:silent,includeAsk:true,name:"dynamic-revoke",outcome:"Revoked",expectedScope:[],expectedPrompt:[]),
            Trial(client:kind,policy:.blocked,includeAsk:true,name:"dynamic-blocked",outcome:"Blocked",expectedScope:[],expectedPrompt:[]),
            Trial(client:kind,policy:silent,includeAsk:false,name:"mcp-stop",outcome:"Revoked",expectedScope:all,expectedPrompt:[]),
            Trial(client:kind,policy:silent,includeAsk:false,name:"mcp-off",outcome:"MCP off",expectedScope:[],expectedPrompt:[])
        ]
        let operations = [
            Trial(client:kind,policy:recover,includeAsk:true,name:"restart",outcome:"Completed",expectedScope:scope,expectedPrompt:["worker.restart"]),
            Trial(client:kind,policy:recover,includeAsk:true,name:"restart-denied",outcome:"Denied",expectedScope:scope,expectedPrompt:["worker.restart"]),
            Trial(client:kind,policy:block,includeAsk:true,name:"restart-blocked",outcome:"Blocked",expectedScope:[],expectedPrompt:[]),
            Trial(client:kind,policy:permit,includeAsk:false,name:"restart-revoked",outcome:"Revoked",expectedScope:scope,expectedPrompt:[]),
            Trial(client:kind,policy:permit,includeAsk:false,name:"restart-stopped",outcome:"Needs review",expectedScope:scope,expectedPrompt:[]),
            Trial(client:kind,policy:permit,includeAsk:false,name:"restart-lost-reply",outcome:"Completed",expectedScope:scope,expectedPrompt:[]),
            Trial(client:kind,policy:mixed,includeAsk:true,name:"extra",outcome:"Completed",expectedScope:pair,expectedPrompt:["logs.search"]),
            Trial(client:kind,policy:mixed,includeAsk:false,name:"silent",outcome:"Completed",expectedScope:["server.health"],expectedPrompt:[]),
            Trial(client:kind,policy:mixed,includeAsk:true,name:"denied",outcome:"Denied",expectedScope:pair,expectedPrompt:["logs.search"]),
            Trial(client:kind,policy:.blocked,includeAsk:true,name:"blocked",outcome:"Blocked",expectedScope:[],expectedPrompt:[]),
            Trial(client:kind,policy:silent,includeAsk:false,name:"revoked",outcome:"Revoked",expectedScope:all,expectedPrompt:[]),
            Trial(client:kind,policy:silent,includeAsk:false,name:"health",outcome:"Completed",expectedScope:["server.health"],expectedPrompt:[]),
            Trial(client:kind,policy:silent,includeAsk:false,name:"completed",outcome:"Completed",expectedScope:all,expectedPrompt:[])
        ]
        if mcpOnly { return connectionChecks + operations.filter { ["health","extra"].contains($0.name) } }
        return operations + connectionChecks
    }
    static var trial: Trial { cases[index] }
    static var deny: Bool { trial.outcome == "Denied" }
    static func verifyResources() throws {
        let server = Host(name:"web",address:"developer@fixture.invalid",keyPath:"/unread",environment:.development)
        let link = ProjectLink.ssh(server)
        let project = Project(name:"Synthetic",terminals:[.ssh(link),.ssh(link)])
        func hosts(_ saved:Host)->[ResourceHost] {
            ResourceCatalog.resolve(project,.init(hosts:[saved],files:[],tunnels:[])).hosts
        }
        guard let target = hosts(server).first else { throw LabError.invalid }
        precondition(hosts(server).count == 1)
        var drift = server
        drift.environment = .production
        precondition(hosts(drift).isEmpty)
        drift = server
        drift.address = "another.invalid"
        precondition(hosts(drift).isEmpty)
        let unknown = Host(address:"missing.invalid",keyPath:"/unread")
        let missing = Project(name:"Unknown",terminals:[.ssh(.ssh(unknown))])
        precondition(ResourceCatalog.resolve(missing,.init(hosts:[unknown],files:[],tunnels:[])).hosts.isEmpty)
        precondition(ResourceCatalog.resolve(project,.init(hosts:[],files:[],tunnels:[])).hosts.isEmpty)
        var rules = ResourcePolicy()
        var policy = InvestigationPolicy()
        let restart = ResourceBinding(target:target,action:.restart_failed)
        precondition(policy[restart.tool] == .block)
        rules.routes.insert(target.route)
        policy.resources = rules
        precondition(policy[restart.tool] == .ask)
        precondition(rules[.production,.restart_failed] == .block)
        precondition(rules[.development,.database_activity] == .allow && rules[.production,.database_activity] == .ask)
        rules[.development,.restart_failed] = .allow
        policy.resources = rules
        precondition(policy[restart.tool] == .allow && rules[.production,.restart_failed] == .block)
        for action in ResourceAction.allCases where !action.dynamic && !action.inventory && !action.usesContainer {
            let b = ResourceBinding(target:target,action:action)
            var args = ["target":target.alias,"action":action.rawValue]
            if action.service { args["service"] = "sync" }
            func serialize()throws -> String { String(decoding:try JSONEncoder().encode(args),as:UTF8.self) }
            _ = try b.command(serialize())
            args["environment"] = "development"
            precondition((try? b.command(serialize())) == nil)
            args["environment"] = nil
            args["service"] = "other /etc"
            precondition((try? b.command(serialize())) == nil)
            precondition((try? b.filtered(Data("untrusted content".utf8))) == nil)
        }
        let sql = ResourceBinding(target:target,action:.sql)
        let terminal = ResourceBinding(target:target,action:.terminal)
        _ = try sql.filtered(Data("[{\"n\":1}]".utf8))
        for invalid in ["[1]","{}",String(repeating:" ",count:4096)+"[]",
                        "["+Array(repeating:"{}",count:26).joined(separator:",")+"]"] {
            precondition((try? sql.filtered(Data(invalid.utf8))) == nil)
        }
        precondition((try? terminal.filtered(Data(repeating:65,count:4097))) == nil)
        precondition((try? terminal.filtered(Data([27,91,65]))) == nil)
        try verifyDynamicReads()
        try verifyChangePolicy()
        try verifyDiscovery(target)
        try verifyDocker(target)
        try verifyDockerDiagnostics(target)
        print("PASS project isolation, target drift, unlabelled hosts, per-environment overrides, typed actions and result filtering")
    }
    static func verifyRules() {
        try! verifyResources()
        precondition(!InvestigationPlan.validQuestion(" \n") && !InvestigationPlan.validQuestion(String(repeating:"x",count:1001)))
        let id = UUID(), other = UUID()
        let mcpKey = ProjectMCP.key(id,.claude)
        precondition(ProjectMCP.clients(id).isEmpty && !ProjectMCP.enabled(id,.claude))
        precondition(!ProjectMCP.enabled(id,.codex) && !ProjectMCP.enabled(other,.claude))
        let defaults = UserDefaults.standard
        let savedLinks = defaults.object(forKey:ChatLink.key(.codex))
        let oldLink = try! ChatLink(project:id,url:output)
        try! ChatLink.save([oldLink],.codex)
        precondition(ProjectMCP.clients(id) == [.codex] && ProjectMCP.enabled(id,.codex))
        WorkspaceInvestigation.shared.removeClient(project:id,client:.codex)
        precondition(ProjectMCP.enabled(id,.codex))
        defaults.set(savedLinks,forKey:ChatLink.key(.codex))
        precondition(ProjectMCP.clients(id).isEmpty)
        UserDefaults.standard.set(Data("invalid".utf8),forKey:mcpKey)
        precondition(!ProjectMCP.enabled(id,.claude) && !ProjectMCP.enabled(id,.codex) && !ProjectMCP.enabled(other,.claude))
        UserDefaults.standard.removeObject(forKey:mcpKey)
        let key = InvestigationPolicy.key(id,.claude)
        defer { UserDefaults.standard.removeObject(forKey:key) }
        precondition(InvestigationPolicy.load(id,.claude) == .init())
        for a in InvestigationRule.allCases {
            for b in InvestigationRule.allCases {
                for include in [true,false] {
                    let rules = InvestigationPolicy(health:a,restart:b)
                    let recovery = InvestigationPlan(rules,includeAsk:include,operation:.recovery)
                    let allowed = [a,b].allSatisfy { $0 == .allow || ($0 == .ask && include) }
                    precondition(recovery.sources == (allowed ? [.health,.restart] : []))
                    precondition(recovery.extra == recovery.sources.filter { rules[$0] == .ask })
                }
                for c in InvestigationRule.allCases {
                    let value = InvestigationPolicy(health:a,log:b,jobs:c)
                    value.save(id,.claude)
                    precondition(ProjectMCP.clients(id) == [.claude] && ProjectMCP.enabled(id,.claude))
                    precondition(InvestigationPolicy.load(id,.claude) == value)
                    precondition(InvestigationPolicy.load(other,.claude) == .init())
                    precondition(InvestigationPolicy.load(id,.codex) == .init())
                    for include in [true,false] {
                        var writable = value
                        writable.restart = .allow
                        let dynamic = InvestigationPlan(writable,includeAsk:include,operation:.custom)
                        precondition(dynamic.sources == InvestigationPlan(value,includeAsk:include).sources)
                        let check = InvestigationPlan(value,includeAsk:include,operation:.health)
                        precondition(check.sources == ((a == .allow || (a == .ask && include)) ? [.health] : []))
                        let plan = InvestigationPlan(value,includeAsk:include)
                        precondition(value[.restart] == .ask && !plan.sources.contains(.restart))
                        for source in AgentOperation.investigation.sources {
                            let rule = value[source]
                            precondition(plan.sources.contains(source) == (rule == .allow || (include && rule == .ask)))
                            precondition(plan.extra.contains(source) == (include && rule == .ask))
                        }
                    }
                }
            }
        }
        UserDefaults.standard.set(Data("invalid".utf8),forKey:key)
        precondition(InvestigationPolicy.load(id,.claude) == .blocked)
        print("PASS 9 recovery and 27 diagnostic policies, source selection, project & agent isolation, corrupt settings")
    }
    static func verifyAudit() throws {
        let journal = AgentAudit.shared
        precondition(journal.warning == nil && !journal.events.isEmpty)
        let data = try Data(contentsOf:output.appendingPathComponent("sessions.json"))
        let runs = try JSONDecoder().decode([InvestigationRecord].self,from:data)
        precondition(runs.count == cases.count)
        let log = ActivityLog.shared
        log.enabled = false
        log.clear()
        let events = journal.events
        precondition(events.contains { $0.audit?.previous != nil })
        for row in runs {
            let timeline = events.filter { $0.matches(row.id.uuidString,area:.agents,outcome:nil,since:nil) }
            precondition(!timeline.isEmpty && timeline.allSatisfy {
                $0.audit?.run == row.id && $0.audit?.project == row.project && $0.audit?.agent == row.client &&
                $0.audit?.operation == row.operation
            })
            let local = timeline.filter { $0.action.hasPrefix(row.operation == .workflow ? "Result authorized" : "Read locally") }
            let authorized = timeline.filter { ($0.audit?.bytes ?? 0) > 0 }
            precondition(local.count == row.reads.count && authorized.count == row.delivered)
            precondition(authorized.reduce(0) { $0 + ($1.audit?.bytes ?? 0) } == row.bytes)
            precondition(timeline.filter { $0.action.hasPrefix("Asked for ") }.count == (row.prompted?.isEmpty == true ? 0 : 1))
            if toolsOnly {
                let dispatches = timeline.filter { $0.action.hasPrefix("Dispatch ·") }
                precondition(dispatches.count == row.delivered)
            }
            if row.outcome == "Revoked" {
                precondition(timeline.contains { $0.action.contains("Stopped by operator") || $0.action.contains("MCP turned off") })
            }
            if row.outcome == "MCP off" {
                precondition(timeline.allSatisfy { $0.audit?.process == nil } && row.delivered == 0)
                precondition(timeline.contains { $0.action.contains("Client launch prevented") })
                for change in ["MCP disabled","MCP enabled"] {
                    precondition(events.contains { $0.action == change && $0.audit?.agent == row.client && $0.audit?.project == row.project })
                }
            }
            if row.outcome == "Denied" { precondition(timeline.contains { $0.action.contains("declined or expired") }) }
            if row.outcome == "Blocked" { precondition(timeline.allSatisfy { $0.audit?.process == nil }) }
            if row.operation == .recovery {
                let actions = timeline.map(\.action)
                let completed = row.outcome == "Completed"
                let lost = completed && row.prompted == []
                let dispatched = completed || row.outcome == "Needs review"
                precondition(actions.filter { $0.hasPrefix("Restart dispatch authorized") }.count == (dispatched ? 1 : 0))
                if row.outcome == "Needs review" {
                    precondition(actions.contains("Lab accepted restart") && actions.contains("Needs review"))
                }
                precondition(actions.contains("Dispatch reply missing · verify only") == lost)
                precondition(actions.contains("Olonghon checking an uncertain result") == lost)
                precondition(actions.contains(where:{ $0.hasPrefix("Recovery verified") }) == completed)
            }
            if row.operation == .health { precondition(row.reads == ["server.health"]) }
        }
        let json = try ActivityLog.export(events.sorted { $0.date > $1.date })
        let text = String(decoding:json,as:UTF8.self)
        for question in cases.compactMap(\.question) {
            precondition(!text.contains(question) && !String(decoding:data,as:UTF8.self).contains(question))
        }
        for privateValue in ["fixture-secret","private-customer","worker heartbeat lost","worker unavailable","/Users/", "/private/","North · disposable lab"] {
            precondition(!text.contains(privateValue))
        }
        try json.write(to:output.appendingPathComponent("audit-export.json"))
        let file = output.appendingPathComponent("integrity-" + UUID().uuidString)
        let isolated = AgentAudit(file:file)
        let metadata = AgentEvent(project:UUID(),agent:"Codex",policy:.init())
        precondition(isolated.append("First",metadata))
        let first = try Data(contentsOf:file)
        precondition(isolated.append("Second",metadata))
        var current = try Data(contentsOf:file)
        precondition(AgentAudit(file:file).events.count == 2)
        current[0] ^= 1
        try current.write(to:file)
        let damaged = AgentAudit(file:file)
        precondition(damaged.warning != nil && !damaged.append("Rejected",metadata))
        try first.write(to:file)
        precondition(AgentAudit(file:file).warning != nil)
        print("PASS restart, audit search, export, privacy, policy changes, per-run counts, integrity & truncation",events.count,"events")
        fflush(stdout)
    }
    static var output:URL!
    static var clicked = false
    static var rows = [InvestigationRecord]()
    static func begin(_ switcher:ProjectSwitcher) {
        guard !started else { return }
        started = true
        guard CommandLine.arguments.count == 3, ["--workspace-chats","--workspace-tools","--workspace-resources","--verify-tools-audit","--workspace-test","--workspace-ui","--verify-agent-audit","--workspace-mcp","--verify-mcp-audit"].contains(CommandLine.arguments[1]),
              switcher.active.projectID == WorkspaceInvestigation.sampleID else { exit(2) }
        output = URL(fileURLWithPath:CommandLine.arguments[2])
        if CommandLine.arguments[1].hasPrefix("--verify-") {
            do { try verifyAudit() } catch { print(error); exit(8) }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {
                let run = AgentAudit.shared.events.first(where:{
                    toolsOnly ? $0.action.hasPrefix("Result authorized") : mcpOnly ? $0.action.contains("MCP turned off") : $0.action.hasPrefix("Recovery verified")
                })?.audit?.run
                switcher.active.openAgentLog(run:run)
                DispatchQueue.main.asyncAfter(deadline:.now()+0.9) {
                    capture("audit")
                    exit(0)
                }
            }
            tabs = switcher.active
            return
        }
        try! ChatHost.clearResources()
        verifyRules()
        for kind in InvestigationClient.Kind.allCases {
            let id = WorkspaceInvestigation.sampleID
            let ui = CommandLine.arguments[1] == "--workspace-ui"
            if ui { UserDefaults.standard.removeObject(forKey:ProjectMCP.key(id,kind)) }
            else { UserDefaults.standard.set("enabled",forKey:ProjectMCP.key(id,kind)) }
            UserDefaults.standard.removeObject(forKey:InvestigationPolicy.key(id,kind))
            UserDefaults.standard.removeObject(forKey:ChatLink.key(kind))
        }
        tabs = switcher.active
        if CommandLine.arguments[1] == "--workspace-chats" {
            Task { await conversationCheck() }
            return
        }
        if CommandLine.arguments[1] == "--workspace-resources" {
            try! ChatHost.testResources(output,ports:JSONDecoder().decode([Int].self,from:Data(contentsOf:output.appendingPathComponent("ports.json"))))
            DispatchQueue.main.asyncAfter(deadline:.now()+1) { runResourceCheck() }
            return
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { next() }
    }
    static func conversationCheck() async {
        guard let tabs else { exit(3) }
        let project=WorkspaceInvestigation.sampleID
        let chats=AgentChats.shared, runner=WorkspaceInvestigation.shared
        let discovery=ProjectDiscovery.shared
        tabs.selected="Agents"
        try? await Task.sleep(for:.seconds(1))
        await discovery.refresh(project)
        guard let inventory=discovery.inventories[project],inventory.provider.Checksum.isEmpty,
              Set(inventory.tools.map(\.Name))==["queue_depth","failed_builds","replica_lag_seconds"] else {exit(18)}
        func settle() async {
            for _ in 0..<900 where runner.busy {try? await Task.sleep(for:.milliseconds(150))}
            precondition(!runner.busy)
        }
        for kind in InvestigationClient.Kind.allCases {
            UserDefaults.standard.set(kind.rawValue,forKey:"olonghon.preferredClient")
            var policy=InvestigationPolicy()
            for tool in inventory.tools {
                policy[tool] = tool.Name=="replica_lag_seconds" ? .ask:.allow
            }
            runner.setPolicy(policy,project:project,client:kind)
            let scope=AgentChats.Scope(project:project,client:kind.title)
            chats.prepare(scope)
            let a=chats.current(scope)!.id
            chats.rename(a,"Mail queue")
            chats.drafts[a]="Use queue_depth once for mail. Give the number only. The local comparison name for this check is Lotus."
            chats.create(scope)
            let b=chats.current(scope)!.id
            chats.rename(b,"API builds")
            chats.drafts[b]="Use failed_builds once for api and give the count."
            runner.send(a,client:kind,in:tabs)
            runner.send(b,client:kind,in:tabs)
            precondition(runner.sessions.count==2 && runner.sessions[a] !== runner.sessions[b])
            try? await Task.sleep(for:.milliseconds(400))
            capture(kind.rawValue+"-parallel")
            await settle()
            guard let t=chats.threads[a]?.turns.first, let u=chats.threads[b]?.turns.first else {exit(13)}
            print(kind.title,"parallel",t.record.outcome,u.record.outcome,t.record.reads,u.record.reads)
            fflush(stdout)
            guard t.record.id != u.record.id,t.answer?.contains("7")==true,u.answer?.contains("3")==true,
                  !chats.threads[b]!.context().contains("Lotus"),chats.threads[a]!.context().contains("Lotus") else {exit(14)}
            chats.close(a)
            chats.select(a)
            chats.drafts[a]="Use queue_depth once for mail again. Return the previous local comparison name and current count."
            chats.drafts[b]="Check failed_builds once for api."
            runner.send(a,client:kind,in:tabs)
            runner.send(b,client:kind,in:tabs)
            runner.sessions[b]?.revoke(reason:"Stopped by operator")
            precondition(runner.sessions[a]?.canStop==true)
            await settle()
            guard let last=chats.threads[a]?.turns.last,last.answer?.lowercased().contains("lotus")==true,
                  last.answer?.contains("7")==true,chats.threads[b]?.turns.last?.record.outcome=="Revoked" else {exit(15)}
            print("PASS",kind.title,"concurrent results, private context, fresh follow-up, individual revocation")
            fflush(stdout)
            try? await Task.sleep(for:.milliseconds(500))
            capture(kind.rawValue+"-followup")
            chats.drafts[a]="Without using any tools, what was the local comparison name in this chat? Reply with the name alone."
            runner.send(a,client:kind,in:tabs)
            await settle()
            guard let discussion=chats.threads[a]?.turns.last, discussion.record.outcome=="Discussion only",
                  discussion.record.reads.isEmpty,discussion.answer?.lowercased().contains("lotus")==true else {exit(19)}
            print("PASS",kind.title,"history-only discussion has no live tool evidence")
            fflush(stdout)
            chats.create(scope)
            let c=chats.current(scope)!.id
            chats.rename(c,"Replica lag")
            let before=prompts
            chats.drafts[c]="Use replica_lag_seconds once to check standby. Report seconds."
            runner.send(c,client:kind,in:tabs)
            await settle()
            guard prompts==before+1,chats.threads[c]?.turns.last?.answer?.contains("4")==true else {exit(16)}
            print("PASS",kind.title,"fresh approval for a separate thread")
            fflush(stdout)
        }
        guard let data=UserDefaults.standard.data(forKey:WorkspaceInvestigation.storeKey),
              !String(decoding:data,as:UTF8.self).contains("Lotus"),
              Set(runner.records.prefix(12).map(\.id)).count==12 else {exit(17)}
        exit(0)
    }
    static func runResourceCheck() {
        guard let tabs else { exit(3) }
        let kind = InvestigationClient.Kind.allCases[index]
        UserDefaults.standard.set(kind.rawValue,forKey:"olonghon.preferredClient")
        tabs.selected = "Agents"
        Task { @MainActor in
            let id = WorkspaceInvestigation.sampleID
            await ProjectDiscovery.shared.refresh(id)
            try? await Task.sleep(for:.milliseconds(800))
            let resources = ResourceCatalog.load(id)
            guard let dev = resources.hosts.first(where:{ $0.env == .development }),
                  let prod = resources.hosts.first(where:{ $0.env == .production }) else { exit(6) }
            prompts = 0
            WorkspaceInvestigation.shared.start(kind,in:tabs,includeAsk:true,operation:.workflow,
                question:"Use project_action. Get uptime once on "+dev.alias+" and database_activity once on "+prod.alias+". Report both numbers. Do not make any other calls.")
        }
    }

    static func capture(_ name:String) {
        guard let view = tabs?.window?.contentView ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width > 800})?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name+".png"))
    }
    static func next() {
        guard let tabs else { exit(3) }
        if index >= cases.count {
            guard let data = UserDefaults.standard.data(forKey:WorkspaceInvestigation.storeKey),
                  let saved = try? JSONDecoder().decode([InvestigationRecord].self,from:data),
                  saved.prefix(rows.count).map(\.id) == rows.reversed().map(\.id) else { exit(4) }
            NotificationCenter.default.post(name:Notification.Name("test.openHistory"),object:nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                guard let view = tabs.window?.attachedSheet?.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(5) }
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("history.png"))
                print("History verified",rows.count,"sessions")
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            return
        }
        if index == 0 { capture("overview") }
        UserDefaults.standard.set(trial.client.rawValue,forKey:"olonghon.preferredClient")
        tabs.selected = "Agents"
        if !toolsOnly && CommandLine.arguments[1] != "--workspace-ui" {
            WorkspaceInvestigation.shared.setPolicy(trial.policy,project:WorkspaceInvestigation.sampleID,client:trial.client)
        }
        clicked = false
        prompts = 0
        print("Starting",trial.client.title,trial.name)
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.45) {
            if index == 0 { capture("agents") }
            if CommandLine.arguments[1] == "--workspace-ui" {
                Task { @MainActor in await captureAgentChoices(tabs) }
                return
            }
            if toolsOnly {
                Task { @MainActor in
                    let project = WorkspaceInvestigation.sampleID
                    let discovery = ProjectDiscovery.shared
                    for _ in 0..<120 where discovery.scanning.contains(project) { try? await Task.sleep(for:.milliseconds(100)) }
                    guard let inventory = discovery.inventories[project],inventory.provider.Checksum.isEmpty,
                          Set(inventory.tools.map(\.Name)) == ["queue_depth","failed_builds","replica_lag_seconds"] else { exit(18) }
                    var policy = InvestigationPolicy()
                    for tool in inventory.tools {
                        policy[tool] = trial.name == "tools-blocked" ? .block :
                          (tool.Name == "replica_lag_seconds" ? (trial.name == "tools-revoke" ? .allow : .ask) : trial.name == "tools-silent" ? .allow : .block)
                    }
                    WorkspaceInvestigation.shared.setPolicy(policy,project:project,client:trial.client)
                    WorkspaceInvestigation.shared.start(trial.client,in:tabs,includeAsk:true,operation:.workflow,question:trial.question)
                }
                return
            }
            WorkspaceInvestigation.shared.start(trial.client,in:tabs,includeAsk:trial.includeAsk,operation:trial.operation,question:trial.question)
        }
    }
    static func captureAgentChoices(_ tabs: Tabs) async {
        let id = WorkspaceInvestigation.sampleID
        let model = WorkspaceInvestigation.shared
        func settle() async { try? await Task.sleep(for:.milliseconds(650)) }
        func settings() async {
            installationChecked = false
            tabs.showMCPSettings = true
            for _ in 0..<120 where !installationChecked { try? await Task.sleep(for:.milliseconds(100)) }
            guard installationChecked else { exit(10) }
            await settle()
        }
        for _ in 0..<180 where !setupChecked { try? await Task.sleep(for:.milliseconds(100)) }
        precondition(setupChecked && ProjectMCP.clients(id).isEmpty)
        await settle()
        capture("choose-agent")
        model.setMCP(true,project:id,client:.claude)
        precondition(ProjectMCP.clients(id) == [.claude] && !ProjectMCP.enabled(id,.codex))
        await settle()
        capture("claude-only")
        try? await Task.sleep(for:.milliseconds(200))
        capture("default")
        await settings()
        captureSettings("mcp-settings")
        model.setMCP(false,project:id,client:.claude)
        precondition(ProjectMCP.clients(id) == [.claude] && !ProjectMCP.enabled(id,.claude))
        await settle()
        captureSettings("mcp-disabled")
        tabs.showMCPSettings = false
        await settle()
        capture("mcp-off")
        model.setMCP(true,project:id,client:.claude)
        model.setMCP(true,project:id,client:.codex)
        precondition(ProjectMCP.clients(id) == [.claude,.codex])
        await settle()
        capture("both-agents")
        await settings()
        captureSettings("both-settings")
        model.setPolicy(InvestigationPolicy(health:.block),project:id,client:.claude)
        model.removeClient(project:id,client:.claude)
        precondition(ProjectMCP.clients(id) == [.codex] && !ProjectMCP.enabled(id,.claude))
        precondition(InvestigationPolicy.load(id,.claude).health == .block)
        await settle()
        captureSettings("codex-settings")
        tabs.showMCPSettings = false
        await settle()
        // Stored tab preference is still Claude here. It must fall back to Codex.
        capture("codex-only")
        model.removeClient(project:id,client:.codex)
        precondition(ProjectMCP.clients(id).isEmpty)
        await settle()
        capture("after-removal")
        model.setMCP(true,project:id,client:.codex)
        await settle()
        print("PASS setup, each single agent, pause, both, removal and saved rules")
        try! ChatHost.testResources(output,ports:[44011,44012,44013],discovery:true,docker:true,diagnostics:true)
        await ProjectDiscovery.shared.refresh(id)
        await settle()
        capture("action-permissions")
        NotificationCenter.default.post(name:Notification.Name("test.changePolicy"),object:nil)
        await settle()
        guard let panel = tabs.window?.attachedSheet,
              let view = panel.contentView,let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(23) }
        precondition(view.bounds.height > 370)
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try! bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("change-policy.png"))
        panel.cancelOperation(nil)
        await settle()
        try! ChatHost.clearResources()
        await ProjectDiscovery.shared.refresh(id)
        await settle()
        captureCompactLayout(tabs)
    }

    static func captureCompactLayout(_ tabs:Tabs) {
        // Only the separate UI test bundle uses these temporary settings.
        let appearance = Appearance.shared
        let previous = appearance.mode, oldLight = appearance.lightTheme
        let size = tabs.window?.frame.size
        tabs.window?.setContentSize(NSSize(width:1000,height:640))
        appearance.select(.clean)
        UserDefaults.standard.set(InvestigationClient.Kind.codex.rawValue,forKey:"olonghon.preferredClient")
        let id = WorkspaceInvestigation.sampleID
        let saved = InvestigationPolicy.load(id,.codex)
        var layout = InvestigationPolicy(health:.allow,log:.ask,jobs:.block,restart:.block)
        for tool in ProjectDiscovery.shared.inventories[id]?.tools ?? [] {
            layout[tool] = tool.Name == "queue_depth" ? .allow : tool.Name == "failed_builds" ? .block : .ask
        }
        WorkspaceInvestigation.shared.setPolicy(layout,project:id,client:.codex)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            capture("compact-light")
            if let size, let window = tabs.window { window.setFrame(NSRect(origin:window.frame.origin,size:size),display:true) }
            appearance.select(oldLight)
            appearance.setMode(previous)
            WorkspaceInvestigation.shared.setPolicy(saved,project:id,client:.codex)
            exit(0)
        }
    }
    static func captureSettings(_ name: String) {
        guard let view = tabs?.window?.attachedSheet?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(9) }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name+".png"))
    }
    static func didRead() {
        let model = WorkspaceInvestigation.shared
        guard model.reads.count == 1 else { return }
        precondition(model.runStatus == .active)
        if trial.name == "mcp-stop" {
            let id = WorkspaceInvestigation.sampleID
            let other: InvestigationClient.Kind = trial.client == .claude ? .codex : .claude
            capture("mcp-active")
            model.setMCP(false,project:id,client:trial.client)
            precondition(model.runStatus == .stopping && !model.canStop)
            precondition(!ProjectMCP.enabled(id,trial.client) && ProjectMCP.enabled(id,other))
            clicked = true
            return
        }
        if trial.name == "completed" { capture("active") }
        if trial.outcome == "Revoked", let button = revokeButton, button.window != nil,
           button.isEnabled && ["Read-only access active","Worker offline"].contains(model.state) {
            button.performClick(nil)
            clicked = true
        }
    }
    static func beforeDispatch() {
        guard trial.name == "tools-revoke", let button = revokeButton, button.window != nil, button.isEnabled else { return }
        button.performClick(nil)
        clicked = true
    }
    static func didDispatch() {
        if trial.name == "restart-stopped", let button = revokeButton, button.window != nil, button.isEnabled {
            button.performClick(nil)
            clicked = true
        }
    }
    static func finished(_ row:InvestigationRecord, closed:Bool, cleaned:Bool) {
        if CommandLine.arguments[1] == "--workspace-chats" {return}
        if CommandLine.arguments[1] == "--workspace-resources" {
            let answer = WorkspaceInvestigation.shared.answer ?? ""
            let ok = closed && cleaned && row.outcome == "Completed" && row.delivered == 2 && prompts == 1 &&
                row.prompted?.first?.contains("production_") == true && answer.contains("731") && answer.contains("3")
            print(ok ? "PASS" : "FAIL",row.client,"in-app actions",row.outcome,row.reads,"prompts",prompts)
            fflush(stdout)
            guard ok else { exit(11) }
            index += 1
            DispatchQueue.main.asyncAfter(deadline:.now()+0.6) {
                capture("results-"+row.client)
                if index == 2 { try! ChatHost.clearResources(); exit(0) }
                runResourceCheck()
            }
            return
        }
        let mode = trial.outcome
        var ok = row.operation == trial.operation && row.outcome == mode && row.project == WorkspaceInvestigation.sampleID && row.client == trial.client.title
        if trial.name == "dynamic-revoke" {
            ok = ok && row.requested == row.reads && row.reads.count == 1
        } else {
            ok = ok && row.requested?.sorted() == trial.expectedScope.sorted()
        }
        ok = ok && row.prompted == trial.expectedPrompt
        ok = ok && prompts == (trial.expectedPrompt.isEmpty ? 0 : 1)
        if !toolsOnly { ok = ok && InvestigationPolicy.load(row.project,trial.client) == trial.policy }
        if toolsOnly && mode == "Completed" {
            let result = WorkspaceInvestigation.shared.answer ?? ""
            ok = ok && (trial.name == "tools-silent" ? result.contains("7") && result.contains("3") : result.contains("4"))
        }
        switch mode {
        case "Completed":
            ok = ok && row.auditClosed == true && closed && cleaned && row.bytes > 0 && row.bytes <= 1024 * row.delivered
            if trial.operation == .recovery {
                ok = ok && row.workerStarts == 1 && row.delivered == 1 && row.reads == ["worker.preflight","worker.verify"]
            } else {
                ok = ok && row.delivered == trial.expectedScope.count && row.reads.sorted() == trial.expectedScope.sorted()
            }
        case "Denied" where toolsOnly:
            ok = ok && row.delivered == 0 && row.bytes == 0 && row.reads.isEmpty
        case "Needs review":
            ok = ok && clicked && closed && cleaned && row.workerStarts == 1 && row.reads == ["worker.preflight"]
            ok = ok && row.delivered == 0 && row.bytes == 0
        case "Revoked" where toolsOnly:
            ok = ok && clicked && row.reads.isEmpty && row.bytes == 0 && row.delivered == 0
        case "Revoked":
            ok = ok && row.auditClosed == true && clicked && closed && cleaned && row.reads.count == 1 && row.delivered == 0 && row.bytes == 0
            if trial.operation == .recovery { ok = ok && row.workerStarts == 0 && row.reads == ["worker.preflight"] }
        default:
            ok = ok && row.workerStarts == nil && !closed && cleaned == (trial.name == "dynamic-denied") && row.reads.isEmpty && row.delivered == 0 && row.bytes == 0
        }
        let model = WorkspaceInvestigation.shared
        if trial.name.hasPrefix("mcp-") {
            ok = ok && model.mcpStatus(row.project,trial.client) == .off
            if trial.name == "mcp-off" {
                model.setMCP(true,project:row.project,client:trial.client)
                ok = ok && model.mcpStatus(row.project,trial.client) == .idle
            }
        } else { ok = ok && model.mcpStatus(row.project,trial.client) == .idle }
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL",row.client,trial.name,row.outcome,"prompts",prompts,"SSH",row.reads,"starts",row.workerStarts ?? 0,"authorized",row.delivered,"bytes",row.bytes,"closed",closed,"cleaned",cleaned,"clicked",clicked)
        fflush(stdout)
        rows.append(row)
        try? JSONEncoder().encode(rows).write(to:output.appendingPathComponent("sessions.json"),options:.atomic)
        let shot = trial.name
        index += 1
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            capture(shot)
            if toolsOnly { capture(shot + (row.client == "Codex" ? "-codex" : "-claude")) }
            if shot.hasPrefix("dynamic-") { capture(shot + "-" + (row.client == "Codex" ? "codex" : "claude")) }
            if shot == "restart" { capture(row.client == "Codex" ? "codex-restart" : "claude-restart") }
            next()
        }
    }
}
#endif
