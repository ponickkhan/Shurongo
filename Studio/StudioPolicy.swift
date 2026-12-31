import Foundation
import AppKit
import SwiftUI
enum ChatMode:String,CaseIterable,Codable{
    case ask="Ask",assist="Assist",agent="Agent",autopilot="Autopilot"
    var icon:String{switch self{case .ask:return "text.bubble";case .assist:return "pencil.and.outline";case .agent:return "bolt";case .autopilot:return "arrow.triangle.2.circlepath"}}
    var detail:String{switch self{case .ask:return "Read & explain";case .assist:return "Choose edits inline";case .agent:return "Apply permitted edits";case .autopilot:return "Edit, test & retry once"}}
}
enum Consent:String,Codable,CaseIterable{case allow="Allow",ask="Ask",block="Block"}
enum Capability:String,CaseIterable,Codable {
    case read="Read project text",create="Create files",edit="Edit files",delete="Move files to Trash",test="Run isolated tests",command="Run isolated commands",stage="Stage files",commit="Commit staged changes",push="Push branch"
    var standard:Consent{switch self{
    case .read,.create,.edit,.test:return .allow
    case .push:return .block
    default:return .ask}}
    var file:Bool{self == .create || self == .edit || self == .delete}
    var toolName:String{String(describing:self)}
}
struct Settings:Codable{
    var rules=[String:Consent]()
    var projectNotes:String?
    var trusted=[String]()
    var defaults=[String:Selection]()
    func decision(_ key:Capability,_ mode:ChatMode)->Consent{
        if mode == .ask && key != .read{return .block}
        if mode == .assist && !key.file && key != .read{return .block}
        let rule=rules[key.rawValue] ?? key.standard
        if rule == .block{return rule}
        if mode == .assist && key.file{return .ask}
        return rule
    }
}
struct Selection:Codable,Equatable{
    var model="",effort=""
}
struct Choice:Codable,Identifiable{
    var id,label:String
    var levels:[String]
}
struct FileProposal:Codable,Identifiable{
    var id=UUID()
    let path:String
    var before:String?
    var after:String?
    var kind:Capability{before==nil ? .create:after==nil ? .delete:.edit}
    var pieces:[Piece]{
        if before==nil || after==nil || before!.contains("\r") || after!.contains("\r"){return [Piece(old:before ?? "",new:after ?? "",index:0)]}
        return Piece.split(before!,after!)
    }
}
struct Piece:Identifiable{
    let old,new:String
    var index:Int
    var id:Int{index}
    var differs:Bool{old != new}
    static func split(_ from:String,_ to:String)->[Piece]{
        func splitLines(_ s:String)->[String]{
            var result=[String](),line=""
            for c in s{line.append(c);if c=="\n"{result.append(line);line=""}}
            if !line.isEmpty{result.append(line)}
            return result
        }
        let x=splitLines(from),y=splitLines(to)
        if x.count+y.count>2400{return [Piece(old:from,new:to,index:0)]}
        var minus=Set<Int>(),plus=Set<Int>()
        for d in y.difference(from:x){switch d{case .insert(let n,_,_):plus.insert(n);case .remove(let n,_,_):minus.insert(n)}}
        var i=0,j=0,result=[Piece]()
        while i<x.count || j<y.count{
            let a=i,b=j
            if minus.contains(i) || plus.contains(j){
                while minus.contains(i){i+=1};while plus.contains(j){j+=1}
            }else{
                while i<x.count && j<y.count && !minus.contains(i) && !plus.contains(j){i+=1;j+=1}
            }
            if i==a && j==b{return [Piece(old:from,new:to,index:0)]}
            result.append(Piece(old:x[a..<i].joined(),new:y[b..<j].joined(),index:result.count))
        }
        return result
    }
}
struct ActionRequest:Codable{
    var op:String
    var path:String?
    var text:String?
}
struct Answer:Codable{
    var answer:String
    var actions:[ActionRequest]
    static func parse(_ raw:String)throws->Answer{
        var line=raw.trimmingCharacters(in:.whitespacesAndNewlines)
        if line.hasPrefix("```"){line=line.components(separatedBy:"\n").dropFirst().dropLast().joined(separator:"\n")}
        if let result=try? JSONDecoder().decode(Answer.self,from:Data(line.utf8)){
            guard result.actions.count<=50 else{throw Issue.message("Too many changes in one turn. Split this request.")}
            return result
        }
        if line.contains("\"actions\"") && line.hasPrefix("{"){throw Issue.message("Incomplete proposal. Nothing was applied.")}
        return Answer(answer:raw,actions:[])
    }
}
extension Session{
    var mode:ChatMode{get{saved.mode ?? .agent}set{saved.mode=newValue}}
    var proposals:[FileProposal]{get{saved.proposals ?? []}set{saved.proposals=newValue}}
    func selectProposal(_ id:UUID?){proposalID=id ?? proposals.first?.id}
    var proposal:FileProposal?{proposals.first{$0.id==proposalID} ?? proposals.first}
    func thread(_ name:String)->String?{saved.threads?[name]}
    func saveThread(_ id:String?,_ name:String){
        var ids=saved.threads ?? [:];ids[name]=id;saved.threads=ids
    }
    func apply(_ change:FileProposal)throws{
        guard !dirty,readFiles(dir)[change.path]==change.before else{throw Issue.message("File changed since the proposal. Review the latest copy before retrying.")}
        try work.checkPath(change.path)
        if let body=change.after{
            guard body.utf8.count<=65536,!body.utf8.contains(0) else{throw Issue.message("Choose a text file under 64 KB.")}
            if change.before==nil{
                let url=try work.destination(change.path.leaf,in:change.path.parentPath)
                try Data(body.utf8).write(to:url,options:.withoutOverwriting)
            }else{
                let url=try work.existing(change.path)
                guard try Data(contentsOf:url)==Data(change.before!.utf8) else{throw Issue.message("Stale proposal.")}
                try body.write(to:url,atomically:true,encoding:.utf8)
            }
        }else{
            let url=try work.existing(change.path)
            let stamp=try work.inventory(url)
            guard stamp.count==1,stamp[""]?.folder==false,try Data(contentsOf:url)==Data((change.before ?? "").utf8) else{throw Issue.message("Only the proposed file can be removed.")}
            trashReceipt=try work.trash(change.path,matching:stamp)
        }
        record(change.kind.rawValue,change.path)
        refreshFiles()
        agentEdited(change.path,by:provider)
    }
}
extension Hub {
    func resolve(_ item:FileProposal,part:Int?=nil,accept:Bool)throws{
        guard !blocked,let s=active,let index=s.proposals.firstIndex(where:{$0.id==item.id}) else{throw Issue.message("Finish the running request or save your draft first.")}
        let original=s.proposals[index]
        guard original.before==item.before,original.after==item.after else{throw Issue.message("Proposal changed. Review again.")}
        if accept{
            guard settings.decision(item.kind,.agent) != .block else{throw Issue.message("Project permissions block this change.")}
            s.checkpoint("Before accepting edits",automatic:true)
        }
        var pending=item
        if let part,item.kind == .edit{
            let pieces=item.pieces
            guard pieces.indices.contains(part),pieces[part].differs else{return}
            if accept{pending.before=pieces.map{$0.id==part ? $0.new:$0.old}.joined()}
            else{pending.after=pieces.map{$0.id==part ? $0.old:$0.new}.joined()}
        }else if accept{pending.before=pending.after}else{pending.after=pending.before}
        if accept{try s.apply(FileProposal(path:item.path,before:item.before,after:pending.before))}
        var all=s.proposals
        if pending.before==pending.after{all.remove(at:index)}else{all[index]=pending}
        s.proposals=all;s.selectProposal(pending.before==pending.after ? nil:item.id)
        if let i=s.saved.messages?.indices.last, s.saved.messages?[i].decisions?[item.path] != nil{
            let previous=s.messages[i].decisions?[item.path]
            let choice=accept ? "Accepted":"Rejected"
            let mixed=previous != "Pending" && previous != choice
            s.saved.messages?[i].decisions?[item.path]=mixed ? "Partial":choice
        }
        s.record(accept ? "Accepted proposal":"Rejected proposal",item.path);sync()
    }
    func discover(_ name:String){
        guard catalogs[name]==nil else{return}
        catalogs[name]=[]
        Task{
            let path="provider"
            let values=await Task.detached{ () -> [Choice]? in
                guard let exe=approvedClient(name) else{return nil}
                return try? JSONDecoder().decode([Choice].self,from:run(tools.runtime,[path,"models",exe.path,name],nil,provider:true))}.value
            catalogs[name]=values ?? []
        }
    }
    func selection(_ s:Session,_ name:String)->Selection{s.saved.choices?[name] ?? settings.defaults[name] ?? Selection()}
}
