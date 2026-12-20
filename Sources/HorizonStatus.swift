#if OLONGHON_WORKSPACE
import Foundation

// Fixed read. Neither the program name nor any command text comes from the agent.
// Supervisor returns 3 when even one (possibly unrelated) program is down.
enum HorizonStatus {
    static let limit = 64 * 1024
    // Keep the process list on the host. Only count live Horizon processes and
    // follow actual parent IDs, so unrelated PHP workers cannot inflate a count.
    static let command = #"""
    cd / || exit 1
    export LC_ALL=C
    ctl=/usr/bin/supervisorctl
    if [ ! -x "$ctl" ]; then ctl=/usr/local/bin/supervisorctl; fi
    if [ ! -x "$ctl" ]; then echo SUPERVISOR_MISSING; exit 0; fi
    report=$("$ctl" status 2>&1)
    rc=$?
    case "$rc" in
      0|3) printf '%s\n' "$report"; exit 0 ;;
    esac
    case "$report" in
      *"Permission denied"*|*"PermissionError"*|*"EACCES"*|*"401 Unauthorized"*) ;;
      *) echo SUPERVISOR_UNAVAILABLE; exit 0 ;;
    esac
    snapshot=$(/usr/bin/ps -ww -eo pid=,ppid=,stat=,comm=,args= | /usr/bin/awk '
      $1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ && $3 !~ /^[ZXxTt]/ {
        if ($4 == "supervisord" || $5 ~ /(^|\/)supervisord$/ ||
            ($4 ~ /^python/ && $6 ~ /(^|\/)supervisord$/)) daemon[$1]=1
        if ($4 !~ /^php([0-9.]+)?$/ && $5 !~ /(^|\/)php([0-9.]+)?$/) next
        i=6
        while (i < NF && $i ~ /^-/) {
          if ($i == "-d" || $i == "-c") i++
          i++
        }
        if ($i !~ /(^|\/)artisan$/) next
        if ($(i+1) == "horizon") masters[$1]=$2
        if ($(i+1) == "horizon:supervisor") pools[$1]=$2
        if ($(i+1) == "horizon:work") workers[$1]=$2
      }
      END {
        for (i in masters) { m++; if (masters[i] in daemon) d++ }
        for (i in pools) if (pools[i] in masters) p++
        for (i in workers) if (workers[i] in pools && pools[workers[i]] in masters) w++
        print m+0, d+0, p+0, w+0
      }')
    if [ -n "$snapshot" ]; then printf 'HORIZON_SNAPSHOT %s\n' "$snapshot"
    else echo HORIZON_SNAPSHOT_UNAVAILABLE; fi
    """#

    private static func processSummary(_ line:Substring)throws ->String {
        let fields = line.split(separator:" ")
        let counts = fields.dropFirst().compactMap { UInt32($0) }
        guard fields.count == 5, counts.count == 4, counts[1] <= counts[0],
              counts[0] > 0 || counts[2] == 0, counts[2] > 0 || counts[3] == 0 else { throw LabError.invalid }
        let source = "Supervisor denied status access. Read-only process check: "
        guard counts[0] > 0 else {
            return source+"Horizon status unknown. No live Horizon master was visible to this account."
        }
        return source+"Horizon is running. Live Horizon masters: \(counts[0]). Directly managed by supervisord: \(counts[1]). Attached pools: \(counts[2]). Attached workers: \(counts[3]). Queue health and pause status are unknown."
    }

    static func summary(_ data:Data)throws ->String {
        guard data.count <= limit, let text = String(data:data,encoding:.utf8) else { throw LabError.invalid }
        let lines = text.split(whereSeparator:\.isNewline)
        if lines.count == 1, let line = lines.first, line.hasPrefix("HORIZON_SNAPSHOT ") {
            return try processSummary(line)
        }
        if lines == ["HORIZON_SNAPSHOT_UNAVAILABLE"] {
            return "Horizon status unknown. Supervisor denied status access and process counts were unavailable."
        }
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
