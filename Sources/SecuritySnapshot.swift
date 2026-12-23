#if OLONGHON_WORKSPACE
import Foundation

// Only aggregates and fingerprints cross SSH. Never accept a user-supplied path,
// pattern, service or command. A missing probe is distinct from a zero count.
struct SecuritySnapshot {
    static let command = #"""
    cd / || exit 1
    export LC_ALL=C PATH=/usr/bin:/bin
    [ "$(uname -s)" = Linux ] || exit 1
    fingerprint() {
      [ -f "$1" ] && [ ! -L "$1" ] && [ "$(stat -c %s "$1")" -le 1048576 ] || return 1
      sum=$(sha256sum < "$1") || return 1
      printf '%s' "$sum" | cut -c1-64
    }
    keys=-
    if [ -n "$HOME" ] && [ -x "$HOME" ]; then
      dir="$HOME/.ssh"
      if [ ! -e "$dir" ] && [ ! -L "$dir" ]; then
        keys=absent
      elif [ -d "$dir" ] && [ -x "$dir" ] && [ ! -L "$dir" ]; then
        if [ ! -e "$dir/authorized_keys" ] && [ ! -L "$dir/authorized_keys" ]; then
          keys=absent
        else
          keys=$(fingerprint "$dir/authorized_keys") || keys=-
        fi
      fi
    fi
    accounts=$(fingerprint /etc/passwd) || accounts=-
    extra=$(awk -F: 'NF!=7 || $3 !~ /^[0-9]+$/ {bad=1}
      $3==0 && $1!="root" {n++}
      END {if(bad || !NR) exit 1; print n+0}' /etc/passwd) || extra=-
    mode=-
    if [ -f /etc/shadow ] && [ ! -L /etc/shadow ]; then
      mode=$(stat -c %a /etc/shadow) || mode=-
    fi
    # The polling session normally generates an SSH log entry. An empty
    # result cannot establish that these messages reach the journal at all.
    auth=$( (journalctl --system -q --no-pager -o cat --since '10 minutes ago' -n 501 \
            _COMM=sshd _COMM=sshd-session _COMM=sshd-auth 2>/dev/null && printf '\nEND_OK\n') |
      awk -v uid="$(id -u)" '
        /^Failed (password|publickey|keyboard-interactive|none)/ {fail++}
        /^Accepted [^ ]+ for root from / {root++}
        END {
          if($0!="END_OK" || NR<=2) exit 1
          print fail+0,(uid>0 ? root+0 : "-"),(NR>502 ? 1 : 0)
        }') || auth='- - -'
    printf 'S1 %s %s %s %s %s\n' "$auth" "$extra" "$mode" "$accounts" "$keys"
    """#
    let failures, root, extra, shadowMode:Int?
    let capped:Bool
    let accounts, keys:String?
    init?(_ data:Data) {
        guard data.count <= 256, let line=String(data:data,encoding:.ascii), line.last=="\n" else { return nil }
        let p=line.dropLast().split(separator:" ",omittingEmptySubsequences:false).map(String.init)
        func count(_ value:String,_ max:Int)->Bool {
            if value=="-" { return true }
            guard let n=Int(value), n>=0, n<=max else { return false }
            return String(n)==value
        }
        func digest(_ value:String)->Bool {
            value=="-" || (value.count==64 && value.allSatisfy { "0123456789abcdef".contains($0) })
        }
        guard p.count==8,p[0]=="S1",count(p[1],501),count(p[2],501),count(p[3],1),
              (p[1]=="-") == (p[3]=="-"), p[1] != "-" || p[2]=="-",
              (Int(p[1]) ?? 0)+(Int(p[2]) ?? 0)<=501,
              count(p[4],1000000),p[5]=="-" || (1...4).contains(p[5].count) && p[5].allSatisfy({"01234567".contains($0)}),
              digest(p[6]),digest(p[7]) || p[7]=="absent" else { return nil }
        failures=Int(p[1]); root=Int(p[2]); capped=p[3]=="1"
        extra=Int(p[4]); shadowMode=Int(p[5],radix:8)
        accounts=p[6]=="-" ? nil : p[6]
        keys=p[7]=="-" ? nil : p[7]
    }
}

struct SecurityCheck:Identifiable {
    enum Rule:String,CaseIterable,Codable {
        case failures="Failed SSH sign-ins", root="Root SSH sign-ins", extra="Additional administrator accounts (UID 0)"
        case shadow="Password file permissions", accounts="Local account changes", keys="SSH key changes"
    }
    enum Status:String { case clear="Clear", review="Review", missing="Unavailable", baseline="Recorded" }
    let id:Rule
    let status:Status
    let detail:String
}

enum SecurityEvent:Equatable,Codable {
    case threshold(MetricKind,Int,Int), recovered(MetricKind), metricsMissing
    case finding(SecurityCheck.Rule), unavailable(SecurityCheck.Rule), failed, connectionChanged
    var label:String {
        switch self {
        case .threshold(let kind,let value,let minutes): "\(kind.rawValue) at or above \(value)\(kind.unit) for \(minutes) min"
        case .recovered(let kind): kind.rawValue+" back below threshold"
        case .metricsMissing: "Monitor reading unavailable"
        case .finding(let rule): rule.rawValue
        case .unavailable(let rule): rule.rawValue+" unavailable"
        case .failed: "Security check failed"
        case .connectionChanged: "Watch stopped because the saved connection changed"
        }
    }
}

struct SecurityHistory {
    private(set) var baseline:[SecurityCheck.Rule:String]=[:]
    init(reference:[SecurityCheck.Rule:String]=[:]) { baseline=reference }
    var failureLimit=5
    private var active=Set<SecurityCheck.Rule>()
    private(set) var checks=[SecurityCheck]()
    private(set) var sample:SecuritySnapshot?
    private(set) var date:Date?
    private(set) var failed=false
    var findings:[SecurityCheck] { checks.filter { $0.status == .review } }
    var gaps:Int { checks.filter { $0.status == .missing }.count }
    var changed:Bool { findings.contains { $0.id == .accounts || $0.id == .keys } }

    // Failed/partial reads never resolve an incident or replace a known baseline.
    mutating func observe(_ value:SecuritySnapshot?,at now:Date = .now)->[SecurityEvent] {
        let previous=failed
        failed=value==nil
        guard let s=value else { return previous ? [] : [.failed] }
        sample=s; date=now
        var events=[SecurityEvent]()
        var rows=[SecurityCheck]()
        func row(_ rule:SecurityCheck.Rule,_ status:SecurityCheck.Status,_ detail:String) {
            rows.append(.init(id:rule,status:status,detail:detail))
        }
        let window=s.capped ? "Latest 501 SSH messages only. Earlier events may be missing." : "Last 10 minutes"
        if let n=s.failures {
            row(.failures,n>=failureLimit ? .review : s.capped ? .missing : .clear,"\(n) failed · \(window) · Review at \(failureLimit)")
        } else { row(.failures,.missing,"No recent SSH messages visible in the systemd journal.") }
        if let n=s.root {
            row(.root,n>0 ? .review : s.capped ? .missing : .clear,"\(n) accepted · \(window)")
        } else { row(.root,.missing,s.failures==nil ? "No recent SSH messages visible in the systemd journal." : "Use a non-root connection to exclude the watcher’s own sign-ins.") }
        if let n=s.extra {
            row(.extra,n>0 ? .review : .clear,"\(n) local \(n==1 ? "account" : "accounts") besides root with full privileges")
        } else { row(.extra,.missing,"Couldn’t inspect local user IDs.") }
        if let mode=s.shadowMode {
            let risk=mode & 0o027 != 0
            row(.shadow,risk ? .review : .clear,"/etc/shadow · Mode \(String(mode,radix:8))" + (risk ? " · Group write or public access" : ""))
        } else { row(.shadow,.missing,"Couldn’t read /etc/shadow permissions.") }
        for (rule,current,path) in [(SecurityCheck.Rule.accounts,s.accounts,"/etc/passwd"),(.keys,s.keys,"~/.ssh/authorized_keys")] {
            guard let current else { row(rule,.missing,"Can’t fingerprint \(path)."); continue }
            if let original=baseline[rule] {
                let changed=current != original
                row(rule,changed ? .review : .clear,path+(changed ? " changed since the reference reading." : " matches the reference reading."))
            } else {
                baseline[rule]=current
                row(rule,.baseline,path+(current=="absent" ? " was absent." : " recorded for comparison."))
            }
        }
        for check in rows {
            if check.status == .review {
                if active.insert(check.id).inserted { events.append(.finding(check.id)) }
            } else if check.status == .missing {
                if checks.first(where:{$0.id==check.id})?.status != .missing {
                    events.append(.unavailable(check.id))
                }
            } else { active.remove(check.id) }
        }
        checks=rows
        return events
    }
    mutating func acceptChanges() {
        guard !failed,changed,let sample,let date else { return }
        if let accounts=sample.accounts { baseline[.accounts]=accounts }
        if let keys=sample.keys { baseline[.keys]=keys }
        _ = observe(sample,at:date)
    }
}
#endif
