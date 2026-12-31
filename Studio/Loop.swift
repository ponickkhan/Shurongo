import AppKit
import SwiftUI

let practiceTasks=["Sales tax","Discount cap","Delivery fee","Refund fee","Reward points"]

extension Hub {
    var batch:[Session]{
        let key=loopGroup ?? active?.saved.group
        return tabs.filter{$0.saved.group==key}
    }
    func stopLoop(){
        stopping=true
        for s in batch where s.speaking || s.planning{s.cancelRequest()}
        for worker in workers.values where worker.isRunning{worker.terminate()}
        phase="Stopping after the current check"
    }
    func label(_ task:Session,_ message:String){
        task.saved.stage=message
        task.record(message,"")
        sync()
    }
    func automate(_ tasks:[Session],client:String,attachments:[Attachment])async{
        loopGroup=tasks.first?.saved.group
        stopping=false
        defer{
            for task in tasks{
                if stopping{label(task,"Stopped")}
                task.activity=true
                if let path=task.changed.first, !task.dirty{task.tree=false;task.select(path)}
            }
            if stopping{phase="Stopped · Review partial changes"}
            focus=tasks.first?.id ?? focus
            loopGroup=nil
            workers.removeAll()
            sync()
        }
        if client != "Practice"{
            for task in tasks{
                task.mode = .autopilot;task.saved.chatProvider=client;task.question=task.saved.brief ?? "";task.attachments=attachments
                send(task,simulate:testing);label(task,task.speaking ? "Working":"Stopped")
            }
            while tasks.contains(where:{$0.speaking}){
                if stopping{for t in tasks{t.cancelled=true;if t.turnProcess?.isRunning==true{t.turnProcess?.terminate()}}}
                try? await Task.sleep(nanoseconds:150_000_000)
            }
            guard !stopping,tasks.allSatisfy({$0.messages.last?.reply != nil && $0.proposals.isEmpty}) else{phase="Check your task replies";return}
            validate();while checking{try? await Task.sleep(nanoseconds:150_000_000)}
            phase=outcome?.ok==true ? "Ready for review":"Check results"
            return
        }
        var pending=tasks
        for pass in 1...2 {
            var launched=[Session]()
            var failed=false
            phase=pass==1 ? "Working on \(pending.count) tasks":"Retrying \(pending.count) failed tasks"
            let previous=outcome
            for task in pending{
                if stopping{return}
                let feedback=pass==1 ? "":String((previous?.checks[task.id]?.log ?? "").suffix(1600))
                task.checkpoint(pass==1 ? "Before loop":"Before retry",automatic:true)
                let proc=Process()
                proc.currentDirectoryURL=task.dir
                proc.standardInput=FileHandle.nullDevice
                proc.standardOutput=FileHandle.nullDevice
                proc.standardError=FileHandle.nullDevice
                proc.environment=["HOME":home,"PATH":home+"/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin","USER":NSUserName(),"LANG":"en_US.UTF-8","TMPDIR":NSTemporaryDirectory(),"SHELL":"/bin/zsh"]
                do{
                    proc.executableURL=URL(fileURLWithPath:tools.runtime)
                    proc.arguments=["practice",String(tasks.firstIndex(of:task)!),String(pass),feedback]
                    try proc.run();workers[task.id]=proc
                    label(task,pass==1 ? "Working":"Retrying")
                    launched.append(task)
                }catch{
                    label(task,"Launch error");failed=true
                }
            }
            sync()
            let deadline=Date().addingTimeInterval(600)
            while launched.contains(where:{workers[$0.id]?.isRunning==true}){
                if Date()>deadline && !stopping{stopLoop()}
                try? await Task.sleep(nanoseconds:200_000_000)
            }
            if stopping{return}
            for task in launched{
                task.update(readFiles(task.dir))
                guard workers[task.id]?.terminationStatus==0,!task.changed.isEmpty else{
                    failed=true;label(task,task.changed.isEmpty ? "No edits":"CLI failed");continue
                }
                label(task,"Checking")
            }
            workers.removeAll()
            if failed{phase="Needs attention · Review tasks before checking";return}
            phase="Testing tasks and combined changes"
            validate()
            while checking{try? await Task.sleep(nanoseconds:150_000_000)}
            guard !stopping,let result=outcome else{phase="Run checks again";return}
            pending=[]
            for task in tasks {
                guard let check=result.checks[task.id] else{continue}
                if !check.ok{
                    task.record("Test failure",String(check.log.suffix(300)))
                    label(task,"Test failed")
                    if !check.log.hasPrefix("Blocked by") && !check.log.hasPrefix("Conflicts with"){pending.append(task)}
                }else{label(task,task.saved.activity.contains(where:{$0.action=="Retrying"}) ? "2 attempts":"1 attempt")}
            }
            if result.ok{phase="Ready for your review";return}
            if pending.isEmpty || pass==2{phase="Needs your decision · Review failed checks";return}
        }
    }
}
