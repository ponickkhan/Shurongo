#if OLONGHON_WORKSPACE
import Foundation

// A small SELECT language compiled to fresh SQL. Never forward the source
// text to psql. Identifiers in every relation are bound to the saved schema.
struct QueryScope:Codable,Equatable {
    var database = "postgres"
    var schema = "agent_read"
    static func identifier(_ value:String)->Bool {
        value.range(of:#"\A[a-z_][a-z_0-9]{0,62}\z"#,options:.regularExpression) != nil
    }
    var valid:Bool {
        Self.identifier(database) && Self.identifier(schema) && !schema.hasPrefix("pg_") &&
        schema != "information_schema" && !database.hasPrefix("template")
    }
}

struct AgentSQL {
    private let tokens:[String]
    private let scope:QueryScope
    private var index = 0
    private var token:String { index < tokens.count ? tokens[index] : "" }

    init(_ text:String,scope:QueryScope)throws {
        guard scope.valid, !text.isEmpty, text.utf8.count <= 480,
              text.utf8.allSatisfy({ (32...126).contains($0) || [9,10,13].contains($0) }),
              !text.contains("\\") else { throw LabError.invalid }
        self.scope = scope
        let lex = try NSRegularExpression(pattern:#"\s+|[A-Za-z_][A-Za-z_0-9]*|[0-9]+(?:\.[0-9]+)?|'(?:[^'\r\n]|'')*'|<>|!=|<=|>=|[<>=,.*();]"#)
        var words:[String] = []
        let input = text as NSString
        var offset = 0
        for match in lex.matches(in:text,range:NSRange(location:0,length:input.length)) {
            guard match.range.location == offset else { throw LabError.invalid }
            offset = NSMaxRange(match.range)
            let s = input.substring(with:match.range)
            if !s.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
                words.append(s.hasPrefix("'") ? s : s.lowercased())
            }
        }
        guard offset == input.length && words.count <= 240 else { throw LabError.invalid }
        tokens = words
    }

    private mutating func eat(_ word:String)->Bool {
        guard token == word else { return false }
        index += 1
        return true
    }
    private mutating func require(_ word:String)throws {
        guard eat(word) else { throw LabError.invalid }
    }
    private mutating func identifier()throws -> String {
        guard QueryScope.identifier(token) else { throw LabError.invalid }
        let value = token
        index += 1
        return "\""+value+"\""
    }
    private mutating func relation()throws -> String {
        var table = try identifier()
        if eat(".") {
            guard table == "\""+scope.schema+"\"" else { throw LabError.invalid }
            table = try identifier()
        }
        var name = "\""+scope.schema+"\"."+table
        if eat("as") { name += " AS " + (try identifier()) }
        return name
    }
    private mutating func column()throws -> String {
        let c = try identifier()
        if eat(".") { return try c+"."+identifier() }
        return c
    }
    private mutating func expression()throws ->String {
        if ["count","min","max","avg","sum"].contains(token),index+1 < tokens.count,tokens[index+1] == "(" {
            let function = token
            index += 2
            var arg:String
            if function == "count" && eat("*") { arg = "*" }
            else {
                let distinct = eat("distinct")
                arg = try (distinct ? "DISTINCT " : "") + column()
            }
            try require(")")
            return "pg_catalog."+function+"("+arg+")"
        }
        return try column()
    }
    private mutating func predicate()throws -> String {
        let c = try column()
        if eat("is") {
            let negated = eat("not")
            try require("null")
            return c+(negated ? " IS NOT NULL" : " IS NULL")
        }
        guard ["=","!=","<>","<","<=",">",">="].contains(token) else { throw LabError.invalid }
        let op = token
        index += 1
        let literal = token
        guard literal.hasPrefix("'") || literal.first?.isNumber == true || ["true","false"].contains(literal) else { throw LabError.invalid }
        index += 1
        return c+" "+op+" "+literal
    }
    mutating func compile()throws ->String {
        try require("select")
        var sql = eat("distinct") ? "SELECT DISTINCT " : "SELECT "
        if eat("*") { sql += "*" }
        else {
            var fields:[String] = []
            repeat {
                var field = try expression()
                if eat("as") { field += " AS " + (try identifier()) }
                fields.append(field)
            } while eat(",")
            sql += fields.joined(separator:", ")
        }
        try require("from")
        sql += " FROM " + (try relation())
        var joins = 0
        while token == "join" || token == "inner" || token == "left" {
            joins += 1
            guard joins <= 3 else { throw LabError.invalid }
            let left = eat("left")
            if !left { _ = eat("inner") }
            try require("join")
            sql += (left ? " LEFT JOIN " : " JOIN ") + (try relation())
            try require("on")
            sql += " ON " + (try column())
            try require("=")
            sql += " = " + (try column())
        }
        if eat("where") {
            sql += " WHERE " + (try predicate())
            while token == "and" || token == "or" {
                sql += " "+token.uppercased()+" "
                index += 1
                sql += try predicate()
            }
        }
        if eat("group") {
            try require("by")
            sql += " GROUP BY " + (try column())
            while eat(",") { sql += ", " + (try column()) }
        }
        if eat("order") {
            try require("by")
            var ordering:[String] = []
            repeat {
                var field = try expression()
                if eat("desc") { field += " DESC" }
                else if eat("asc") { field += " ASC" }
                ordering.append(field)
            } while eat(",")
            sql += " ORDER BY "+ordering.joined(separator:", ")
        }
        var limit = 25
        if eat("limit") {
            guard let value = Int(token),(1...25).contains(value) else { throw LabError.invalid }
            limit = value
            index += 1
        }
        _ = eat(";")
        guard index == tokens.count else { throw LabError.invalid }
        return sql+" LIMIT "+String(limit)
    }
    private mutating func name()throws ->String {
        guard QueryScope.identifier(token) else { throw LabError.invalid }
        let value = token
        index += 1
        return value
    }
    private mutating func literal()throws ->String {
        guard token.hasPrefix("'") || token.first?.isNumber == true || ["true","false","null"].contains(token) else { throw LabError.invalid }
        let value = token
        index += 1
        return value
    }
    private mutating func recordID()throws ->String {
        guard let id = Int64(token), id > 0, String(id) == token else { throw LabError.invalid }
        index += 1
        return String(id)
    }
    private mutating func assignments(_ separator:String)throws ->[(String,String)] {
        var pairs:[(String,String)] = []
        repeat {
            let column = try name()
            guard column != "id", !pairs.contains(where:{ $0.0 == column }),pairs.count < 6 else { throw LabError.invalid }
            try require("=")
            pairs.append((column,try literal()))
        } while eat(separator)
        return pairs
    }
    mutating func plan()throws ->AgentPlan {
        if token == "select" {
            let sql = try compile()
            return .sql(sql,scope)
        }
        let insert = eat("insert")
        if insert { try require("into") }
        else { try require("update") }
        var table = try name()
        if eat(".") {
            guard table == scope.schema else { throw LabError.invalid }
            table = try name()
        }
        var ids:[String] = [], values:[(String,String)] = [], previous:[(String,String)] = []
        if insert {
            try require("(")
            try require("id")
            var fields:[String] = []
            try require(",")
            repeat {
                let field = try name()
                guard field != "id",!fields.contains(field),fields.count < 6 else { throw LabError.invalid }
                fields.append(field)
            } while eat(",")
            try require(")")
            try require("values")
            try require("(")
            ids.append(try recordID())
            for field in fields { try require(","); values.append((field,try literal())) }
            try require(")")
        } else {
            try require("set")
            values = try assignments(",")
            try require("where")
            try require("id")
            if eat("=") { ids.append(try recordID()) }
            else {
                try require("in")
                try require("(")
                repeat {
                    let id = try recordID()
                    guard ids.count < 10, !ids.contains(id) else { throw LabError.invalid }
                    ids.append(id)
                } while eat(",")
                try require(")")
            }
            if eat("and") {
                previous = try assignments("and")
                guard Set(previous.map{$0.0}) == Set(values.map{$0.0}) else { throw LabError.invalid }
            }
        }
        _ = eat(";")
        guard index == tokens.count else { throw LabError.invalid }
        return .write(SQLChange(scope:scope,table:table,ids:ids,values:values,previous:previous,insert:insert))
    }
}

// A positive integer primary key is checked on the database. Only explicit
// IDs are permitted. A stale compare, missing ID or failed readback aborts
// the entire transaction before COMMIT. No source SQL goes to the server.
struct SQLChange {
    let scope:QueryScope
    let table:String
    let ids:[String]
    let values,previous:[(String,String)]
    let insert:Bool
    var guarded:Bool { !previous.isEmpty }
    var fields:[String] { values.map { $0.0 } }
    var count:Int { ids.count }
    var relation:String { "\""+scope.schema+"\".\""+table+"\"" }
    var predicate:String { "\"id\" IN ("+ids.joined(separator:", ")+")" }
    func matches(_ pairs:[(String,String)])->String {
        pairs.map { " AND \""+$0.0+"\" IS NOT DISTINCT FROM "+$0.1 }.joined()
    }
    var statement:String {
        if insert {
            let columns = fields.map { "\""+$0+"\"" }.joined(separator:", ")
            return "INSERT INTO \(relation) (\"id\", \(columns)) VALUES (\(ids[0]), \(values.map{$0.1}.joined(separator:", ")))"
        }
        let changes = values.map { "\""+$0.0+"\" = "+$0.1 }.joined(separator:", ")
        return "UPDATE ONLY \(relation) SET \(changes) WHERE "+predicate+matches(previous)
    }
    var input:String {
        """
        BEGIN;
        SET LOCAL search_path = pg_catalog;
        SET LOCAL standard_conforming_strings = on;
        SET LOCAL statement_timeout = '2500ms';
        SET LOCAL lock_timeout = '500ms';
        SELECT "id" FROM ONLY \(relation) LIMIT 0;
        SELECT 1 / count(*) FROM pg_class c
        JOIN pg_index i ON i.indrelid=c.oid AND i.indisprimary AND i.indisvalid AND i.indnkeyatts=1
        JOIN pg_attribute a ON a.attrelid=c.oid AND a.attnum=i.indkey[0] AND a.attname='id'
        WHERE c.oid='\(relation)'::regclass AND c.relkind='r' AND NOT c.relispartition
          AND NOT c.relhasrules AND NOT c.relhastriggers
          AND a.atttypid IN ('int2'::regtype,'int4'::regtype,'int8'::regtype)
          AND EXISTS (SELECT 1 FROM pg_roles WHERE rolname=current_user AND NOT rolsuper AND NOT rolbypassrls AND oid<>c.relowner);
        WITH changed AS (\(statement) RETURNING "id")
        SELECT 1 / (count(*) = \(count))::int FROM changed;
        SELECT 1 / (count(*) = \(count))::int FROM ONLY \(relation) WHERE \(predicate)\(matches(values));
        COMMIT;
        SELECT 'committed \(count)';

        """
    }
    var receipt:String { "1\n1\n1\ncommitted \(count)\n" }
}

// No free-form shell. Each stage has a fixed executable and an argument
// grammar. The compiler supplies all pipes and quotes. No file operands,
// shell expansion, process arguments or user-provided program paths.
struct AgentCommand {
    let preview:String
    let command:String
    let inherits:ResourceAction?

    init(_ source:String)throws {
        guard source.utf8.count <= 384, source.utf8.allSatisfy({ (32...126).contains($0) }) else { throw LabError.invalid }
        let stages = source.split(separator:"|",omittingEmptySubsequences:false)
        guard (1...5).contains(stages.count) else { throw LabError.invalid }
        var rendered:[String] = []
        var display:[String] = []
        var parent:ResourceAction?
        for (i,line) in stages.enumerated() {
            let parts = line.split(separator:" ").map(String.init)
            guard let name = parts.first else { throw LabError.invalid }
            let args = Array(parts.dropFirst())
            func flags(_ choices:[String])->Bool { args.allSatisfy(choices.contains) && args.count <= 4 }
            var path = "/usr/bin/"+name
            let ok:Bool
            if i == 0 {
                switch name {
                case "uname": ok = flags(["-s","-r","-m","-v","-o","-sr","-sm","-srmo","-a"])
                case "uptime": ok = flags(["-p","-s"]); parent = .uptime
                case "df": ok = flags(["-h","-P","-i","-T","-k","-hT","-ih","/"]); parent = .disk
                case "free": ok = flags(["-h","-m","-g","-k","-b","-t","-w","--mega","--giga"])
                case "nproc": ok = flags(["--all"])
                case "date": ok = flags(["-u","-I","-Is","--iso-8601=seconds"])
                case "arch": ok = args.isEmpty
                case "ps":
                    let fields:Set<String> = ["pid","ppid","comm","pcpu","pmem","%cpu","%mem","rss","etime","stat","time","nlwp"]
                    ok = (2...3).contains(args.count) && args[0] == "-eo" &&
                        args[1].split(separator:",",omittingEmptySubsequences:false).allSatisfy { fields.contains(String($0)) } &&
                        (args.count == 2 || ["--sort=-pcpu","--sort=-pmem","--sort=-rss","--sort=-%cpu","--sort=-%mem"].contains(args[2]))
                case "systemctl":
                    ok = args.count == 2 && args[0] == "is-active" &&
                        args[1].range(of:#"\A[A-Za-z0-9][A-Za-z0-9_-]{0,62}\.service\z"#,options:.regularExpression) != nil
                    parent = .service_status
                default: throw LabError.invalid
                }
            } else {
                switch name {
                case "head","tail":
                    ok = args.count == 2 && args[0] == "-n" && args[1].allSatisfy(\.isNumber) && (1...50).contains(Int(args[1]) ?? 0)
                case "wc": ok = args == ["-l"] || args == ["-c"] || args == ["-w"]
                case "sort": ok = flags(["-n","-r","-u","-nr","-rn","-h","-hr","-rh"])
                case "uniq": ok = flags(["-c","-d","-u"])
                case "grep":
                    ok = args.count == 2 && args[0] == "-F" && args[1].range(of:#"\A[A-Za-z0-9_][A-Za-z0-9_.-]{0,63}\z"#,options:.regularExpression) != nil
                case "cut":
                    ok = args.count == 2 && args[0] == "-c" && args[1].range(of:#"\A[1-9][0-9]{0,2}(-[1-9][0-9]{0,2})?\z"#,options:.regularExpression) != nil
                default: throw LabError.invalid
                }
            }
            guard ok, !parts.contains(where:{ $0.contains("'") }) else { throw LabError.invalid }
            display.append(parts.joined(separator:" "))
            if !args.isEmpty { path += " " + args.map { "'"+$0+"'" }.joined(separator:" ") }
            // systemctl reports a known, inactive unit with status 3.
            if name == "systemctl" { path = "{ "+path+" || [ $? -eq 3 ]; }" }
            rendered.append(path)
        }
        inherits = parent
        preview = display.joined(separator:" | ")
        let pipeline = rendered.joined(separator:" | ")
        // An unavailable diagnostic must not turn into a successful count of zero.
        if stages.count > 1 {
            command = "/bin/bash -o pipefail -c '" + pipeline.replacingOccurrences(of:"'",with:"'\\''") + "'"
        } else { command = pipeline }
    }
}
enum AgentPlan {
    case sql(String,QueryScope)
    case terminal(AgentCommand)
    case write(SQLChange)
    case service(ServiceChange)
    var changes:Bool {
        switch self {
        case .write,.service:return true
        default:return false
        }
    }
    var label:String {
        switch self {
        case .write(let change):return change.insert ? "Insert a record" : "Update records"
        case .service(let op):return op.verb.capitalized+" service"
        case .sql:return "Read SQL"
        case .terminal:return "Run diagnostics"
        }
    }
    var preview:String {
        switch self {
        case .sql(let sql,let scope):return "Database · "+scope.database+"\n"+sql
        case .terminal(let pipeline):return pipeline.preview
        case .write(let change):return "Database · "+change.scope.database+"\n"+change.statement
        case .service(let op):return op.preview
        }
    }
    var input:String? {
        if case .write(let change) = self { return change.input }
        guard case .sql(let sql,_) = self else { return nil }
        return """
        BEGIN READ ONLY;
        SET LOCAL search_path = pg_catalog;
        SET LOCAL standard_conforming_strings = on;
        SET LOCAL statement_timeout = '2500ms';
        SET LOCAL lock_timeout = '500ms';
        SELECT pg_catalog.left(COALESCE(pg_catalog.json_agg(q)::text, '[]'),4097) FROM (\(sql)) AS q;
        ROLLBACK;

        """
    }
    var remote:String {
        switch self {
        case .service(let op):return op.command
        case .write(let change):
            return "/usr/bin/env -i LC_ALL=C PGCLIENTENCODING=UTF8 /usr/bin/psql -X -w -qAt -v ON_ERROR_STOP=1 -h /var/run/postgresql -d "+change.scope.database
        case .sql(_,let scope):
            return "/usr/bin/env -i LC_ALL=C PGCLIENTENCODING=UTF8 PGOPTIONS='-c default_transaction_read_only=on' /usr/bin/psql -X -w -qAt -v ON_ERROR_STOP=1 -h /var/run/postgresql -d "+scope.database
        case .terminal(let pipeline):
            return pipeline.command
        }
    }
    func verified(_ data:Data)throws ->String? {
        switch self {
        case .write(let change):
            guard data == Data(change.receipt.utf8) else { throw LabError.service }
            return change.count == 1 ? "Committed and checked one row." : "Committed and checked \(change.count) rows."
        case .service:
            guard data == Data("1".utf8) else { throw LabError.service }
            return "Command succeeded. Service is active."
        default: return nil
        }
    }
}
#endif

#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
func verifyDynamicReads()throws {
    func read(_ source:String)throws ->String {
        var compiler = try AgentSQL(source,scope:QueryScope())
        return try compiler.compile()
    }
    let result = try read("SELECT state, COUNT(*) AS total FROM jobs WHERE queue = 'mail' GROUP BY state ORDER BY total DESC LIMIT 5;")
    precondition(result.contains("\"agent_read\".\"jobs\"") && result.contains("pg_catalog.count(*)") && result.hasSuffix("LIMIT 5"))
    let joined = try read("select a.id, b.name from jobs as a join workers as b on a.worker = b.id where a.state != 'done'")
    precondition(joined.contains("JOIN") && joined.hasSuffix("LIMIT 25"))
    for invalid in ["select * from pg_catalog.pg_roles","select * from other.jobs","delete from jobs",
                    "select * from jobs; select * from jobs","select * from jobs for update",
                    "select * into x from jobs","select * from jobs where id = 1 -- test",
                    "select now() from jobs","select * from jobs limit 26","select * from jobs where id = 'bad",
                    "select * from jobs where id = $$x$$","select * from jobs\\g","with x as (select 1) select * from x"] {
        precondition((try? read(invalid)) == nil)
    }
    for valid in ["uname -s | wc -l","ps -eo pid,comm,pcpu --sort=-pcpu | head -n 6","free -m","df -h / | tail -n 1"] {
        _ = try AgentCommand(valid)
    }
    for invalid in ["uname; date","uname |", "date -s 1","df /tmp", "df > output", "sh script", "ps -eo pid,args", "uname | head -n 3 /tmp/a", "uname | grep -F $(id)", "uname | sort -o out", "uname | wc -l\n", "uname && date"] {
        precondition((try? AgentCommand(invalid)) == nil)
    }
    var policy = ResourcePolicy()
    policy[.development,.terminal] = .allow
    policy[.development,.disk] = .block
    policy[.development,.uptime] = .ask
    let disk = AgentPlan.terminal(try AgentCommand("df -h /"))
    let uptime = AgentPlan.terminal(try AgentCommand("uptime -p"))
    precondition(OlonghonPolicy.evaluate(disk,policy:policy,env:.development).mode == .block)
    precondition(OlonghonPolicy.evaluate(uptime,policy:policy,env:.development).mode == .ask)
    let pipeline = try AgentCommand("uname -s | wc -l")
    precondition(pipeline.command.hasPrefix("/bin/bash -o pipefail -c "))
    precondition(policy[.production,.sql] == .block && policy[.production,.terminal] == .block)
    precondition(policy[.staging,.sql] == .ask && ResourcePolicy()[.development,.terminal] == .ask)
    policy[.development,.sql] = .allow
    policy.setScope(QueryScope(database:"ops",schema:"reports"),environment:.development)
    precondition(policy[.development,.sql] == .ask)
    print("PASS dynamic SQL, diagnostics, policy precedence, input rejection and SQL scope changes")
}
#endif
