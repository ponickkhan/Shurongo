#if STUDIO_PREVIEW
import AppKit
import Foundation
@MainActor func verifyEditors(_ hub:Hub,window:NSWindow,capture:(NSWindow,String)async throws->Void)async throws {
    guard testing,root.lastPathComponent.hasPrefix("studio-test-"),hub.project==nil,
          let s=hub.active,s.dir.deletingLastPathComponent().standardizedFileURL==root.standardizedFileURL,
          let peer=hub.tabs.last,peer !== s else{throw Issue.message("Editor checks require the disposable Parcel workspace.")}
    func check(_ success:Bool,_ text:String)throws {
        guard success else{throw Issue.message("FAIL "+text+" "+hub.error)}
        print("PASS",text);fflush(stdout)
    }
    func wait(_ ms:Int=330)async{try? await Task.sleep(for:.milliseconds(ms))}
    func editors(_ view:NSView)->[NSTextView]{
        if let t=view as? NSTextView,t.identifier?.rawValue=="studio.source.editor"{return [t]}
        return view.subviews.flatMap(editors)
    }
    let file="src/checkout.py",test="tests/test_checkout.py",fee="src/shipping.py",queue="src/queue.py"
    let initial=readFiles(s.dir)
    let actions=FileActions(s:s,hub:hub)
    s.openFile(file,mode:.source)
    actions.open(queue,preview:true);actions.open(fee,preview:true)
    try check(!s.layout.paths.contains(queue) && s.layout.current?.preview==true,"preview slot replaces only another preview")
    actions.open(fee)
    s.editLayout{$0.pin(fee,in:0)}
    actions.open(test,preview:true)
    s.draft+="\n    def test_full_discount(self):\n        # সম্পূর্ণ ছাড়\n"
    try check(s.layout.current?.preview==false && s.drafts[test] != nil,"typing keeps the preview and preserves Unicode")
    actions.open(file);s.draft=s.draft.replacingOccurrences(of:"if total == 0:",with:"if total <= 0:")
    try check(s.drafts.count==2 && s.layout.groups[0].tabs.first?.path==fee,"two independent drafts, pinned tab first")
    s.closeFile(file,group:0)
    try check(s.file==file && s.dirty && readFiles(s.dir)==initial,"dirty close refused and disk unchanged")
    let drag=s.dragID(test,in:0)
    try check(!peer.acceptTab(drag,in:0),"cross-task drag rejected")
    try check(s.acceptTab(drag,in:0,split:.right) && s.layout.groups.count==2 && s.file==test,"drag a draft into a split")
    hub.visibleTerminal=false;hub.chatVisible=false
    await wait(740)
    let views=editors(window.contentView!)
    try check(views.filter{$0.isEditable}.count==2,"two editable native text views")
    guard let editor=views.first(where:{$0.string==s.text(test)}) else{throw Issue.message("Missing test editor")}
    window.makeFirstResponder(editor)
    editor.insertText("        self.assertEqual(order_total(self.cart, coupon=6000), 0)\n",replacementRange:NSRange(location:editor.string.utf16.count,length:0))
    try check(s.text(test).hasSuffix("        self.assertEqual(order_total(self.cart, coupon=6000), 0)\n") && !s.text(file).contains("coupon=6000"),"native edits stay in the right file")
    editor.setSelectedRange(NSRange(location:7,length:8))
    await wait()
    try await capture(window,"Split")
    actions.open(queue)
    s.closeFile(queue,group:1)
    s.editLayout{$0.reopen()}
    try check(s.file==queue && s.drafts.count==2,"close and reopen a clean tab beside two drafts")
    s.activate(1,test)
    await wait()
    try check(editors(window.contentView!).contains{$0.string==s.text(test) && $0.selectedRange().location==7},"selection survives switching")
    let encoded=try JSONEncoder().encode(s.persistedWorkspace)
    let restored=Session(try JSONDecoder().decode(Saved.self,from:encoded),hub.baseline,root)
    try check(restored.layout.groups.count==2 && restored.file==test && restored.layout.groups[0].tabs.first?.pinned==true && !String(decoding:encoded,as:UTF8.self).contains("if total <= 0:"),"layout persists without copying drafts into session metadata")
    hub.open(peer);hub.open(s)
    try check(s.drafts.count==2 && !peer.dirty,"drafts isolated across tasks")
    actions.run(creating:true){
        try actions.work.create("notes.md",in:"docs",folder:false)
        s.changedItem(to:"docs/notes.md",action:"New file")
    }
    try check(s.file=="docs/notes.md" && s.drafts.count==2,"create a new file without disturbing existing drafts")
    s.closeFile("docs/notes.md",group:s.layout.active)
    let disk=initial[file]!+"\n# simultaneous external edit\n"
    try disk.write(to:s.dir.appendingPathComponent(file),atomically:true,encoding:.utf8)
    s.refreshFiles()
    var refused=false
    do{try s.saveAll()}catch{refused=true}
    try check(refused && s.drafts.count==2 && readFiles(s.dir)[test]==initial[test],"Save All preflights all files and rejects a stale version")
    s.activate(0,file);s.openFile(file,mode:.disk)
    await wait(550)
    try check(editors(window.contentView!).contains{!$0.isEditable && $0.string==disk} && s.drafts.count==2,"conflict comparison keeps new disk content read-only beside the draft")
    try await capture(window,"Conflict")
    s.discardDraft(file);s.openFile(file,mode:.source)
    s.draft+="\n# revised\n"
    let proposed=s.localTexts
    try s.saveAll()
    try check(!s.dirty && readFiles(s.dir)==proposed,"Save All preserves external work and both UTF-8 drafts")
    s.editLayout{$0.join();$0.follow=true}
    let old=s.live[fee]!
    try s.apply(FileProposal(path:fee,before:old,after:old.replacingOccurrences(of:"450",with:"475")))
    try check(s.file==fee && s.lastAgentEdits[fee] != nil,"follow managed edit with provider attribution")
    s.openFile(fee,mode:.source);s.draft+="\n# user editing"
    try check(!s.layout.follow,"typing pauses Follow Agent")
    s.discardDraft(fee)
    let head=try await hub.git(s,GitRequest("headFile",path:fee))
    try check(head.headText != s.live[fee] && head.commitBase==s.head,"Git comparison reads actual HEAD")
    s.openFile(fee,mode:.head)
    await wait(650)
    try check(editors(window.contentView!).contains{!$0.isEditable && $0.string==head.headText},"Git original is read only")
    try await capture(window,"Git")
    let map=try await mapProject(s.localTexts,"")
    let defs=EditorSearch.results("shipping_fee",origin:file,refs:false,source:s.localTexts,index:map)
    let refs=EditorSearch.results("shipping_fee",origin:file,refs:true,source:s.localTexts,index:map)
    try check(defs.contains{$0.path==fee} && refs.contains{$0.path==file},"definitions and references use the local workspace")
    s.openFile(file,mode:.other,peer:peer.id)
    await wait()
    try check(editors(window.contentView!).contains{!$0.isEditable && $0.string==peer.live[file]},"compare another task without changing it")
    try await s.reviewRelated(file)
    try check(s.layout.groups.count==2 && s.layout.axis == .below && s.layout.groups[1].tabs.contains{$0.path==test},"review arranges related tests in the second group")
    await wait()
    try await capture(window,"Review")
    s.toggleEditorFocus()
    try check(s.layout.focusMode,"focus mode")
    s.toggleEditorFocus()
    s.editLayout{$0.join()}
    try check(s.layout.groups.count==1 && s.layout.paths.contains(test),"join preserves tabs")
}
#endif
#if STUDIO_PREVIEW
@MainActor func verifyLocalFolder(_ life:Lifecycle,window:NSWindow,capture:(NSWindow,String)async throws->Void)async throws{
    func expect(_ ok:Bool,_ name:String)throws{
        guard ok else{throw Issue.message("FAIL "+name+" "+life.hub.error)}
        print("PASS "+name);fflush(stdout)
    }
    guard testing,root.lastPathComponent.hasPrefix("studio-test-") else{throw Issue.message("Disposable folder required.")}
    let url=root.appendingPathComponent("Field notes",isDirectory:true)
    try files.createDirectory(at:url,withIntermediateDirectories:true)
    let file=url.appendingPathComponent("notes.md")
    try "# Project notes\n\nA folder can start with a single file.\n".write(to:file,atomically:true,encoding:.utf8)
    let original=life.hub.workspaceID
    life.select("folder:"+url.path)
    let h=life.hub
    guard h.direct,let s=h.active else{throw Issue.message("Could not open disposable folder. "+h.error)}
    defer{h.pathTimer?.invalidate();s.stopShells()}
    try expect(s.file=="notes.md" && !s.inventory.gitAvailable && !s.online,"open a plain folder without Git, agent or terminal startup")
    s.openFile("notes.md",mode:.source);s.draft+="\n## Next steps\n"
    life.select(original)
    try expect(life.hub.workspaceID==original && life.hub.openFolders().contains(where:{$0.path==url.path}),"keep open folders in the project picker")
    life.select("folder:"+url.path)
    try expect(life.hub.active === s && s.dirty && s.draft.hasSuffix("## Next steps\n"),"return to the same unsaved folder draft")
    try s.saveAll()
    let written=try String(contentsOf:file,encoding:.utf8)
    try expect(written.hasSuffix("## Next steps\n") && (try? files.contentsOfDirectory(atPath:url.path))==["notes.md"],"save directly without adding hidden files")
    try? await Task.sleep(for:.milliseconds(650))
    try await capture(window,"Folder")
    try h.initializeFolder()
    let state=try await h.git(s,GitRequest("status"))
    try expect(state.branch=="main" && state.head=="" && state.changes==["notes.md":"??"],"initialize an empty branch with nothing staged")
    var stage=GitRequest("stage",path:"notes.md")
    stage.stamp=try await h.git(s,GitRequest("diff",path:"notes.md")).stamp
    let staged=try await h.git(s,stage)
    var commit=GitRequest("commit");commit.tree=staged.tree;commit.value="Start project notes"
    let saved=try await h.git(s,commit)
    try expect(saved.head?.count==40 && saved.changes?.isEmpty==true,"first manual commit with private Git")
    let project=try StudioProject.load(url.path)
    try expect(project.sha==saved.head && project.folder != url,"import a separate agent workspace from the new repository")
    h.showProjects()
    try? await Task.sleep(for:.milliseconds(600))
    if let sheet=window.attachedSheet{try await capture(sheet,"Picker")}
    h.projectsOpen=false
}
#endif
