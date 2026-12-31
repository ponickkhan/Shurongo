import AppKit
import Foundation

@MainActor func checkRepository(_ life:Lifecycle,_ source:String,_ window:NSWindow,_ capture:(NSWindow,String)async throws->Void)async throws{
    func check(_ yes:Bool,_ label:String)throws{
        guard yes else{throw Issue.message("FAIL "+label+" "+life.hub.error)}
        print("PASS "+label);fflush(stdout)
    }
    func wait(_ ms:UInt64=650)async{try? await Task.sleep(nanoseconds:ms*1_000_000)}
    let parcel=life.hub
    let sourceURL=URL(fileURLWithPath:source)
    let original=try run(tools.git,["--no-optional-locks","status","--porcelain","-z"],sourceURL)
    let refs=try run(tools.git,["show-ref"],sourceURL)
    let pinned=String(decoding:try run(tools.git,["rev-parse","HEAD"],sourceURL),as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
    let item=try await Task.detached{try StudioProject.load(source)}.value
    try check(item.sha==pinned && item.branch=="master","pinned Colorama at "+pinned+" on master")
    parcel.showProjects();await wait()
    try await capture(window,"Projects")
    parcel.pendingSelection=item.id;parcel.projectsOpen=false;await wait(1600)
    let hub=life.hub
    try check(hub.project?.id==item.id && hub.tabs.count==1 && hub.active?.head==pinned,"project picker opened an independent workspace")
    guard let s=hub.active else{throw Issue.message("Missing task")}
    let originalGit=try await hub.git(s,GitRequest("status"))
    try check(originalGit.remote==false && originalGit.groups.isEmpty && s.mode == .ask && s.live["README.rst"] != nil,"clean imported worktree, Ask mode, README and no origin")
    if let phase=ProcessInfo.processInfo.environment["STUDIO_GRAPH_CHECK"]{
        try await planChecks(hub,s,window,phase,capture)
        try check(try run(tools.git,["show-ref"],sourceURL)==refs,"source refs unchanged")
        return
    }
    if let live=ProcessInfo.processInfo.environment["STUDIO_MCP_CHECK"] {
        try check(pinned=="841634ed2a0da5d5ac2d867db533da8131266cb2" && original.isEmpty,"only public Colorama fixture enabled")
        try await checkMCP(hub,s,window,live,capture)
        if live != "offline"{return}
    }
    try check(ReplyPart.parse("| Key | Value |\n| :--- | ---: |\n| a | b |")==[.table([["Key","Value"],["a","b"]])],"Markdown table with alignment")
    try check(ReplyPart.parse("a | b\nnon table")==[.text("a | b\nnon table")],"plain pipes stay prose")
    try check(Exchange(provider:"Codex",question:"test",reply:"Done\n\n2 files await your decision.",edit:true).displayReply=="Done","obsolete status removed from older replies")
    try check(SessionTitle.from("Cursor positioning — explain row and column")=="Cursor positioning","whole topic for tab title")
    guard let initial=s.terminal else{throw Issue.message("No initial shell")}
    hub.newShell();await wait()
    try check(s.shells.count==2 && s.shells.allSatisfy{$0.view.process.running} && s.terminal !== initial,"two live shell processes in one task")
    let second=s.shells[1]
    s.renameShell(second.id,to:"Test runner")
    try check(s.shells[1].label=="Test runner" && s.terminal===second.view,"rename keeps the same live process")
    initial.send(txt:"export STUDIO_TASK_TAB=first\r")
    second.view.send(txt:"export STUDIO_TASK_TAB=second\r")
    hub.toggleConsole();await wait(350);try await capture(window,"PanelHidden")
    hub.toggleConsole();await wait(350);try await capture(window,"PanelRestored")
    try check(hub.visibleTerminal && s.terminal===second.view,"panel recovers the selected shell")
    for (i,label) in ["first","second"].enumerated(){
        s.activateShell(s.shells[i].id);await wait(200)
        s.terminal?.send(txt:"echo tab=$STUDIO_TASK_TAB\r")
        await wait(350)
        let rows=s.terminal!.terminalStateSnapshot().visibleRows.map(\.text)
        try check(rows.contains{$0.contains("tab="+label)},"independent shell state "+label)
    }
    s.closeShell(second.id)
    for _ in 0..<30 where second.view.process.running{await wait(50)}
    try check(s.shells.count==1 && initial.process.running && !second.view.process.running,"closing one tab leaves its sibling running")
    let linked=ChatText.rich("See [unittest](https://docs.python.org/3/library/unittest.html)")
    try check(linked.runs.contains{$0.link?.host=="docs.python.org"} && !ChatText.rich("[bad](file:///tmp/example)").runs.contains{$0.link != nil},"web link preview permits web URLs and strips file links")
    try check(ChatText.rich("https://example.com/path").runs.contains{$0.link != nil} && !ChatText.rich("`https://example.com`").runs.contains{$0.link != nil},"plain web URLs linkify outside code only")
    for lang in ["swift","python","js","sql","bash","json","diff"]{
        let code=lang=="diff" ? "+ line\n- line":"return 42"
        let content=ChatText.code(code,lang)
        try check(String(content.characters)==code && content.runs.contains{$0.foregroundColor != nil},lang+" highlight preserves original copy")
    }
    s.speaking=true
    s.saved.messages=[Exchange(provider:"Codex",question:"Check the isolated command",mode:"Agent")]
    s.progress="Waiting for Codex…";await wait(320);try await capture(window,"Waiting")
    let checkApproval=Task{try await hub.authorizeChat(.command,.agent,s,"echo colorama")}
    await wait(260)
    guard let request=s.request else{throw Issue.message("No approval panel")}
    try await capture(window,"Approval")
    s.decide(UUID(),true);s.decide(request.id,false)
    do{try await checkApproval.value;throw Issue.message("Denied operation continued")}catch{
        try check(error.localizedDescription.contains("Permission denied") && s.request==nil,"denied request fails closed and ignores a different approval ID")
    }
    let allow=Task{try await hub.authorizeChat(.command,.agent,s,"echo colorama")}
    await wait(200)
    guard let allowedRequest=s.request else{throw Issue.message("Missing second approval")}
    s.decide(allowedRequest.id,true);try await allow.value
    try check(hub.settings.decision(.command,.agent) == .ask && s.request==nil,"allow once does not grant future tool calls")
    s.speaking=false;s.progress="";s.saved.messages=nil
    try await checkEditor(s,window,capture)
    let path="colorama/tests/ansi_test.py"
    let before=s.live[path]!
    s.select(path);s.reveal(path)
    await wait()
    try await capture(window,"Colorama")
    if let transcript=ProcessInfo.processInfo.environment["STUDIO_PUBLIC_TRANSCRIPT"]{
        let conversations=try JSONDecoder().decode([[Exchange]].self,from:Data(contentsOf:URL(fileURLWithPath:transcript)))
        for thread in conversations{
            guard let first=thread.first else{continue}
            let label=first.provider=="Codex" ? "Codex":"Claude"
            s.saved.chatProvider=first.provider
            s.saved.messages=[first];await wait()
            try await capture(window,label+"Reply")
            s.saved.messages=thread;await wait()
            try await capture(window,label+"FollowUp")
            s.saved.messages=nil
        }
    }
    let ticks=String(repeating:"\u{60}",count:3)
    let reply="""
    **Yes.** The default mode is 2. Calling \u{60}clear_line()\u{60} clears the entire line without moving the cursor.

    \(ticks)python
    from colorama.ansi import clear_line

    print(clear_line(), end="")
    \(ticks)

    For a partial clear, use \u{60}0\u{60} from the cursor to the end, or \u{60}1\u{60} from the start to the cursor.
    """
    try check(ReplyPart.parse(reply).count==3,"Markdown answer splits around its code block")
    try check(ReplyPart.parse(ticks+"python\n  a\n\n  b\n"+ticks)==[.code("python","  a\n\n  b")],"code whitespace preserved for copy")
    try check(ReplyPart.parse("## Review\n- One\n- Two")==[.heading("Review"),.bullet("One"),.bullet("Two")],"headings and lists render separately")
    s.saved.chatProvider="Codex"
    s.saved.messages=[Exchange(provider:"Codex",question:"Does clear_line() erase the entire line by default?",reply:reply,mode:"Ask",model:"GPT-6.3-Astra",effort:"high")]
    s.saved.choices=["Codex":Selection(model:"demo",effort:"high")]
    hub.catalogs["Codex"]=[Choice(id:"demo",label:"GPT-6.3-Astra",levels:["low","medium","high"])]
    await wait();try await capture(window,"Conversation")
    let oldFrame=window.frame
    window.setContentSize(NSSize(width:1060,height:650))
    s.saved.chatProvider="Claude Code"
    s.question="Can we add a regression test for this behavior without changing the implementation?"
    s.attachments=[try Attachment.load(s.dir.appendingPathComponent(path))]
    await wait();try await capture(window,"Narrow")
    s.question=String(repeating:"A longer draft with several lines.\n",count:10)
    await wait(400);try await capture(window,"LongDraft")
    s.saved.messages=nil;s.saved.chatProvider="Codex";s.question="";s.attachments=[];s.saved.choices=nil;hub.catalogs=[:]
    window.setFrame(oldFrame,display:true)
    await wait()
    let addition="""
    def test_clear_line_default(self):
            from ..ansi import clear_line
            self.assertEqual(clear_line(), '\\x1b[2K')

    """
    let text=before.replacingOccurrences(of:"    def setUp(self):",with:"    "+addition+"\n    def setUp(self):")
    s.mode = .assist
    _=try await hub.process([ActionRequest(op:"edit",path:path,text:text)],mode:.assist,s:s,base:s.live)
    try check(s.live[path]==before && s.proposals.count==1,"Assist holds a real unit test until acceptance")
    await wait();try await capture(window,"ColoramaAssist")
    try hub.resolve(s.proposals[0],accept:true)
    try check(s.live[path]==text && s.changed==[path],"approved regression test updates only the Studio copy")
    var stage=GitRequest("stage",path:path)
    stage.stamp=try await hub.git(s,GitRequest("diff",path:path)).stamp
    let staged=try await hub.git(s,stage)
    let results=try await hub.git(s,GitRequest("test"))
    try check(results.passed==true && results.tested==staged.tree && results.report?.contains("Ran 53 tests")==true,"staged Colorama suite 53 tests, including clear_line default")
    print(String(results.report?.suffix(100) ?? ""))
    let patch=try s.exportPatch(tree:staged.tree ?? "")
    let file=root.appendingPathComponent("check.patch")
    try patch.write(to:file)
    _=try run(tools.git,["apply","--check",file.path],sourceURL)
    try check(String(decoding:patch,as:UTF8.self).contains("test_clear_line_default"),"exported patch passes git apply --check against the untouched source")
    hub.gitOpen=true;await wait(1300);try await capture(window,"ColoramaGit");hub.gitOpen=false;await wait()
    var commit=GitRequest("commit");commit.tree=results.tested;commit.value="Check default line clearing"
    let saved=try await hub.git(s,commit)
    try check(saved.head != pinned && saved.head==s.head && saved.groups.isEmpty,"committed only on the isolated task branch")
    let other=try hub.newDescriptor("Documentation")
    hub.attach(Saved(info:other,selected:"README.rst"))
    let docs=hub.tabs.last!
    try check(docs.head==pinned && docs.live[path]==before && docs.currentBranch != s.currentBranch,"second worktree starts at pinned base with independent files")
    docs.select("README.rst",edit:true);docs.draft+="\n";try docs.save()
    hub.sync()
    hub.validate()
    for _ in 0..<1200 where hub.checking{await wait(100)}
    try check(hub.outcome?.ok==true && hub.outcome?.regression?.tests==52 && hub.outcome?.tests==53,"two branches combined with 53 tests and 52 original tests")
    hub.reviewPage=2;hub.reviewing=true;await wait();try await capture(window,"ColoramaReview")
    hub.reviewing=false;await wait()
    let runID=s.saved.group
    hub.organize(s,title:"Screen modes",collection:"ANSI")
    hub.organize(docs,title:"Docs",collection:"ansi")
    hub.star(s);hub.pin(docs);hub.archive(docs)
    try check(hub.shown.first===docs && !docs.saved.archived && hub.collections==["ANSI"] && s.saved.group==runID,"pin and case-insensitive groups preserve task scopes")
    let start=Date()
    for _ in 0..<10{hub.open(docs);hub.open(s)}
    print("Tab selection and save, mean ms",Date().timeIntervalSince(start)*50)
    hub.sessionList=true;await wait();try await capture(window,"Library")
    hub.sessionList=false;await wait()
    s.saveThread(UUID().uuidString,"Codex")
    hub.settings.rules[Capability.command.rawValue] = .block
    hub.sync()
    try check(hub.active===s && life.hub===hub,"active task before project switch")
    life.select("sample");await wait()
    try check(life.hub===parcel && parcel.active?.thread("Codex")==nil && parcel.settings.rules[Capability.command.rawValue]==nil,"Parcel and repository permissions and chat history remain separate")
    try check(parcel.switchingAllowed && hub.active===s,"sample ready and inactive workspace retains session")
    life.select(item.id);await wait()
    try check(life.hub===hub,"same project instance after return")
    try check(life.hub===hub && hub.active===s,"project switch preserves the active task")
    let reloaded=Hub(item)
    reloaded.start()
    try check(reloaded.tabs.count==2 && reloaded.active?.thread("Codex")==s.thread("Codex") && reloaded.active?.live[path]==text && reloaded.settings.rules[Capability.command.rawValue] == .block,"fresh load restores branch contents, thread ID and permissions")
    try check(reloaded.active?.displayTitle=="Screen modes" && reloaded.active?.important==true && reloaded.shown.first?.saved.pinned==true && reloaded.collections==["ANSI"],"rename, star, pin and group survive reopening")
    let current=try run(tools.git,["--no-optional-locks","status","--porcelain","-z"],sourceURL)
    let currentRefs=try run(tools.git,["show-ref"],sourceURL)
    try check(current==original && currentRefs==refs,"source index, working status and refs unchanged")
    for app in [reloaded,hub,parcel]{app.pathTimer?.invalidate();app.tabs.forEach{$0.terminal?.terminate()}}
}
