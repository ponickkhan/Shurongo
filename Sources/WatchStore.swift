#if OLONGHON_WORKSPACE
import Foundation
import SQLite3

struct WatchScope:Hashable {
    let project:UUID
    let target:UUID
    let route:String
    init(_ project:UUID,_ host:ResourceHost) {
        self.project=project; target=host.id; route=host.route
    }
    var id:String { project.uuidString+"/"+target.uuidString+"/"+route }
}

enum MetricKind:String,Codable,CaseIterable {
    case cpu="CPU",memory="RAM",disk="Root disk",network="Network"
    var unit:String { self == .network ? "MiB/s" : "%" }
    func value(_ s:ServerMetrics)->Double {
        switch self {
        case .cpu: s.cpu
        case .memory: s.memoryPercent
        case .disk: s.diskPercent
        case .network: (Double(s.incoming)+Double(s.outgoing))/1048576
        }
    }
}
struct WatchRules:Codable,Equatable {
    var limits=[MetricKind:Int]()
    var minutes=5
    var failures=5
    var valid:Bool {
        (1...60).contains(minutes) && (1...500).contains(failures) &&
        limits.allSatisfy { (1...($0.key == .network ? 100000 : 100)).contains($0.value) }
    }
}

// Require consecutive observed samples spanning the configured time. A polling
// gap interrupts the pending duration, but cannot clear an existing incident.
struct MetricEvaluator {
    private var since=[MetricKind:Date]()
    private var previous:Date?
    private var configuration:WatchRules?
    private(set) var firing=Set<MetricKind>()
    private var unavailable=false
    mutating func sample(_ reading:ServerMetrics?,rules:WatchRules,interval:Int)->[SecurityEvent] {
        if configuration != rules { self=Self(); configuration=rules }
        guard let reading else {
            previous=nil; since.removeAll()
            defer { unavailable=true }
            return unavailable ? [] : [.metricsMissing]
        }
        unavailable=false
        if let previous {
            let elapsed=reading.date.timeIntervalSince(previous)
            if elapsed<=0 || elapsed>Double(interval)*1.5+3 { since.removeAll() }
        }
        previous=reading.date
        var events=[SecurityEvent]()
        for metric in MetricKind.allCases {
            guard let limit=rules.limits[metric] else { continue }
            if metric.value(reading) < Double(limit) {
                since[metric]=nil
                if firing.remove(metric) != nil { events.append(.recovered(metric)) }
                continue
            }
            let start=since[metric] ?? reading.date
            since[metric]=start
            if reading.date.timeIntervalSince(start)>=Double(rules.minutes*60),firing.insert(metric).inserted {
                events.append(.threshold(metric,limit,rules.minutes))
            }
        }
        return events
    }
}

struct MetricBucket:Identifiable {
    let id:Int
    let count:Int
    let average,peak:[Double]
    func value(_ metric:MetricKind,maximum:Bool)->Double {
        (maximum ? peak : average)[MetricKind.allCases.firstIndex(of:metric)!]
    }
}
struct WatchChange:Identifiable {
    let id:Int,date:Date,text:String
}

@MainActor final class WatchStore {
    #if TESTING || OLONGHON_PREVIEW
    static let shared=WatchStore(file:nil)
    #else
    static let shared=WatchStore(file:FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("Shurongo/Watch/history.sqlite"))
    #endif
    enum Problem:Error { case unavailable, damaged }
    private var connection:OpaquePointer?
    private var nextCleanup=Date.distantPast
    private(set) var ready=false

    init(file:URL?) {
        do {
            if let file {
                try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,
                                                        attributes:[.posixPermissions:0o700])
            }
            guard sqlite3_open_v2(file?.path ?? ":memory:",&connection,SQLITE_OPEN_CREATE|SQLITE_OPEN_READWRITE|SQLITE_OPEN_NOFOLLOW,nil)==SQLITE_OK else { return }
            sqlite3_busy_timeout(connection,150)
            if let file { try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path) }
            try execute("PRAGMA journal_mode=WAL")
            try execute("PRAGMA synchronous=FULL")
            try execute("CREATE TABLE IF NOT EXISTS records (id TEXT PRIMARY KEY, value TEXT NOT NULL)")
            try execute("CREATE TABLE IF NOT EXISTS timeline (scope TEXT,stamp INTEGER,entry TEXT)")
            try execute("CREATE INDEX IF NOT EXISTS timeline_time ON timeline(scope,stamp)")
            try execute("""
                CREATE TABLE IF NOT EXISTS samples (scope TEXT,minute INTEGER,n INTEGER,
                  cpu REAL,ram REAL,disk REAL,net REAL,pc REAL,pr REAL,pd REAL,pn REAL,
                  PRIMARY KEY(scope,minute)) WITHOUT ROWID
                """)
            try execute("CREATE INDEX IF NOT EXISTS samples_expiry ON samples(minute)")
            try cleanup(at:.now)
            ready=true
        } catch { ready=false }
    }
    deinit { sqlite3_close_v2(connection) }

    private func execute(_ sql:String,_ values:[String]=[],row:((OpaquePointer)->Void)?=nil)throws {
        var statement:OpaquePointer?
        guard let connection,sqlite3_prepare_v2(connection,sql,-1,&statement,nil)==SQLITE_OK,let statement else { throw Problem.unavailable }
        defer { sqlite3_finalize(statement) }
        for (offset,value) in values.enumerated() {
            guard sqlite3_bind_text(statement,Int32(offset+1),value,-1,unsafeBitCast(-1,to:sqlite3_destructor_type.self))==SQLITE_OK else { throw Problem.unavailable }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row?(statement)
            case SQLITE_DONE: return
            default: throw Problem.unavailable
            }
        }
    }
    func transaction(_ body:() throws ->Void)throws {
        try execute("BEGIN IMMEDIATE")
        do { try body(); try execute("COMMIT") }
        catch { try? execute("ROLLBACK"); throw error }
    }
    func get<T:Decodable>(_ id:String,as type:T.Type)throws ->T? {
        guard ready else { throw Problem.unavailable }
        var text:String?
        try execute("SELECT value FROM records WHERE id=?",[id]) { text=String(cString:sqlite3_column_text($0,0)) }
        guard let text else { return nil }
        guard let result=try? JSONDecoder().decode(T.self,from:Data(text.utf8)) else { throw Problem.damaged }
        return result
    }
    func put<T:Encodable>(_ id:String,_ value:T)throws {
        guard ready else { throw Problem.unavailable }
        let json=String(decoding:try JSONEncoder().encode(value),as:UTF8.self)
        try execute("INSERT OR REPLACE INTO records VALUES (?,?)",[id,json])
    }
    func rules(_ scope:WatchScope)throws ->WatchRules {
        let value=try get(scope.id+"/rules",as:WatchRules.self) ?? WatchRules()
        guard value.valid else { throw Problem.damaged }
        return value
    }
    func save(_ rules:WatchRules,_ scope:WatchScope)throws {
        guard rules.valid else { throw Problem.damaged }
        try put(scope.id+"/rules",rules)
    }
    func reference(_ scope:WatchScope)throws ->[SecurityCheck.Rule:String] {
        let result=try get(scope.id+"/files",as:[SecurityCheck.Rule:String].self) ?? [:]
        for (key,digest) in result {
            guard key == .accounts || key == .keys,
                  (key == .keys && digest=="absent") || digest.wholeMatch(of:#/[a-f0-9]{64}/#) != nil else { throw Problem.damaged }
        }
        return result
    }
    func record(_ scope:WatchScope,_ entries:[String],at date:Date = .now)throws {
        guard ready else { throw Problem.unavailable }
        for text in entries {
            try execute("INSERT INTO timeline VALUES(?,?,?)",[scope.id,String(Int(date.timeIntervalSince1970)),text])
        }
    }
    func changes(_ scope:WatchScope)throws ->[WatchChange] {
        var changes=[WatchChange]()
        try execute("SELECT rowid,stamp,entry FROM timeline WHERE scope=? ORDER BY stamp DESC,rowid DESC LIMIT 100",[scope.id]) {
            changes.append(.init(id:Int(sqlite3_column_int64($0,0)),date:Date(timeIntervalSince1970:sqlite3_column_double($0,1)),
                                 text:String(cString:sqlite3_column_text($0,2))))
        }
        return changes
    }
    func cleanup(at now:Date)throws {
        guard now>=nextCleanup else { return }
        let cutoff=Int(now.timeIntervalSince1970)-30*86400
        try execute("DELETE FROM samples WHERE minute < ?",[String(cutoff/60)])
        try execute("DELETE FROM timeline WHERE stamp < ?",[String(cutoff)])
        nextCleanup=now.addingTimeInterval(3600)
    }
    func remove(_ project:UUID)throws {
        guard ready else { throw Problem.unavailable }
        let pattern=[project.uuidString+"/%"]
        try transaction {
            try execute("DELETE FROM samples WHERE scope LIKE ?",pattern)
            try execute("DELETE FROM timeline WHERE scope LIKE ?",pattern)
            try execute("DELETE FROM records WHERE id LIKE ?",pattern)
        }
    }
    func append(_ sample:ServerMetrics,_ scope:WatchScope)throws {
        guard ready else { throw Problem.unavailable }
        try cleanup(at:sample.date)
        let values=MetricKind.allCases.map { String($0.value(sample)) }
        try execute("""
            INSERT INTO samples VALUES(?,?,1,?,?,?,?,?,?,?,?)
            ON CONFLICT(scope,minute) DO UPDATE SET n=n+1,
              cpu=cpu+excluded.cpu,ram=ram+excluded.ram,disk=disk+excluded.disk,net=net+excluded.net,
              pc=max(pc,excluded.pc),pr=max(pr,excluded.pr),pd=max(pd,excluded.pd),pn=max(pn,excluded.pn)
            """,[scope.id,String(Int(sample.date.timeIntervalSince1970)/60)]+values+values)
    }
    // Bucket by elapsed time, keeping the peak as well as the sample-weighted mean.
    func buckets(_ scope:WatchScope,minutes:Int,at now:Date = .now)throws ->[MetricBucket] {
        guard ready,[60,1440,10080,43200].contains(minutes) else { throw Problem.unavailable }
        let last=Int(now.timeIntervalSince1970)/60,start=last-minutes+1,width=max(1,minutes/240)
        var result=[MetricBucket]()
        try execute("""
            SELECT (minute-?)/?,sum(n),sum(cpu)/sum(n),sum(ram)/sum(n),sum(disk)/sum(n),sum(net)/sum(n),
                   max(pc),max(pr),max(pd),max(pn) FROM samples
            WHERE scope=? AND minute BETWEEN ? AND ? GROUP BY 1 ORDER BY 1
            """,[String(start),String(width),scope.id,String(start),String(last)]) { stmt in
                let group=Int(sqlite3_column_int64(stmt,0))
                result.append(.init(id:(start+group*width)*60,count:Int(sqlite3_column_int64(stmt,1)),
                    average:(2...5).map { sqlite3_column_double(stmt,Int32($0)) },
                    peak:(6...9).map { sqlite3_column_double(stmt,Int32($0)) }))
            }
        return result
    }
}
#endif
