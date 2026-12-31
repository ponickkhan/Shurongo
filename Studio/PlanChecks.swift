import AppKit
import Foundation

@MainActor func planChecks(_ hub:Hub,_ s:Session,_ window:NSWindow,_ phase:String,_ capture:(NSWindow,String)async throws->Void)async throws{
    func expect(_ value:Bool,_ text:String)throws{
        if !value{throw Issue.message("FAIL "+text+" · "+hub.phase+" · "+hub.error)}
        print("PASS "+text);fflush(stdout)
    }
    guard testing,hub.project?.sha=="841634ed2a0da5d5ac2d867db533da8131266cb2",try s.checkedCopy()==hub.baseline else{throw Issue.message("Test requires a clean public Colorama copy.")}
    defer{hub.pathTimer?.invalidate();hub.tabs.forEach{$0.stopShells()}}
    let live=phase=="live"
    if !live{
        let file="README-hacking.md"
        let actions=FileActions(s:s,hub:hub)
        actions.open(file)
        try expect(!s.editing && s.file==file && s.live[file] != nil && FilePreview.readable(file),"Markdown file opens in reading mode")
        let url=try actions.verifiedDocument(file)
        try expect(url.path==s.dir.appendingPathComponent(file).path && NSWorkspace.shared.urlForApplication(toOpen:url) != nil,"System default available for Markdown")
        try expect((try? actions.verifiedDocument("../README.md"))==nil,"outside Open With paths rejected")
        if ProcessInfo.processInfo.environment["STUDIO_RECEIVER_TEST"]=="1"{
            guard let receiver=ProcessInfo.processInfo.environment["STUDIO_RECEIVER_PATH"] else{throw Issue.message("Missing test application.")}
            let helper=URL(fileURLWithPath:receiver)
            let receipt=helper.deletingLastPathComponent().appendingPathComponent("viewer-receipt.txt")
            actions.openExternal(file,with:helper)
            for _ in 0..<90{
                if (try? String(contentsOf:receipt,encoding:.utf8))==url.resolvingSymlinksInPath().path{break}
                try await Task.sleep(nanoseconds:100_000_000)
            }
            try expect((try? String(contentsOf:receipt,encoding:.utf8))==url.resolvingSymlinksInPath().path,"native external application received the correct task file")
        }
        try await Task.sleep(nanoseconds:480_000_000);try await capture(window,"ReadMode")
        s.openFile(file,mode:.source);try await Task.sleep(nanoseconds:350_000_000);try await capture(window,"SourceMode");s.openFile(file,mode:.reading)
        hub.beginPlan(FeaturePlan(tasks:sampleSteps))
        try await Task.sleep(nanoseconds:900_000_000)
        if let sheet=window.attachedSheet{try await capture(sheet,"Planner")}
        hub.planOpen=false;try await Task.sleep(nanoseconds:420_000_000)
    }
    let goal=exampleFeature+" Exactly three steps in order. Task 1 only creates colorama/move_x.py exporting move_x(steps), returning the ANSI cursor right sequence for a positive integer. Task 2 independently only creates colorama/move_y.py exporting move_y(steps), returning the ANSI cursor down sequence. Task 3 depends on 1 and 2 and only creates colorama/tests/movement_test.py with Python unittest tests importing both helpers. Read colorama/ansi.py as reference. No other changes."
    let map=try await mapProject(hub.baseline,goal)
    try expect(map.entries["colorama/ansi.py"]?.kind=="AST","Python AST map from pinned project")
    var plan=FeaturePlan(tasks:sampleSteps)
    var collide=sampleSteps;collide[1].files=collide[0].files
    let sequenced=try FeaturePlan(tasks:Array(collide.prefix(2))).checked(hub.baseline)
    try expect(sequenced.tasks[1].needs==[1],"shared file automatically reserves a later step")
    if live{
        for (path,value) in hub.baseline{
            guard try run(tools.git,["show",s.head+":"+path],s.dir)==Data(value.utf8) else{throw Issue.message("Nonpublic input")}
        }
        for name in agentNames{
            guard await Task.detached(operation:{providerStatus(name)}).value == .ready else{throw Issue.message(name+" is unavailable.")}
            hub.accounts[name] = .ready
        }
        print("Starting live planner with public index");fflush(stdout)
        plan=try await hub.makePlan(goal,"Codex",map)
        print(try jsonText(plan));fflush(stdout)
        try expect(plan.tasks.map(\.files)==sampleSteps.map(\.files) && plan.tasks.map(\.needs)==[[],[],[1,2]],"live plan stayed inside allowed files and dependencies")
    }
    let code=["def move_x(steps):\n    return f'\\033[{steps}C'\n","def move_y(steps):\n    return f'\\033[{steps}B'\n","import unittest\nfrom colorama.move_x import move_x\nfrom colorama.move_y import move_y\nclass TestMove(unittest.TestCase):\n    def test_move(self):\n        self.assertEqual(move_x(2)+move_y(1),'\\033[2C\\033[1B')\n"]
    var calls=[Int](),observed=false,concurrent=false
    let sample:WorkerFixture={step,context,_ in
        calls.append(step.id)
        if step.id==3{observed=context["colorama/move_x.py"]==code[0] && context["colorama/move_y.py"]==code[1]}
        if step.id<3{
            try await Task.sleep(nanoseconds:400_000_000)
            if calls.contains(1) && calls.contains(2){concurrent=true}
        }
        return Answer(answer:"Prepared "+step.files[0],actions:[ActionRequest(op:"create",path:step.files[0],text:code[step.id-1])])
    }
    try await hub.runFeature(plan,goal:goal,provider:"Codex",reviewer:live ? "Claude Code":nil,fixture:live ? nil:sample)
    let tasks=hub.batch
    for t in tasks{print("Step",t.saved.stage ?? "",(t.saved.unit?.report ?? "").prefix(245));fflush(stdout)}
    try expect(tasks.count==3 && tasks.allSatisfy{$0.saved.stage=="Verified"},"three verified branches")
    try expect(tasks[2].live["colorama/move_x.py"]==tasks[0].live["colorama/move_x.py"] && tasks[2].live["colorama/move_y.py"]==tasks[1].live["colorama/move_y.py"] && tasks[2].live["colorama/tests/movement_test.py"] != nil,"real downstream worktree includes both parents and integration tests")
    try expect(hub.evidenceCurrent && (hub.outcome?.tests ?? 0)>52 && hub.outcome?.checks[tasks[2].id]?.wave==2,"multi-parent verification runs in order and combined and original suites pass")
    if live{
        try expect(tasks[2].saved.unit?.reviewID==hub.revision,"independent Claude review bound to exact revision")
        print("Independent review:",(tasks[2].saved.unit?.review ?? "").prefix(1100));fflush(stdout)
    }else{
        try expect(observed && concurrent,"workers overlap and child model receives both files")
        do{try hub.checkWorkerScope(Answer(answer:"",actions:[ActionRequest(op:"edit",path:"README.rst",text:"x")]),sampleSteps[0],hub.baseline);throw Issue.message("unexpected allow")}catch{try expect(error.localizedDescription.contains("outside"),"out-of-scope action rejected")}
    }
    hub.inspecting=true;try await Task.sleep(nanoseconds:700_000_000)
    if let sheet=window.attachedSheet{try await capture(sheet,"CoordinatedTasks")}
    hub.inspecting=false;try await Task.sleep(nanoseconds:400_000_000)
    try expect(try s.checkedCopy()==hub.baseline,"source workspace still clean")
    if !live{
        try hub.decide(true,confirming:hub.revision)
        try await hub.combineApproved()
        try expect(hub.active?.live["colorama/tests/movement_test.py"] != nil && hub.active?.changed.count==3,"approval creates separate integration branch")
        var next=plan;next.tasks[2].criteria+=" Check reverse order."
        calls=[]
        try await hub.runFeature(next,goal:goal,provider:"Codex",reviewer:nil,previous:tasks,fixture:sample)
        try expect(calls==[3] && hub.batch[0].saved.unit?.reused==true && hub.evidenceCurrent,"selective rerun calls only the changed task")
        let fail:WorkerFixture={step,_,attempt in
            if step.id==1{return Answer(answer:"bad",actions:[ActionRequest(op:attempt==1 ? "create":"edit",path:step.files[0],text:"def invalid = \(attempt)\n")])}
            return try await sample(step,[:],attempt)
        }
        var failure=plan
        failure.tasks[0].files=["colorama/tests/broken_test.py"]
        failure.tasks[2].reads=[]
        try await hub.runFeature(failure,goal:goal,provider:"Codex",reviewer:nil,fixture:fail)
        try expect(hub.batch.map{$0.saved.stage}==["Failed","Verified","Blocked"] && hub.batch[0].saved.unit?.attempts==2 && hub.batch[2].messages.isEmpty,"one retry, isolated failure, no dependent invocation")
    }
}
