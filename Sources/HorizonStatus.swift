#if OLONGHON_WORKSPACE
import Foundation

// Fixed read. Neither the program name nor any command text comes from the agent.
// Supervisor returns 3 when even one (possibly unrelated) program is down.
enum HorizonStatus {
    static let limit = 64 * 1024
    static let command = """
    cd / || exit 1
    ctl=/usr/bin/supervisorctl
    if [ ! -x "$ctl" ]; then ctl=/usr/local/bin/supervisorctl; fi
    if [ ! -x "$ctl" ]; then echo SUPERVISOR_MISSING; exit 0; fi
    LC_ALL=C "$ctl" status
    rc=$?
    case "$rc" in 0|3) ;; *) echo SUPERVISOR_UNAVAILABLE ;; esac
    """
    static func summary(_ data:Data)throws ->String {
        guard data.count <= limit, let text = String(data:data,encoding:.utf8) else { throw LabError.invalid }
        let lines = text.split(whereSeparator:\.isNewline)
        if lines.last == "SUPERVISOR_UNAVAILABLE" {
            return "Horizon status unknown. Check that Supervisor is reachable and the SSH account can read its status."
        }
        if lines == ["SUPERVISOR_MISSING"] {
            return "Horizon status unknown. supervisorctl was not found on this host."
        }
        let states = ["RUNNING","STARTING","STOPPING","STOPPED","BACKOFF","EXITED","FATAL","UNKNOWN"]
        var counts = [String:Int]()
        for line in lines {
            let fields = line.split(maxSplits:2,whereSeparator:\.isWhitespace)
            guard fields.count >= 2,states.contains(String(fields[1])) else { throw LabError.invalid }
            let names = fields[0].split(separator:":")
            guard names.contains(where: {
                String($0).range(of:#"(?i)\A(?:laravel[-_.])?horizon(?:[-_.]?[0-9]+)?\z"#,options:.regularExpression) != nil
            }) else { continue }
            counts[String(fields[1]),default:0] += 1
        }
        guard !counts.isEmpty else {
            return "Horizon status unknown. Supervisor lists no matching Horizon program. Check the configured program name."
        }
        let summary = states.compactMap { state in counts[state].map { "\($0) \(state)" } }.joined(separator:", ")
        return "Supervisor · Horizon processes: "+summary+". Process state only. Queue health and pause status are unknown."
    }
}
#endif
