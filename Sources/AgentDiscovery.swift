#if OLONGHON_WORKSPACE
import Foundation

// Every inventory is scoped to one saved route. Probe descriptions are fixed
// locally. Only a position in the filtered output can be supplied by MCP.
enum AgentDiscovery {
    static let services = "/usr/bin/env LC_ALL=C /usr/bin/systemctl --no-pager --no-ask-password list-units --type=service --all --no-legend --plain --full"
    static let dockerFormat = #"{{.Names}}\t{{.Image}}\t{{.State}}\t{{.Status}}\t{{.Networks}}\t{{.ID}}"#
    static let dockerCLI = "/usr/bin/env -i LC_ALL=C /usr/bin/docker --host unix:///var/run/docker.sock"
    static let docker = dockerCLI+" ps -a --no-trunc --format '"+dockerFormat+"'"
    static func catalog(_ scope:QueryScope)throws ->String {
        guard scope.valid else { throw LabError.invalid }
        // Use the same socket, login and schema as the eventual query. No
        // samples, defaults, comments, function bodies or connection details.
        return """
        BEGIN READ ONLY;
        SET LOCAL search_path = pg_catalog;
        SET LOCAL statement_timeout = '2500ms';
        SET LOCAL lock_timeout = '500ms';
        WITH cols AS (
          SELECT c.relname AS t,a.attname AS f,ty.typname AS kind,
            EXISTS (SELECT FROM pg_index i WHERE i.indrelid=c.oid AND i.indisprimary AND a.attnum=ANY(i.indkey)) AS pk,
            c.relkind='r' AND NOT c.relispartition AND NOT c.relhasrules AND NOT c.relhastriggers
            AND NOT r.rolsuper AND NOT r.rolbypassrls AND c.relowner<>r.oid
            AND a.attname<>'id' AND a.attgenerated='' AND a.attidentity=''
            AND EXISTS (SELECT FROM pg_index i JOIN pg_attribute k ON k.attrelid=c.oid AND k.attnum=i.indkey[0]
              WHERE i.indrelid=c.oid AND i.indisprimary AND i.indisvalid AND i.indnkeyatts=1 AND k.attname='id'
              AND k.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype)
              AND has_column_privilege(c.oid,k.attnum,'SELECT')) AS eligible,
            has_column_privilege(c.oid,a.attnum,'UPDATE') AND NOT has_table_privilege(c.oid,'UPDATE') AS u,
            has_column_privilege(c.oid,a.attnum,'INSERT') AND NOT has_table_privilege(c.oid,'INSERT')
            AND EXISTS (SELECT FROM pg_attribute k WHERE k.attrelid=c.oid AND k.attname='id'
              AND has_column_privilege(c.oid,k.attnum,'INSERT')) AS ins
          FROM pg_namespace n JOIN pg_class c ON n.oid=c.relnamespace
          JOIN pg_attribute a ON a.attrelid=c.oid JOIN pg_type ty ON ty.oid=a.atttypid
          JOIN pg_roles r ON r.rolname=current_user
          WHERE n.nspname='\(scope.schema)' AND has_schema_privilege(n.oid,'USAGE')
            AND c.relkind IN ('r','v','m','p') AND a.attnum>0 AND NOT a.attisdropped
            AND has_column_privilege(c.oid,a.attnum,'SELECT')
          ORDER BY c.relname,a.attnum LIMIT 2049
        )
        SELECT row_to_json(cols) FROM cols;
        ROLLBACK;

        """
    }

    struct Column:Decodable {
        let t,f,kind:String
        let pk,eligible,u,ins:Bool
    }
    typealias Row = [String:String]
    static func sensitive(_ name:String)->Bool {
        let key = name.lowercased().replacingOccurrences(of:"_",with:"")
        return ["password","passwd","secret","token","apikey","privatekey","credential","auth","session","salt","hash","permission","role","admin","billing","payment","creditcard","ssn"].contains { key.contains($0) }
    }
    static func rows(_ action:ResourceAction,_ data:Data)throws ->[Row] {
        guard data.count <= 512*1024,let text = String(data:data,encoding:.utf8) else { throw LabError.invalid }
        let lines = text.split(separator:"\n")
        guard lines.count <= 2048 else { throw LabError.invalid }
        var rows:[Row] = []
        var seen = Set<String>()
        func safe(_ name:String)->Bool {
            name.range(of:#"\A[A-Za-z0-9_][A-Za-z0-9_./:@+-]{0,190}\z"#,options:.regularExpression) != nil
        }
        for line in lines {
            let row:Row, key:String
            switch action {
            case .postgres_catalog:
                let c = try JSONDecoder().decode(Column.self,from:Data(line.utf8))
                guard QueryScope.identifier(c.t),QueryScope.identifier(c.f),safe(c.kind),
                      !sensitive(c.t),!sensitive(c.f) else { continue }
                key = c.t+"."+c.f
                var access = ["select"]
                if c.eligible && c.u { access.append("update") }
                if c.eligible && c.ins { access.append("insert") }
                row = ["column":key,"type":c.kind,"key":c.pk ? "primary" : "", "grants":access.joined(separator:",")]
            case .linux_services:
                let parts = line.split(maxSplits:4,whereSeparator:\.isWhitespace).map(String.init)
                guard parts.count >= 4,parts[0].hasSuffix(".service") else { throw LabError.invalid }
                let unit = String(parts[0].dropLast(8))
                guard parts[1] == "loaded",safe(unit),safe(parts[2]),safe(parts[3]) else { continue }
                key = unit
                row = ["service":unit,"state":parts[2],"substate":parts[3]]
            case .docker_containers:
                let parts = line.split(separator:"\t",omittingEmptySubsequences:false).map(String.init)
                guard parts.count == 6,DockerTarget.validName(parts[0]),safe(parts[2]),DockerTarget.validID(parts[5]) else { throw LabError.invalid }
                let networks = parts[4].split(separator:",").map(String.init).filter(safe)
                let health = ["healthy","unhealthy","health: starting"].first { parts[3].contains("("+$0+")") }
                key = parts[0]
                row = ["container":key,"internalID":parts[5],"image":safe(parts[1]) ? parts[1] : "unavailable",
                       "state":parts[2],"health":health ?? "unknown","networks":String(networks.joined(separator:",").prefix(180))]
            default: throw LabError.invalid
            }
            guard seen.insert(key).inserted else { throw LabError.invalid }
            rows.append(row)
        }
        return rows
    }
    static func page(_ rows:[Row],offset:Int)throws ->String {
        guard rows.allSatisfy({ $0["internalID"] == nil }),offset >= 0,offset <= rows.count else { throw LabError.invalid }
        var count = min(24,rows.count-offset)
        while count > 0 || offset == rows.count {
            var result:[String:Any] = ["items":Array(rows[offset..<(offset+count)]),"total":rows.count]
            if offset+count < rows.count { result["nextOffset"] = String(offset+count) }
            let data = try JSONSerialization.data(withJSONObject:result,options:[.sortedKeys,.withoutEscapingSlashes])
            if data.count <= 4096 { return String(decoding:data,as:UTF8.self) }
            count -= 1
        }
        throw LabError.invalid
    }
    static func permits(_ change:SQLChange,rows:[Row])->Bool {
        let grant = change.insert ? "insert" : "update"
        return change.fields.allSatisfy { field in
            rows.contains { row in
                row["column"] == change.table+"."+field &&
                row["grants"]?.split(separator:",").contains(Substring(grant)) == true
            }
        }
    }
}

extension ResourceBinding {
    func offset(_ arguments:String)throws ->Int {
        let args = try JSONDecoder().decode([String:String].self,from:Data(arguments.utf8))
        let value = args["offset"] ?? "0"
        guard action.inventory,args["target"] == target.alias,args["action"] == action.rawValue,
              args.count == (args["offset"] == nil ? 2 : 3),
              let offset = Int(value),String(offset) == value,(0...2048).contains(offset) else { throw LabError.invalid }
        return offset
    }

    func discover(_ kind:ResourceAction,scope:QueryScope,gate:SessionGate,current:()->Bool)throws ->[AgentDiscovery.Row] {
        let remote:String, input:String?
        switch kind {
        case .postgres_catalog:
            input = try AgentDiscovery.catalog(scope)
            remote = AgentPlan.sql("",scope).remote
        case .linux_services: remote = AgentDiscovery.services; input = nil
        case .docker_containers: remote = AgentDiscovery.docker; input = nil
        default: throw LabError.invalid
        }
        let data = try runSSH(remote,input:input,limit:512*1024,gate:gate,current:current)
        return try AgentDiscovery.rows(kind,data)
    }

    // Check live privileges and loaded units again immediately before changes.
    // An inventory returned to the model never becomes a grant.
    func available(_ plan:AgentPlan?,args:String,policy:ResourcePolicy,gate:SessionGate,current:()->Bool)throws ->Bool {
        let scope = policy.scope(target.env)
        switch plan {
        case .write(let change):
            return try AgentDiscovery.permits(change,rows:discover(.postgres_catalog,scope:scope,gate:gate,current:current))
        case .service(let op):
            return try discover(.linux_services,scope:scope,gate:gate,current:current).contains { $0["service"] == op.unit }
        default:
            guard action == .restart_failed else { return true }
            let unit = try service(args)
            return try discover(.linux_services,scope:scope,gate:gate,current:current).contains { $0["service"] == unit }
        }
    }
}
#endif

#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
func verifyDiscovery(_ target:ResourceHost)throws {
    var policy = ResourcePolicy()
    let env = target.env
    let automatic = ChangePolicy(profile:.balanced,discover:true)
    policy.setChanges(ChangePolicy(profile:.balanced,fields:"jobs.state"),environment:env)
    precondition(policy[env,.postgres_catalog] == .block)
    policy.setChanges(automatic,environment:env)
    precondition(policy[env,.postgres_catalog] == .allow && policy[env,.docker_containers] == .allow)
    policy[env,.sql] = .block
    policy[env,.service_status] = .block
    policy[env,.docker_containers] = .block
    policy.setChanges(ChangePolicy(profile:.protected,discover:true),environment:env)
    precondition(policy[env,.postgres_catalog] == .block && policy[env,.linux_services] == .block && policy[env,.docker_containers] == .block)
    policy.reset(env)
    precondition(policy[env,.sql] == .ask && policy[env,.linux_services] == .block)
    let rows = try AgentDiscovery.rows(.linux_services,Data("sync.service loaded active running Private description\nold.service not-found inactive dead Hidden".utf8))
    precondition(rows.count == 1 && rows[0]["service"] == "sync")
    let containers = try AgentDiscovery.rows(.docker_containers,Data("web\tapp:1\trunning\tUp 1 second (healthy)\tdefault\t\(String(repeating:"a",count:64))".utf8))
    precondition(containers.first?["health"] == "healthy")
    let page = try AgentDiscovery.page(Array(repeating:rows[0],count:35),offset:0)
    precondition(page.contains("nextOffset") && page.utf8.count <= 4096)
    precondition((try? AgentDiscovery.page(rows,offset:3)) == nil)
    precondition((try? AgentDiscovery.rows(.linux_services,Data("bad response".utf8))) == nil)
    let binding = ResourceBinding(target:target,action:.postgres_catalog)
    let input = try JSONEncoder().encode(["target":target.alias,"action":"postgres_catalog","schema":"override"])
    precondition((try? binding.offset(String(decoding:input,as:UTF8.self))) == nil)
    let sql = #"{"t":"jobs","f":"state","kind":"text","pk":false,"eligible":true,"u":true,"ins":false}"#
    let fields = try AgentDiscovery.rows(.postgres_catalog,Data((sql+"\n"+sql.replacingOccurrences(of:"state",with:"api_token")).utf8))
    precondition(fields.count == 1)
    var parser = try AgentSQL("update jobs set state='ready' where id=1 and state='held'",scope:QueryScope())
    guard case .write(let change) = try parser.plan() else { throw LabError.invalid }
    precondition(AgentDiscovery.permits(change,rows:fields) && !AgentDiscovery.permits(change,rows:[]))
    print("PASS live discovery scope, overrides, sensitive names, paging, malformed responses and revoked permissions")
}
#endif
