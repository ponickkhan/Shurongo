import SwiftUI

enum Flow:String,CaseIterable,Identifiable,Codable {
    case chat="Chat",parallel="Parallel",loop="Loop",swarm="Swarm",graph="Graph",interactive="Interactive CLI",shell="Terminal"
    var id:String{rawValue}
    var icon:String{
        switch self{
        case .chat:return "bubble.left"
        case .parallel:return "square.split.2x2"
        case .loop:return "arrow.triangle.2.circlepath"
        case .swarm:return "circle.hexagongrid"
        case .graph:return "point.3.connected.trianglepath.dotted"
        case .interactive:return "terminal"
        case .shell:return "chevron.left.forwardslash.chevron.right"
        }
    }
    var title:String{
        switch self{
        case .chat:return "Ask about the code"
        case .parallel:return "Run independent tasks"
        case .loop:return "Implement and test"
        case .swarm:return "Review one goal from three angles"
        case .graph:return "Connect dependent tasks"
        case .interactive:return "Work in the provider’s terminal"
        case .shell:return "Open a local shell"
        }
    }
    var detail:String{
        switch self{
        case .chat:return "Start with a read-only question. You can ask for edits in a follow-up."
        case .parallel:return "Give each task its own session and branch. They start together."
        case .loop:return "Implement each task, run tests, retry failures once and check the combined result."
        case .swarm:return "Three read-only agents review the same goal. A fourth compares their findings and writes one recommendation."
        case .graph:return "Plan a feature with verified code handoffs, or connect read-only research steps."
        case .interactive:return "Use the installed app’s own prompt, permissions and history in the terminal."
        case .shell:return "Start a shell on a fresh branch. No AI request."
        }
    }
    var allowsFiles:Bool{self != .shell && self != .interactive}
}

struct Step {
    var prompt:String
    var needs:[Int]=[]
    var edit=false
    var role:String?
    static func swarm(_ goal:String)->[Step]{
        let roles=[("Implementation","Trace the relevant code. Recommend a minimal implementation and name files."),
                   ("Risks","Check edge cases and regression risks. Give evidence from the code."),
                   ("Validation","Design acceptance tests and a concrete verification plan.")]
        return roles.map{Step(prompt:$0.1+"\nGoal: "+goal,role:$0.0)}+[Step(prompt:"Reconcile the three reports. Note disagreements and uncertainties. Give one actionable plan for the goal.\nGoal: "+goal,needs:[0,1,2],role:"Recommendation")]
    }
    static func valid(_ steps:[Step])->Bool{
        (1...5).contains(steps.count) && steps.enumerated().allSatisfy{i,s in
            !s.prompt.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.prompt.utf8.count<=4400 && s.needs.allSatisfy{$0>=0 && $0<i}
        }
    }
}
extension Hub{
    func orchestrate(_ tasks:[Session],steps:[Step],attachments:[Attachment],simulate:Bool=false,failAt:Int?=nil)async{
        guard tasks.count==steps.count,Step.valid(steps),!simulate || testing else{return}
        loopGroup=tasks.first?.saved.group
        stopping=false;chatVisible=true
        var todo=Set(tasks.indices),running=Set<Int>(),failed=Set<Int>(),done=Set<Int>()
        for i in tasks.indices{
            let task=tasks[i]
            task.saved.upstream=steps[i].needs.map{tasks[$0].id}
            label(task,steps[i].needs.isEmpty ? "Ready":"Waiting")
        }
        defer{
            loopGroup=nil
            if stopping{phase="Stopped · Review partial work"}
            else if !failed.isEmpty{phase="Review failed or blocked steps"}
            else{phase="Ready for your review"}
            sync()
        }
        while !todo.isEmpty || !running.isEmpty{
            if stopping{
                for i in todo{label(tasks[i],"Stopped")}
                todo.removeAll()
                for i in running{
                    let s=tasks[i]
                    s.cancelled=true
                    if let p=s.turnProcess,p.isRunning{p.terminate()}
                }
            }
            for i in running.sorted() where !tasks[i].speaking{
                let task=tasks[i]
                running.remove(i)
                if stopping{label(task,"Stopped");continue}
                if !task.proposals.isEmpty || task.messages.last?.reply==nil || task.messages.last?.issue != nil{
                    failed.insert(i);label(task,"Failed")
                }else{done.insert(i);label(task,"Complete")}
            }
            for i in todo.sorted(){
                let step=steps[i],task=tasks[i]
                if !failed.isDisjoint(with:step.needs){
                    todo.remove(i);failed.insert(i);label(task,"Blocked");continue
                }
                guard done.isSuperset(of:step.needs) else{continue}
                todo.remove(i)
                if simulate && i==failAt{failed.insert(i);label(task,"Failed");continue}
                let reports=step.needs.map{j in
                    ["step":String(j+1),"task":tasks[j].saved.info.title,"reply":String((tasks[j].messages.last?.reply ?? "").prefix(5000))]
                }
                let context=reports.isEmpty ? "" : String(decoding:(try? JSONEncoder().encode(reports)) ?? Data(),as:UTF8.self)
                if simulate{fixtureContexts[task.id]=context}
                task.question=step.prompt;task.allowEdits=step.edit;task.attachments=attachments
                send(task,simulate:simulate,orchestrated:true,upstream:context)
                if task.speaking{running.insert(i);label(task,"Running")}
                else{failed.insert(i);label(task,"Failed")}
            }
            if !stopping{phase="\(done.count) of \(tasks.count) complete · \(running.count) running · \(todo.count) waiting"}
            if !running.isEmpty{try? await Task.sleep(nanoseconds:180_000_000)}
        }
        if !stopping,failed.isEmpty,tasks.first?.saved.flow == .swarm,let last=tasks.last{open(last)}
    }
}
