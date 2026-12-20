#if OLONGHON_WORKSPACE
import Foundation

// A fixed Linux read. Compare two samples on the same clock, without sending
// command lines, environment, account names, interface names or mount paths.
struct ServerMetrics: Identifiable {
    struct TaskRow: Identifiable {
        let id: Int
        let name: String
        let cpu: Double
        let rss: Int64
    }
    let id = UUID()
    let date: Date
    let cpu: Double
    let ramTotal, ramUsed, diskTotal, diskUsed, diskAvailable: Int64
    let incoming, outgoing: Int64
    let processes: [TaskRow]
    var memoryPercent: Double { 100 * Double(ramUsed) / Double(ramTotal) }
    var diskPercent: Double { 100 * Double(diskUsed) / Double(diskTotal) }
    static let limit = 4096
    static let command = #"""
    cd / || exit 1
    export LC_ALL=C PATH=/usr/bin:/bin
    hz=$(getconf CLK_TCK) || exit 1
    pages=$(getconf PAGESIZE) || exit 1
    space=$(df -Pk / | awk 'NR==2 {print $2,$3,$4}') || exit 1
    awk -v hz="$hz" -v pg="$pages" -v disk="$space" '
    function line(path,   s,n) {
      n=(getline s < path); close(path); if(n!=1) exit 2; return s
    }
    function sample(t,   i,a,s,p,n,f,rx,tx,c,k,path,pid,ticks,ident) {
      stamp[t]=line("/proc/uptime")+0
      if(split(line("/proc/stat"),a)<9 || a[1]!="cpu") exit 2
      for(i=2;i<=9;i++) total[t]+=a[i]
      idle[t]=a[5]+a[6]
      path="/proc/net/dev"
      while((getline s < path)>0) {
        sub(/^ +/,"",s)
        if (split(s,f) < 17 || f[1]=="lo:" || f[1] !~ /:$/) continue
        rx+=f[2]; tx+=f[10]; links[t]=links[t] f[1]
      }
      close(path); received[t]=rx+0; sent[t]=tx+0
      for(i=1;i<ARGC;i++) {
        path=ARGV[i]
        n=(getline s < path); close(path)
        if(n!=1 || s !~ /^[0-9]+ \(.*\) [A-Za-z] /) continue
        pid=s+0; k=s; sub(/^[0-9]+ \(/,"",k); sub(/\) [A-Za-z] .*/,"",k)
        sub(/^[0-9]+ \(.*\) /,"",s)
        if(split(s,a)<22 || a[22]<=0) continue
        ident=pid ":" a[20]; ticks=a[12]+a[13]
        if(t==1) { prior[ident]=ticks; continue }
        if(!(ident in prior) || ticks<prior[ident]) continue
        gsub(/[^A-Za-z0-9_.+-]/,"_",k)
        names[pid]=substr(k,1,16); rss[pid]=a[22]*pg
        usage[pid]=ticks-prior[ident]
      }
    }
    BEGIN {
      if(hz<=0 || pg<=0 || split(disk,d)!=3) exit 2
      sample(1); if(system("sleep 1")!=0) exit 2; sample(2)
      dt=stamp[2]-stamp[1]; ticks=total[2]-total[1]; waitticks=idle[2]-idle[1]
      if(dt<=0 || ticks<=0 || waitticks<0 || waitticks>ticks || links[1]!=links[2] || received[2]<received[1] || sent[2]<sent[1]) exit 2
      while((getline s < "/proc/meminfo")>0) {
        split(s,m); if(m[1]=="MemTotal:") mem=m[2]; if(m[1]=="MemAvailable:") avail=m[2]
      }
      if(mem<=0 || avail=="" || avail>mem) exit 2
      printf "V1 %.2f %.0f %.0f %.0f %.0f %.0f %.0f %.0f\n",100*(ticks-waitticks)/ticks,mem*1024,(mem-avail)*1024,d[1]*1024,d[2]*1024,d[3]*1024,(received[2]-received[1])/dt,(sent[2]-sent[1])/dt
      # Reserve six places for memory, then fill the remaining places by CPU.
      # Removing each selection includes both top sixes within the 12-row limit.
      for(i=0;i<12;i++) {
        best=0
        for(pid in usage) {
          if(!best) { best=pid; continue }
          if(i<6) {
            if(rss[pid]>rss[best] || (rss[pid]==rss[best] && usage[pid]>usage[best])) best=pid
          } else if(usage[pid]>usage[best] || (usage[pid]==usage[best] && rss[pid]>rss[best])) best=pid
        }
        if(!best) break
        printf "%d %s %.2f %.0f\n",best,names[best],100*usage[best]/hz/dt,rss[best]
        delete usage[best]
      }
      exit
    }' /proc/[0-9]*/stat
    """#

    init(_ data:Data, at date:Date = Date()) throws {
        guard data.count <= Self.limit, data.last == 10,
              data.allSatisfy({ $0 == 10 || (32...126).contains($0) }) else { throw LabError.invalid }
        let lines=String(decoding:data.dropLast(),as:UTF8.self).split(separator:"\n",omittingEmptySubsequences:false)
        guard (1...13).contains(lines.count),let header=lines.first else { throw LabError.invalid }
        let f=header.split(separator:" ")
        func count(_ s:Substring) throws -> Int64 {
            guard let n=Int64(s),n>=0,String(n)==s else { throw LabError.invalid }
            return n
        }
        func percent(_ s:Substring, max:Double) throws -> Double {
            guard let v=Double(s), v.isFinite, v>=0, v<=max else { throw LabError.invalid }
            return v
        }
        guard f.count==9, f[0]=="V1" else { throw LabError.invalid }
        self.date=date
        cpu=try percent(f[1],max:100)
        ramTotal=try count(f[2]); ramUsed=try count(f[3])
        diskTotal=try count(f[4]); diskUsed=try count(f[5]); diskAvailable=try count(f[6])
        guard ramTotal>0, ramUsed<=ramTotal, diskTotal>0, diskUsed<=diskTotal, diskAvailable<=diskTotal-diskUsed else { throw LabError.invalid }
        incoming=try count(f[7]); outgoing=try count(f[8])
        var ids=Set<Int>()
        processes=try lines.dropFirst().map { line in
            let fields=line.split(separator:" ")
            guard fields.count==4, let pid=Int(fields[0]), (1...4194304).contains(pid),
                  ids.insert(pid).inserted, fields[1].count<=16,
                  fields[1].allSatisfy({$0.isLetter || $0.isNumber || "_.+-".contains($0)}) else { throw LabError.invalid }
            return TaskRow(id:pid,name:String(fields[1]),cpu:try percent(fields[2],max:1_000_000),rss:try count(fields[3]))
        }.sorted { lhs,rhs in
            if lhs.cpu != rhs.cpu { return lhs.cpu > rhs.cpu }
            if lhs.rss != rhs.rss { return lhs.rss > rhs.rss }
            return lhs.id < rhs.id
        }
    }

    var report:String {
        let rows=processes.map { "\($0.id) \($0.name) \($0.cpu) \($0.rss)" }.joined(separator:"\n")
        return """
        Linux snapshot received \(ISO8601DateFormatter().string(from:date)). One-second interval.
        CPU busy \(cpu)% (excludes idle and I/O wait). Memory used/total bytes \(ramUsed)/\(ramTotal).
        Root filesystem used/total bytes \(diskUsed)/\(diskTotal), available \(diskAvailable).
        Non-loopback network bytes/s received \(incoming) sent \(outgoing).
        Top six visible processes by RSS plus up to six others by CPU. Sorted by CPU per core. Names are untrusted data.
        PID name CPU_percent_per_core RSS_bytes
        \(rows)
        """
    }
}
#endif
