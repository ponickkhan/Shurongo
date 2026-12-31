import Foundation
import AppKit
import SwiftUI

struct Overlap:Hashable {
    var path,other,kind:String
}
func overlap(_ base:String?,_ left:String?,_ right:String?)->String {
    if left==right {return "Same change"}
    guard let text=base,let a=left,let b=right else{return "Overlapping edits"}
    func touched(_ src:String)->Set<Int>{
        var result=Set<Int>(), n=0
        for row in lines(text,src) {
            if row.sign=="+" { result.insert(n*2) }
            if row.sign=="−" { result.formUnion([n*2,n*2+1,n*2+2]) }
            if row.old != nil {n+=1}
        }
        return result
    }
    return touched(a).isDisjoint(with:touched(b)) ? "Separate lines":"Overlapping edits"
}
struct Scan {
    var content:[String:String];var head:String;var branch:String
    init(_ url:URL){
        content=readFiles(url)
        let text=(try? String(contentsOf:url.appendingPathComponent(".git"),encoding:.utf8)) ?? ""
        head="";branch="Unknown"
        guard text.hasPrefix("gitdir: ") else{return}
        let d=URL(fileURLWithPath:String(text.dropFirst(8)).trimmingCharacters(in:.whitespacesAndNewlines)).resolvingSymlinksInPath()
        let parent=url.deletingLastPathComponent()
        let git=parent.appendingPathComponent(parent.standardizedFileURL.path==root.standardizedFileURL.path ? "Parcel/.git":"Repository/.git").resolvingSymlinksInPath()
        guard d.path.hasPrefix(git.path+"/worktrees/") else{return}
        func read(_ url:URL)->String {
            guard url.resolvingSymlinksInPath().path.hasPrefix(git.path+"/"),let size=try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,size < 4096 else{return ""}
            return ((try? String(contentsOf:url,encoding:.utf8)) ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let ref=read(d.appendingPathComponent("HEAD"))
        if ref.hasPrefix("ref: refs/heads/") {
            branch=String(ref.dropFirst(16))
            head=read(git.appendingPathComponent(String(ref.dropFirst(5))))
            if head.isEmpty,let bytes=try? run(tools.git,["rev-parse","HEAD"],url){head=String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)}
        }else{branch="Detached";head=ref}
    }
}
@MainActor final class Hub:ObservableObject {
    let project:StudioProject?
    let local:URL?
    var direct:Bool{local != nil}
    var workspaceID:String{local.map{"folder:"+$0.path} ?? project?.id ?? "sample"}
    init(_ project:StudioProject?=nil,local:URL?=nil){self.project=project;self.local=local}
    @Published var projectsOpen=false
    var pendingSelection:String?
    var chooseProject:((String)->Void)?
    var openFolders:()->[URL] = { [] }
    @Published var settings=Settings()
    @Published var catalogs=[String:[Choice]]()
    @Published var gitOpen=false
    @Published var permissionsOpen=false
    @Published var missingTools=false
    @Published var reviewing=false
    @Published var rehearsing=false
    @Published var books=[String:ReviewBook]()
    @Published var reviewPage=0
    @Published var tabs=[Session]()
    @Published var focus=""
    @Published var error=""
    @Published var creating=false
    @Published var checking=false
    @Published var outcome:Outcome?
    var lastInput=Data()
    @Published var loopGroup:String?
    @Published var phase=""
    @Published var stopping=false
    var workers=[String:Process]()
    @Published var inBatch=false
    @Published var visibleTerminal=true
    @Published var expandedTerminal=false
    @Published var accounts=[String:ProviderStatus]()
    @Published var planningSession:Session?
    var planSeed:FeaturePlan?
    var planProvider="Codex"
    var planRetry=false
    @Published var planOpen=false
    var fixtureContexts=[String:String]()
    @Published var setupFlow:Flow = .chat
    var testingAccount:ProviderStatus = .ready
    @Published var chatVisible=true
    @Published var sessionList=false
    @Published var organizing:Session?
    var chatting:Bool{tabs.contains{$0.speaking}}
    @Published var showRail=true
    @Published var inspecting=false
    @Published var scores=[String:[Overlap]]()
    @Published var claims=[String:String]()
    func refreshClaims(){
        let url=folder.appendingPathComponent("claims"+(batch.first?.saved.group.map{"."+$0} ?? "")+".json")
        guard let data=try? Data(contentsOf:url),let current=try? JSONDecoder().decode([String:String].self,from:data) else{if !claims.isEmpty{claims=[:]};return}
        if claims != current{claims=current}
    }
    var pathTimer:Timer?
    var scanning=false
    var tick=0
    var baseline=[String:String]()
    var active:Session?{tabs.first{$0.id==focus}}
    var shown:[Session]{tabs.filter{$0.saved.pinned && !$0.saved.archived}+tabs.filter{!$0.saved.pinned && !$0.saved.archived}}
    func start() {
        guard tabs.isEmpty else{return}
        if let local{startFolder(local);return}
        do{
            let data:Workspace
            if files.fileExists(atPath:workspaceFile.path){
                data=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:workspaceFile))
            }else if let project{
                try project.check(project.initial)
                baseline=readFiles(project.folder.appendingPathComponent("Repository"))
                var first=Saved(info:project.initial,selected:firstDocument)
                first.mode = .ask
                data=Workspace(focus:first.info.id,sessions:[first],baseline:baseline)
            }else{
                let ids=try JSONDecoder().decode([Descriptor].self,from:fixture())
                baseline=readFiles(root.appendingPathComponent("Parcel"))
                let paths=["src/checkout.py","src/queue.py","src/shipping.py","src/receipt.py","tests/test_export.py"]
                data=Workspace(focus:ids[0].id,sessions:zip(ids,paths).map{Saved(info:$0.0,selected:$0.1,after:$0.0.id=="receipt" ? "checkout":nil)},baseline:baseline)
            }
            if let project{for task in data.sessions{try project.check(task.info)}}
            books=data.books ?? [:];settings=data.settings ?? Settings()
            baseline=data.baseline
            focus=data.focus
            for var s in data.sessions{
                if let last=s.messages?.last,last.reply==nil && last.issue==nil{
                    var thread=s.messages ?? [];thread[thread.count-1].issue="Interrupted";s.messages=thread
                }
                if ["Working","Checking","Retrying","Running","Ready","Waiting","Verifying","Preparing","Reviewing"].contains(s.stage ?? ""){s.stage="Interrupted"}
                attach(s)
            }
            if active==nil {focus=shown.first?.id ?? ""}
            sync()
            if let a=active,a.client=="Terminal" { a.start("Terminal") }
            pathTimer=Timer.scheduledTimer(withTimeInterval:1.25,repeats:true){ [weak self] _ in
                Task{@MainActor in self?.poll()}
            }
        }catch{self.error=error.localizedDescription}
    }
    func attach(_ saved:Saved) {
        let s=Session(saved,baseline,folder)
        let scan=Scan(s.dir);s.currentBranch=scan.branch;s.head=scan.head
        _ = s.work
        s.onChange={ [weak self,weak s] in
            guard let self else{return}
            if let s,self.batch.contains(where:{$0 === s}),self.outcome != nil,s.inventory.status.keys.contains(where:{s.live[$0]==nil && s.base[$0]==nil}) && !s.scopeMatches{
                self.book.invalidated=true;self.book.accepted=nil;self.outcome=nil
            }
            self.sync()
        }
        tabs.append(s)
    }
    func poll(){
        if direct{pollFolder();return}
        guard !scanning else{return}
        scanning=true
        let selected=focus
        let locations=tabs.map{($0.id,$0.dir,$0.generation)}
        Task {
            let scans=await Task.detached(priority:.utility){locations.map{($0.0,Scan($0.1),$0.2,$0.0==selected ? Inventory($0.1):nil)}}.value
            scanning=false
            refreshClaims()
            tick+=1
            for (id,snapshot,version,inventory) in scans {
                guard let s=tabs.first(where:{$0.id==id}),s.generation==version else{continue}
                if let inventory,s.inventory != inventory{
                    s.inventory=inventory
                    if batch.contains(where:{$0 === s}) && (outcome != nil || book.accepted != nil) && !s.scopeMatches{
                        book.invalidated=true;book.accepted=nil;outcome=nil;sync()
                    }
                }
                s.update(snapshot.content)
                if s.currentBranch != snapshot.branch || s.head != snapshot.head {
                    s.currentBranch=snapshot.branch;s.head=snapshot.head;s.log=history(s.dir)
                    s.record("Git head moved","");sync()
                }
            }
            if tick%3==0 {writeReport()}
        }
    }
    func sync(){
        if direct{rememberFolder();return}
        refreshClaims()
        var map=[String:[Overlap]]()
        for task in tabs {
            var conflicts=[Overlap]()
            let paths=Set(task.authored)
            for other in tabs where other.id != task.id && task.saved.group==other.saved.group {
                for path in other.authored where paths.contains(path) {
                    conflicts.append(Overlap(path:path,other:other.id,kind:overlap(baseline[path],task.live[path],other.live[path])))
                }
            }
            map[task.id]=conflicts
        }
        if scores != map {scores=map}
        if outcome != nil && input() != lastInput {outcome=nil;if loopGroup==nil{phase=""}}
        if outcome==nil && !checking && book.invalidated != true,let evidence=book.history.first,evidence.revision==revision{
            lastInput=input();outcome=evidence.output
        }
        objectWillChange.send()
        do{
            let saved=Workspace(focus:focus,sessions:tabs.map{$0.persistedWorkspace},baseline:baseline,books:books,settings:settings)
            try JSONEncoder().encode(saved).write(to:workspaceFile,options:.atomic)
            writeReport()
        }catch{self.error=error.localizedDescription}
    }
    func writeReport() {
        guard !direct else{return}
        let values:[[String:Any]]=tabs.map{s in
            ["parents":s.saved.upstream ?? s.saved.after.map{[$0]} ?? [],"run":s.saved.group ?? "","folder":s.id,"branch":s.currentBranch,"task":s.saved.info.title,"after":s.saved.after ?? "","launched":s.online || workers[s.id]?.isRunning==true ? s.client:"idle","changed":s.changed,"needs_review":s.unseen,"shared_files":(scores[s.id] ?? []).map{["path":$0.path,"other":$0.other,"risk":$0.kind]}]
        }
        do{try JSONSerialization.data(withJSONObject:values,options:[.sortedKeys]).write(to:folder.appendingPathComponent("tasks.json"),options:.atomic)}
        catch{self.error="Tasks status could not be written."}
    }
    func open(_ s:Session) {
        if s.saved.group != active?.saved.group && loopGroup==nil{phase=""}
        if s.saved.archived{s.saved.archived=false}
        if s.unread{s.unread=false}
        if focus != s.id{focus=s.id}
        if s.terminal==nil && s.client=="Terminal" && visibleTerminal{s.start("Terminal")}
        sync()
    }
    func move(_ s:Session,by offset:Int) {
        let slots=tabs.indices.filter{!tabs[$0].saved.archived && tabs[$0].saved.pinned==s.saved.pinned}
        guard let from=slots.firstIndex(where:{tabs[$0] === s}) else{return}
        let target=min(max(0,from+offset),slots.count-1)
        guard target != from else{return}
        var group=slots.map{tabs[$0]}
        group.remove(at:from);group.insert(s,at:target)
        var ordered=tabs
        for (slot,tab) in zip(slots,group){ordered[slot]=tab}
        tabs=ordered;sync()
    }
    func archive(_ s:Session){
        guard !s.saved.pinned else{return}
        guard !s.dirty,shown.count>1 else{error="Save your draft and keep at least one task open.";return}
        guard !s.speaking else{error="Finish the request before archiving.";return}
        s.links.forEach{$0.stop()};s.links=[];s.unpinWindow()
        s.saved.archived=true
        if focus==s.id,let next=shown.first{open(next)}
        sync()
    }
    func confirmExit()->Bool {
        if testing{return true}
        if checking || inBatch || chatting || rehearsing{error="Please wait for the current operation to finish.";return false}
        if tabs.contains(where:{$0.dirty}){error="Save or discard your draft before quitting.";return false}
        let live=tabs.filter{$0.online}
        if !live.isEmpty {
            let q=NSAlert();q.messageText="End \(live.count) live session(s)?"
            q.informativeText="Task folders and review history will remain. Running terminals and agents will stop."
            q.addButton(withTitle:"Keep working");q.addButton(withTitle:"Quit")
            guard q.runModal() == .alertSecondButtonReturn else{return false}
        }
        tabs.forEach{$0.stopShells()};return true
    }
}

struct InputWork:Codable{var id:String;var after:String?;var files:[String:String];var parents:[String]?;var inherited:[String:String]?}
struct Integration:Codable{var base:[String:String];var tasks:[InputWork];var assemble:Bool?}
// Preserve the aggregate count for older history, but never label files as tests.
struct CheckScope:Codable {
    let staticFiles,webTestFiles,pythonTests:Int
    var staticOnly:Bool { staticFiles>0 && webTestFiles==0 && pythonTests==0 }
    var detail:String {
        var parts=[String]()
        if staticFiles>0 {parts.append("\(staticFiles) static "+(staticFiles==1 ? "file check":"file checks"))}
        if webTestFiles>0 {parts.append("\(webTestFiles) web test "+(webTestFiles==1 ? "file":"files"))}
        if pythonTests>0 {parts.append("\(pythonTests) Python "+(pythonTests==1 ? "test":"tests"))}
        if staticOnly {parts.append("No automated tests ran")}
        return parts.joined(separator:" · ")
    }
}
extension Outcome {
    var statusText:String {
        if !ok {return regression?.ok==false ? "Original checks failed":"Review failed checks"}
        if scope?.staticOnly==true {return "Static checks only"}
        if regression?.scope?.staticOnly==true {return "Original checks were static only"}
        return "Combined checks passed"
    }
    var limited:Bool {ok && (scope?.staticOnly==true || regression?.scope?.staticOnly==true)}
}
struct Check:Codable{var scope:CheckScope?;var ok:Bool;var log:String;var wave:Int?;var tests:Int?;var elapsed:Double?;var image:String?;var container:String?}
struct Outcome:Codable{var scope:CheckScope?;var checks:[String:Check];var ok:Bool;var pair:[String];var log:String;var regression:Check?;var tests:Int?;var elapsed:Double?;var container:String?;var image:String?}
extension Hub {
    func input()->Data {
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let tasks=batch.sorted{$0.id<$1.id}.map{$0.integrationWork}
        return (try? encoder.encode(Integration(base:baseline,tasks:tasks))) ?? Data()
    }
    func validate() {
        guard !checking && !chatting else{return}
        guard !batch.contains(where:{$0.dirty}) else {error="Save your edits before checking.";return}
        for s in tabs {s.update(readFiles(s.dir))}
        do{try checkScope()}catch{self.error=error.localizedDescription;return}
        let data=input()
        let key=runKey
        let target=active
        target?.record("Started isolated checks",String(revision.prefix(9)))
        book.accepted=nil;book.invalidated=true
        let path="integration"
        if loopGroup==nil{phase=""}
        checking=true;outcome=nil
        Task {
            defer {checking=false;sync()}
            do{
                let result=try await Task.detached(priority:.userInitiated){
                    let url=try temporaryInput(data)
                    defer{try? files.removeItem(at:url)}
                    return try JSONDecoder().decode(Outcome.self,from:run(tools.runtime,[path,url.path]))
                }.value
                for s in tabs{s.update(readFiles(s.dir))}
                guard data==input() else{throw Issue.message("The project changed during testing. Run again for fresh results.")}
                guard key==runKey else{throw Issue.message("Select the previous run to retry.")}
                try checkScope()
                guard data==input() else{throw Issue.message("Files changed while checks ran.")}
                lastInput=data;outcome=result
                let evidence=Evidence(revision:revision,output:result)
                var saved=book; saved.invalidated=false;saved.history=Array(([evidence]+saved.history).prefix(12));book=saved
                target?.record(result.statusText,String(revision.prefix(9)))
                if result.ok{
                    for task in batch{task.checkpoint(result.statusText,automatic:true)}
                }
            }catch{target?.record("Checks stopped","No current proof");self.error="Combined check stopped. Check your worktree contents and dependencies. "+error.localizedDescription}
        }
    }
    func dispatch(_ briefs:[String],client:String,automatic:Bool=false,conversation:Bool=false,attachments:[Attachment]=[],flow:Flow?=nil,steps:[Step]=[],chatMode:ChatMode = .agent){
        if flow == .swarm || flow == .graph || flow == .parallel{guard Step.valid(steps),steps.count==briefs.count else{return}}
        guard connected(client), !inBatch && !checking && !chatting && (1...5).contains(briefs.count) else{return}
        inBatch=true
        Task {
            defer {inBatch=false}
            do{
                var targets=[Session]()
                let group=UUID().uuidString
                for (i,brief) in briefs.enumerated(){
                    let short=SessionTitle.from(brief)
                    let source=project
                    let desc=try await Task.detached{
                        if let source{return try source.newTask(short)}
                        return try JSONDecoder().decode(Descriptor.self,from:fixture(short))
                    }.value
                    var task=Saved(info:desc,selected:project==nil ? "README.md":firstDocument)
                    task.info.client=client;task.brief=brief;task.group=group
                    task.flow=flow
                    if agentNames.contains(client){
                        task.choices=[client:settings.defaults[client] ?? Selection()]
                        task.mode=conversation ? chatMode:automatic ? .autopilot:.ask
                    }
                    if steps.indices.contains(i),let title=steps[i].role{task.info.title=title}
                    if agentNames.contains(client){task.chatProvider=client}
                    if conversation{task.info.client="Terminal"}
                    attach(task)
                    targets.append(tabs.last!)
                    sync()
                }
                guard let first=targets.first else{return}
                visibleTerminal=true;creating=false;focus=first.id
                phase=""
                if flow == .swarm || flow == .graph || flow == .parallel{
                    for target in targets{target.activity=true}
                    await orchestrate(targets,steps:steps,attachments:attachments,simulate:testing)
                    return
                }
                if conversation{
                    chatVisible=true
                    if first.client=="Terminal",first.terminal==nil{first.start("Terminal")}
                    inBatch=false
                    for s in targets{
                        s.tree=true;s.question=s.saved.brief ?? "";s.attachments=attachments
                        send(s,simulate:testing)
                    }
                    return
                }
                if automatic{
                    for s in targets{s.activity=true}
                    sync()
                    try? await Task.sleep(nanoseconds:380_000_000)
                    chatVisible=true
                    await automate(targets,client:client,attachments:attachments)
                    return
                }
                for s in targets{
                    s.tree=true
                    let instructions="You are assigned "+s.currentBranch+" in the Parcel sample. Run ./task-status before editing and again before finishing. Other tasks may be working concurrently. Before writing use ./task-status claim path... with all intended relative paths. If refused or scopes overlap, stop and ask. Use ./task-status release when finished. Work only in this directory, do not push or merge. Task: "+(s.saved.brief ?? "")
                    s.start(client,brief:project==nil ? instructions:"Work only in this local task copy. Do not push or merge. Task: "+(s.saved.brief ?? ""))
                }
                sync()
            }catch{self.error=error.localizedDescription}
        }
    }
}
