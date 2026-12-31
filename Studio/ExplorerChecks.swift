import AppKit
import Foundation
@MainActor func checkExplorer(_ hub:Hub,_ s:Session,_ window:NSWindow,_ capture:(NSWindow,String)async throws->Void)async throws{
    func wait(_ ms:UInt64=380)async{try? await Task.sleep(nanoseconds:ms*1_000_000)}
    func check(_ ok:Bool,_ label:String)throws{
        guard ok else{throw Issue.message("FAIL "+label+" "+hub.error)}
        print("PASS "+label);fflush(stdout)
    }
    func list(_ root:NSView)->[NSView]{[root]+root.subviews.flatMap(list)}
    func respond(_ title:String,_ name:String?=nil)async throws{
        for _ in 0..<40 where window.attachedSheet==nil{await wait(50)}
        await wait(340)
        guard let sheet=window.attachedSheet,let content=sheet.contentView else{throw Issue.message("Missing sheet "+title+" "+hub.error)}
        let children=list(content)
        if let name{guard let text=children.compactMap({$0 as? NSTextField}).first(where:{$0.isEditable}) else{throw Issue.message("Missing input")};text.stringValue=name}
        guard let button=children.compactMap({$0 as? NSButton}).first(where:{$0.title==title}) else{throw Issue.message("Missing sheet button "+title)}
        button.performClick(nil)
        await wait(450)
    }
    func refused(_ name:String,_ operation:()throws->Void)throws{
        do{try operation()}catch{try check(true,name);return}
        throw Issue.message("Unexpected permission "+name)
    }
    guard let tree=list(window.contentView!).compactMap({$0 as? ProjectOutline}).first else{throw Issue.message("Missing native tree")}
    let work=s.work, act=FileActions(s:s,hub:hub)
    func key(_ code:UInt16,_ value:String,_ mods:NSEvent.ModifierFlags=[])->NSEvent{
        NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:mods,timestamp:0,windowNumber:window.windowNumber,context:nil,characters:value,charactersIgnoringModifiers:value,isARepeat:false,keyCode:code)!
    }
    try check(tree.numberOfRows>6 && s.inventory.status["docs/coupons.md"]=="??","native tree with Git status")
    try await capture(window,"Workspace")
    let menu=tree.menuForPath("src")
    guard let create=menu.item(withTitle:"New Folder…") else{throw Issue.message("Missing new folder action")}
    menu.performActionForItem(at:menu.index(of:create))
    try await respond("Create","reports")
    try check(s.inventory.entries["src/reports"]==true && s.inventory.status["src/reports"]==nil,"empty folder visible from context menu")
    window.makeFirstResponder(tree)
    try check(tree.performKeyEquivalent(with:key(45,"n",.command)),"Command N creates inside the selected folder")
    try await respond("Create","summary.py")
    try check(s.file=="src/reports/summary.py" && s.editing,"new file opens in editor")
    s.draft="def total(items):\n    return sum(items)\n"
    try s.save()
    await wait()
    try await capture(window,"TreeSelection")
    try check(tree.currentPath=="src/reports/summary.py","new file selected")
    window.makeFirstResponder(tree)
    tree.keyDown(with:key(36,"\r"))
    try await respond("Rename","totals.py")
    try check(s.file=="src/reports/totals.py" && s.inventory.status[s.file]=="??","Return renames and keeps selection")
    try await capture(window,"Explorer")
    let savedKey=s.file
    try refused("duplicate refused"){try work.create("totals.py",in:"src/reports",folder:false)}
    try refused("parent traversal refused"){try work.create("../oops",in:"",folder:false)}
    try refused("Git directory protected"){try work.create("test",in:".git",folder:false)}
    try refused("recursive move refused"){try work.move("src",to:"src/reports",named:"src")}
    let link=s.dir.appendingPathComponent("link")
    try files.createSymbolicLink(at:link,withDestinationURL:root)
    try refused("linked folder protected"){try work.create("outside",in:"link",folder:false)}
    try files.removeItem(at:link)
    let body=s.live[savedKey]
    s.select(savedKey,edit:true);s.draft+="\n# unsaved"
    act.drop([s.dir.appendingPathComponent(savedKey)],in:"docs",local:true)
    try check(!hub.error.isEmpty && s.live[savedKey]==body,"dirty editor blocks moves")
    hub.error="";s.draft=s.startingText;s.select(savedKey)
    let board=NSPasteboard.withUniqueName()
    defer{board.releaseGlobally()}
    guard let dragged=tree.item(atRow:tree.selectedRow),let writer=tree.outlineView(tree,pasteboardWriterForItem:dragged) else{throw Issue.message("Missing drag source")}
    try check(board.writeObjects([writer]) && tree.accept(board,parent:"docs",local:true),"native file pasteboard round trip")
    await wait(550)
    try check(s.live["docs/totals.py"]==body && s.live[savedKey]==nil,"internal file drop preserves bytes")
    act.drop([s.dir.appendingPathComponent("src/reports")],in:"docs",local:true)
    try check(s.inventory.entries["docs/reports"]==true,"internal folder drop")
    let external=root.appendingPathComponent("notes.txt")
    try "sample".write(to:external,atomically:true,encoding:.utf8)
    board.clearContents()
    try check(board.writeObjects([external as NSURL]) && tree.accept(board,parent:"docs/reports",local:false),"native external drop reads file URLs")
    try await respond("Copy")
    try check(s.live["docs/reports/notes.txt"]=="sample" && files.fileExists(atPath:external.path),"Finder copy preserves source")
    let temp=s.dir.appendingPathComponent("docs/reports/wip.txt")
    let stale=try work.inventory(work.existing("docs/reports"))
    try "draft".write(to:temp,atomically:true,encoding:.utf8)
    try refused("stale folder confirmation refused"){_=try work.trash("docs/reports",matching:stale)}
    await wait(1800)
    try check(s.inventory.status["docs/reports/wip.txt"]=="??","Git status notices external creation")
    s.reveal("docs/reports");await wait()
    window.makeFirstResponder(tree)
    try check(tree.performKeyEquivalent(with:key(51,"\u{8}",.command)),"Command Delete routed to Trash confirmation")
    try await respond("Cancel")
    try check(files.fileExists(atPath:temp.path),"cancel leaves contents in place")
    act.remove("docs/reports")
    try await respond("Move to Trash")
    try check(s.trashReceipt != nil && !files.fileExists(atPath:temp.path),"nonempty folder moved to macOS Trash")
    try work.create("reports",in:"docs",folder:true)
    try refused("Put Back refuses an occupied path"){try work.restore(s.trashReceipt!)}
    try files.removeItem(at:s.dir.appendingPathComponent("docs/reports"))
    act.restore()
    try check(s.trashReceipt==nil && s.live["docs/reports/wip.txt"]=="draft","Put Back restores nested contents")
    act.remove("docs/totals.py");try await respond("Move to Trash")
    try check(s.inventory.status["docs/totals.py"]==nil,"file removed from Git status after Trash")
    act.restore()
    try check(s.live["docs/totals.py"]==body,"file restored from Trash")
    s.reveal("docs/reports");await wait()
    window.makeFirstResponder(tree)
    tree.keyDown(with:key(36,"\r"))
    try await respond("Rename","reports-backup")
    try check(s.live["docs/reports-backup/notes.txt"]=="sample","Rename preserves nested folder contents")
    act.rename("docs/reports-backup")
    try await respond("Rename","reports")
    s.reveal("docs/reports");await wait()
    window.makeFirstResponder(tree)
    try check(tree.performKeyEquivalent(with:key(46,"m",[.command,.shift])),"Move shortcut routed")
    try await respond("Move")
    try check(s.live["reports/notes.txt"]=="sample","Move to project root preserves nested contents")
    act.drop([s.dir.appendingPathComponent("reports")],in:"docs",local:true)
    s.reveal("docs");await wait()
    window.makeFirstResponder(tree)
    try check(tree.performKeyEquivalent(with:key(45,"N",[.shift,.command])),"Command Shift N opens New Folder")
    try await respond("Create","empty-collection")
    try check(s.inventory.entries["docs/empty-collection"]==true,"Shift modifier creates a folder instead of a file")
    try files.removeItem(at:s.dir.appendingPathComponent("docs/empty-collection"))
    let tracked="src/checkout.py"
    try work.move(tracked,to:"docs/reports",named:"checkout.py")
    s.refreshFiles()
    try check(s.inventory.status[tracked]==" D" && s.inventory.status["docs/reports/checkout.py"]=="??","tracked move reports Git deletion and untracked addition")
    try work.move("docs/reports/checkout.py",to:"src",named:"checkout.py")
    try files.removeItem(at:s.dir.appendingPathComponent("docs/reports"))
    try files.removeItem(at:s.dir.appendingPathComponent("docs/totals.py"))
    s.refreshFiles();s.select(tracked);s.reveal(tracked);await wait()
    try check(s.scopeMatches && s.inventory.status.count==3,"sample restored after file tests")
}
