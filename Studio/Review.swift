import Foundation
import CryptoKit

struct Snapshot:Codable,Identifiable{
    var id=UUID()
    var at=Date()
    let title,branch:String
    let content:[String:String]
}
struct Evidence:Codable,Identifiable{
    var id=UUID()
    var at=Date()
    var revision:String
    var output:Outcome
}
struct Recovery:Codable{
    var ready:Bool
    var elapsed:Double
    var image,container,before,after:String
}
struct ReviewBook:Codable{
    var objective=""
    var note=""
    var history=[Evidence]()
    var invalidated:Bool?
    var decision:String?
    var unmarkedAtApproval:Int?
    var accepted:String?
    var rehearsals=[Recovery]()
}
extension Session{
    func checkpoint(_ title:String,automatic:Bool=false){
        guard !dirty else{return}
        let fresh=readFiles(dir)
        var checkpoints=saved.points ?? []
        if automatic && checkpoints.last?.content==fresh{return}
        checkpoints.append(Snapshot(title:title,branch:currentBranch,content:fresh))
        saved.points=Array(checkpoints.suffix(20))
        record("Checkpoint",title)
        onChange?()
    }
    var toReview:[String]{Array(Set(changed).union(unseen)).sorted()}
    var scopeMatches:Bool{
        guard !saved.info.origin.isEmpty, currentBranch==saved.info.branch else{return false}
        let opts=["--no-optional-locks","-c","core.fsmonitor=false"]
        guard let tracked=try? run(tools.git,opts+["diff","--no-ext-diff","--no-renames","--name-only","-z",saved.info.origin,"--"],dir),
              let other=try? run(tools.git,opts+["ls-files","--others","--exclude-standard","-z"],dir) else{return false}
        let names=(tracked+other).split(separator:0).map{String(decoding:$0,as:UTF8.self)}
        return Set(names)==Set(changed)
    }
}
extension Hub{
    var runKey:String{loopGroup ?? active?.saved.group ?? "sample"}
    var book:ReviewBook{
        get{books[runKey] ?? ReviewBook()}
        set{books[runKey]=newValue}
    }
    var revision:String{SHA256.hash(data:input()).map{String(format:"%02x",$0)}.joined()}
    var fileCount:Int{Set(batch.flatMap{$0.changed}).count}
    var editCount:Int{batch.reduce(0){$0+$1.authored.count}}
    var pendingReview:Int{batch.reduce(0){total,s in total+s.authored.filter{!s.reviewed($0)}.count}}
    var blocked:Bool{checking || chatting || inBatch || rehearsing || batch.contains{$0.dirty || $0.interactive}}
    var canAccept:Bool{
        !blocked && evidenceCurrent
    }
    var evidenceCurrent:Bool{
        !batch.contains{!$0.proposals.isEmpty} && outcome?.ok==true && outcome?.regression?.ok==true && book.history.first?.revision==revision && batch.contains{!$0.changed.isEmpty}
    }
    var currentDecision:String{
        guard let decision=book.decision else{return "In review"}
        guard book.accepted==revision else{return "Review again"}
        if decision=="Approved" && (!evidenceCurrent || batch.contains{$0.dirty}){return "Review again"}
        return decision
    }
    func checkScope()throws{
        guard !batch.isEmpty else{throw Issue.message("No tasks.")}
        for s in batch{
            let snapshot=Scan(s.dir)
            s.update(snapshot.content)
            if snapshot.branch==s.currentBranch && snapshot.branch==s.saved.info.branch && snapshot.head != s.head && !snapshot.head.isEmpty{
                s.generation+=1;s.head=snapshot.head;s.log=history(s.dir)
            }
            guard !snapshot.head.isEmpty,snapshot.branch==s.currentBranch,snapshot.head==s.head,s.scopeMatches else{
                book.invalidated=true;book.accepted=nil;outcome=nil;sync()
                throw Issue.message("Check the branch and files in "+s.saved.info.title+". Git sees changes outside the supported text snapshot. Review them in your editor first.")
            }
        }
    }
    func decide(_ accept:Bool,confirming expected:String?=nil)throws{
        if accept{
            try checkScope()
            guard canAccept else{throw Issue.message("Run passing checks on the current revision first.")}
            if let expected{
                guard expected==revision else{throw Issue.message("The revision changed. Check the latest changes before approving.")}
            }else if pendingReview>0{throw Issue.message("Confirm the entire revision or finish individual reviews.")}
            book.unmarkedAtApproval=pendingReview
        }
        book.decision=accept ? "Approved":"Changes requested"
        book.accepted=revision
        active?.record(book.decision!,String(revision.prefix(9)) + (accept ? " · \(pendingReview) changes without individual marks":""))
        sync()
    }
    func summary()->String{
        var result=["# "+projectName+" · "+currentDecision,"Revision "+String(revision.prefix(12)),book.objective]
        for task in batch{
            result.append("• "+task.saved.info.title+" ("+task.currentBranch+") · "+String(task.changed.count)+" changes")
            result.append(contentsOf:task.changed.map{"  "+(task.reviewed($0) ? "Reviewed ":"Unmarked ")+$0})
        }
        if let o=outcome{
            result.append(o.statusText)
            if let count=o.tests {
                result.append("Combined changes · "+(o.scope?.detail ?? "\(count) checks"))
            }
            if let original=o.regression {
                result.append("Original checks · "+(original.ok ? "passed":"failed")+" · "+(original.scope?.detail ?? "\(original.tests ?? 0) checks"))
            }
        }else{result.append("No current test result")}
        if currentDecision=="Approved",let n=book.unmarkedAtApproval{
            result.append("Approved as a revision · \(n) changes without individual review marks at approval")
        }
        if !book.note.isEmpty{result.append("Reviewer note\n"+book.note)}
        return result.joined(separator:"\n")
    }
    func fork(_ point:Snapshot)throws{
        guard !blocked else{throw Issue.message("Finish the active task and save drafts first.")}
        let info=try newDescriptor("Restore "+point.title)
        let folder=self.folder.appendingPathComponent(info.id)
        guard readFiles(folder)==baseline else{throw Issue.message("The base changed. The original session remains untouched.")}
        let prefix=folder.resolvingSymlinksInPath().path+"/"
        for name in Set(baseline.keys).union(point.content.keys){
            guard !name.hasPrefix("/"),!name.components(separatedBy:"/").contains(where:{$0.isEmpty || $0.hasPrefix(".")}) else{throw Issue.message("Unsupported path.")}
            let url=folder.appendingPathComponent(name)
            guard url.resolvingSymlinksInPath().path.hasPrefix(prefix) else{throw Issue.message("Unexpected path in checkpoint.")}
            if let body=point.content[name]{
                try files.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
                try body.write(to:url,atomically:true,encoding:.utf8)
            }else if baseline[name] != nil{try files.removeItem(at:url)}
        }
        guard readFiles(folder)==point.content else{throw Issue.message("Restored contents did not match. The original session remains untouched.")}
        var data=Saved(info:info,selected:point.content.keys.sorted().first ?? "README.md")
        data.group=UUID().uuidString
        attach(data)
        let restored=tabs.last!
        restored.record("Restored from "+point.branch,point.title)
        if let first=restored.changed.first{restored.select(first)}
        open(restored)
        reviewing=false
    }
    func rehearse(){
        guard !blocked,let task=active else{return}
        let key=runKey
        rehearsing=true
        task.record("Approved service rehearsal","Disposable local Docker only");sync()
        Task{
            defer{rehearsing=false;sync()}
            do{
                let data=try await Task.detached{
                    try run(tools.runtime,["runner","rehearse"])
                }.value
                let receipt=try JSONDecoder().decode(Recovery.self,from:data)
                let previous=books[key]?.rehearsals ?? []
                books[key,default:ReviewBook()].rehearsals=Array(([receipt]+previous).prefix(6))
                task.record("Service recovery verified","HTTP 200 · new start time · container removed")
            }catch{
                task.record("Recovery check failed","Verify Docker and local resources")
                self.error=error.localizedDescription
            }
        }
    }
}
