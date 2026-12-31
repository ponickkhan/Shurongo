import Foundation
import AppKit
@MainActor func productChecks(_ hub:Hub,_ s:Session,_ window:NSWindow,_ capture:(NSWindow,String)async throws->Void)async throws{
    func check(_ value:Bool,_ message:String)throws{
        if !value{throw Issue.message("FAIL "+message)}
        print("PASS "+message);fflush(stdout)
    }
    func wait(_ n:UInt64=550)async{try? await Task.sleep(nanoseconds:n*1_000_000)}
    let beforeSettings=hub.settings,provider=s.saved.chatProvider,name=s.file,original=s.live
    let path="src/checkout.py",base=original[path]!
    let updated="# Calculate the order total.\n"+base+"\n# All amounts are in cents.\n"
    let request=ActionRequest(op:"edit",path:path,text:updated)
    func denied(_ op:ActionRequest,_ mode:ChatMode)async throws{
        var blocked=false
        do{_=try await hub.process([op],mode:mode,s:s,base:s.live)}catch{blocked=true}
        try check(blocked,"\(mode.rawValue) denies "+op.op)
    }
    s.saved.chatProvider="Codex";s.mode = .agent
    hub.catalogs["Codex"]=[Choice(id:"demo",label:"GPT-6.3-Astra",levels:["low","medium","high"])]
    s.saved.choices=["Codex":Selection(model:"demo",effort:"high")]
    let firstID=UUID().uuidString,secondID=UUID().uuidString
    s.saveThread(firstID,"Codex");s.saveThread(secondID,"Claude Code")
    hub.sync()
    let saved=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:stateFile))
    let item=saved.sessions.first{$0.info.id==s.id}
    try check(item?.threads?["Codex"]==firstID && item?.threads?["Claude Code"]==secondID && item?.choices?["Codex"]?.effort=="high" && item?.mode == .agent,"distinct provider threads, effort and mode saved on this task")
    s.saved.threads=nil
    await wait();try await capture(window,"Studio")
    try await denied(request,.ask)
    hub.settings.rules[Capability.edit.rawValue] = .block
    try await denied(request,.agent)
    hub.settings.rules[Capability.edit.rawValue] = .ask
    _=try await hub.process([request],mode:.agent,s:s,base:original)
    try check(s.proposals.count==1 && readFiles(s.dir)==original,"Agent respects Ask permission without writing")
    try hub.resolve(s.proposals[0],accept:false)
    hub.settings=beforeSettings
    s.mode = .assist
    _=try await hub.process([request],mode:.assist,s:s,base:original)
    guard let edit=s.proposal else{throw Issue.message("Missing Assist proposal")}
    try check(edit.pieces.filter(\.differs).count==2 && readFiles(s.dir)==original,"Assist isolates two sections")
    await wait();try await capture(window,"Assist")
    try hub.resolve(edit,part:0,accept:true)
    try check(s.live[path]=="# Calculate the order total.\n"+base && s.proposals.count==1,"accept only one section")
    try hub.resolve(s.proposals[0],accept:false)
    try check(s.proposals.isEmpty && !s.live[path]!.contains("All amounts are in cents."),"reject remaining section")
    _=try await hub.process([ActionRequest(op:"edit",path:path,text:base)],mode:.agent,s:s,base:s.live)
    try check(s.live==original,"Agent applies permitted edit without prompting")
    let newFile=ActionRequest(op:"create",path:"src/sample_review.py",text:"value = 42\n")
    _=try await hub.process([newFile],mode:.assist,s:s,base:original)
    try check(!files.fileExists(atPath:s.dir.appendingPathComponent(newFile.path!).path),"Assist holds new file outside working tree")
    try hub.resolve(s.proposals[0],accept:true)
    try check(s.live[newFile.path!]=="value = 42\n","approved file created")
    _=try await hub.process([ActionRequest(op:"delete",path:newFile.path)],mode:.agent,s:s,base:s.live)
    try check(s.proposals.first?.kind == .delete,"Agent pauses deletion")
    try hub.resolve(s.proposals[0],accept:false)
    try files.removeItem(at:s.dir.appendingPathComponent(newFile.path!));s.refreshFiles()
    _=try await hub.process([request],mode:.assist,s:s,base:original)
    try (base+"\n").write(to:s.dir.appendingPathComponent(path),atomically:true,encoding:.utf8)
    var stale=false
    do{try hub.resolve(s.proposals[0],accept:true)}catch{stale=true}
    try check(stale,"stale Assist proposal cannot overwrite a newer edit")
    try base.write(to:s.dir.appendingPathComponent(path),atomically:true,encoding:.utf8)
    try hub.resolve(s.proposals[0],accept:false);s.refreshFiles()
    try await denied(ActionRequest(op:"command",text:"echo should-not-run"),.ask)
    try await denied(ActionRequest(op:"push"),.autopilot)
    try await denied(ActionRequest(op:"create",path:"../outside.py",text:"x"),.agent)
    try await denied(ActionRequest(op:"create",path:"src/ignored.bin",text:"x"),.agent)
    hub.settings.rules[Capability.command.rawValue] = .allow
    let command=try await hub.process([ActionRequest(op:"command",text:"yes sample | head -c 300000; printf isolated-output; touch tmp-marker")],mode:.agent,s:s,base:s.live)
    try check(command.contains("isolated-output") && command.utf8.count < 3000 && !files.fileExists(atPath:s.dir.appendingPathComponent("tmp-marker").path),"tool command runs only in a temporary container")
    hub.settings=beforeSettings
    hub.permissionsOpen=true;await wait(650);try await capture(window,"Permissions")
    hub.permissionsOpen=false;await wait()
    let git=try await hub.git(s,GitRequest("status"))
    try check(git.groups.map(\.id)==["Changes","New files"],"native Git groups are distinct")
    s.mode = .agent;s.select(name);hub.gitOpen=true;await wait(1200)
    try await capture(window,"Git")
    hub.gitOpen=false;await wait()
    hub.settings.rules[Capability.read.rawValue] = .block
    var readDenied=false
    do{try hub.authorize(.read,.agent,s,"Read test")}catch{readDenied=true}
    try check(readDenied,"read permission denies provider snapshot")
    hub.settings=beforeSettings
    let stub=files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let script = #"""
    #!/usr/bin/python3
    import sys,json
    args=sys.argv
    assert args[args.index("--model")+1]=="demo" and args[args.index("--effort")+1]=="high"
    prompt=sys.stdin.read()
    thread="a91c47c2-89d5-4278-99e8-088dd7ea3da9"
    if "resume" in args:
        assert args[args.index("resume")+1]==thread and "Repair this test failure" in prompt
        actions=[dict(op="edit",path="src/pilot.py",text="value = 2\n")]
    else:
        actions=[dict(op="create",path="src/pilot.py",text="value = 1\n"),
                 dict(op="create",path="tests/test_pilot.py",text="import unittest\nfrom src.pilot import value\nclass Check(unittest.TestCase):\n def test_value(self):self.assertEqual(value,2)\n")]
    print(json.dumps({"type":"thread.started","thread_id":thread}))
    print(json.dumps({"type":"item.completed","item":{"type":"agent_message","text":json.dumps({"answer":"Sample change","actions":actions})}}))
    """#
    try script.write(to:stub,atomically:true,encoding:.utf8)
    try files.setAttributes([.posixPermissions:0o700],ofItemAtPath:stub.path)
    defer{try? files.removeItem(at:stub)}
    s.mode = .autopilot
    let output=try await hub.manage(s,name:"Codex",exe:stub.path,mode:.autopilot,question:"Add a number",attachments:[],upstream:"")
    try check(output.contains("Tests failed.") && output.contains("Task and original tests passed") && s.live["src/pilot.py"]=="value = 2\n","Autopilot forwards model and effort, resumes for one repair and passes original tests with scripted replies")
    let mockClaude = #"""
    #!/usr/bin/python3
    import sys,json
    args=sys.argv
    assert args[args.index("--tools")+1]=="" and "--strict-mcp-config" in args
    assert args[args.index("--model")+1]=="sonnet" and args[args.index("--effort")+1]=="low"
    prompt=json.load(sys.stdin)["message"]["content"][0]["text"]
    tid="a91c47c2-89d5-4278-99e8-088dd7ea3da8"
    assert ("--resume" in args)==("second question" in prompt)
    if "--resume" in args:assert args[args.index("--resume")+1]==tid
    print(json.dumps(dict(type="system",subtype="init",session_id=tid)))
    print(json.dumps(dict(type="stream_event",event=dict(delta=dict(type="text_delta",text="Answer")))))
    print(json.dumps(dict(type="result",session_id=tid,result="Second answer" if "--resume" in args else "First answer")))
    """#
    try mockClaude.write(to:stub,atomically:true,encoding:.utf8)
    try files.setAttributes([.posixPermissions:0o700],ofItemAtPath:stub.path)
    s.saved.choices?["Claude Code"]=Selection(model:"sonnet",effort:"low")
    let one=try await hub.manage(s,name:"Claude Code",exe:stub.path,mode:.ask,question:"first question",attachments:[],upstream:"")
    let two=try await hub.manage(s,name:"Claude Code",exe:stub.path,mode:.ask,question:"second question",attachments:[],upstream:"")
    try check(one=="First answer" && two=="Second answer" && s.thread("Claude Code") != s.thread("Codex"),"Claude uses its own model, effort and resume ID through the managed bridge with scripted replies")
    s.saved.threads=nil
    for path in ["src/pilot.py","tests/test_pilot.py"]{try files.removeItem(at:s.dir.appendingPathComponent(path))}
    s.refreshFiles()
    hub.settings.rules[Capability.stage.rawValue] = .allow
    _=try await hub.process([ActionRequest(op:"stage",path:path)],mode:.agent,s:s,base:s.live)
    hub.settings.rules[Capability.test.rawValue] = .block
    hub.settings.rules[Capability.commit.rawValue] = .allow
    try await denied(ActionRequest(op:"commit",text:"Unverified"),.agent)
    let stagedStatus=try await hub.git(s,GitRequest("status"))
    try check(stagedStatus.head==git.head && stagedStatus.groups.contains{$0.id=="Staged"},"blocked tests prevent agent commit even if commit is allowed")
    var undo=GitRequest("unstage",path:path,staged:true)
    undo.stamp=try await hub.git(s,GitRequest("diff",path:path,staged:true)).stamp
    _=try await hub.git(s,undo)
    hub.settings=beforeSettings
    s.saved.chatProvider=provider;s.saved.choices=nil;s.saved.mode=nil;hub.catalogs=[:]
    try check(s.live==original && s.proposals.isEmpty,"sample unchanged after policy checks")
    hub.sync()
}
