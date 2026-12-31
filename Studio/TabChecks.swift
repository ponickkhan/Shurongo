#if STUDIO_PREVIEW
import AppKit
import SwiftTerm

// Exercise the window's hit testing and event path, rather than calling
// move() on the session model. Only run in the disposable Storefront fixture.
@MainActor func verifyStudioTabs(_ hub:Hub,_ session:Session,_ window:NSWindow,_ folder:String) async throws {
    func expect(_ value:Bool,_ label:String)throws{
        guard value else {throw Issue.message("FAIL "+label)}
        print("PASS",label);fflush(stdout)
    }
    func target(_ view:NSView?,_ title:Bool)->StudioTabSurface.Target? {
        guard let view else{return nil}
        if let tab=view as? StudioTabSurface.Target,tab.row?.titlebar == title{return tab}
        for node in view.subviews {if let tab=target(node,title){return tab}}
        return nil
    }
    func drag(_ top:Bool,_ from:Int,_ to:Int,_ grab:CGFloat) async throws {
        guard let view=target(window.contentView,top),let row=view.row,row.ids.count>=2 else{throw Issue.message("Tab surface missing")}
        let x=CGFloat(from)*row.stride+grab
        let pt=CGPoint(x:x,y:view.bounds.midY)
        guard let parent=view.superview,parent.hitTest(view.convert(pt,to:parent))===view else {throw Issue.message("Tab does not own its press")}
        let start=window.frame
        let delta = CGFloat(to-from)*row.stride
        for n in 0...8 {
            let point=view.convert(CGPoint(x:x+delta*CGFloat(n)/8,y:pt.y),to:nil)
            let type:NSEvent.EventType=n==0 ? .leftMouseDown : n==8 ? .leftMouseUp : .leftMouseDragged
            guard let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:100+n,clickCount:1,pressure:1) else{throw Issue.message("Mouse event unavailable")}
            window.sendEvent(e)
            try await Task.sleep(for:.milliseconds(24))
        }
        try await Task.sleep(for:.milliseconds(310))
        try expect(window.frame==start && view.row?.ids[to]==row.ids[from],
                   (top ? "session":"shell")+" drag \(from) → \(to), fixed window")
    }
    guard hub.shown.count==2,hub.active===session,let original=session.terminal,session.shells.count==1 else{throw Issue.message("Need two disposable sessions")}
    let order=hub.shown.map(\.id),pid=original.process.shellPid
    try await drag(true,0,1,20)
    let saved=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:hub.workspaceFile))
    try expect(saved.sessions.map{$0.info.id}==Array(order.reversed()),"order persisted on disk")
    await StudioWorkspace.capture(window,folder:folder,name:"Reordered")
    try await drag(true,1,0,88)
    try expect(hub.shown.map(\.id)==order && session.terminal===original,"same selected session and shell")
    let prefs=UserDefaults.standard
    let projectDefault=prefs.string(forKey:session.profileKey)
    prefs.removeObject(forKey:session.profileKey)
    defer{prefs.set(projectDefault,forKey:session.profileKey)}
    let previous=prefs.string(forKey:ShellProfile.key)
    defer{prefs.set(previous,forKey:ShellProfile.key)}
    prefs.set("invalid-profile",forKey:ShellProfile.key)
    try expect(ShellProfile.preferred == .zsh,"missing profile falls back to system zsh")
    prefs.set(ShellProfile.bash.rawValue,forKey:ShellProfile.key)
    for profile in ShellProfile.available.filter({$0 != .zsh && $0 != .personal}) {
        if profile == .bash {hub.newShell()} else {hub.newShell(profile)}
        try await Task.sleep(for:.milliseconds(460))
        guard let shell=session.shells.last,shell.view !== original,shell.view.process.running else{throw Issue.message("No shell for "+profile.label)}
        if profile == .bash {
            try expect(shell.view.minimumContrastRatio>=4.5,"terminal prompt contrast")
            try expect(shell.view.bounds.width>window.frame.width*0.5,"terminal extends below the file explorer")
            let welcome=shell.view.terminalStateSnapshot().visibleRows.map(\.text).joined()
            try expect(!welcome.contains("chsh -s"),"no prompt to change the Mac login shell")
            await StudioWorkspace.capture(window,folder:folder,name:"ShellTabs")
        }
        shell.view.send(txt:"echo profile=$SHELL; /bin/pwd\r")
        try await Task.sleep(for:.milliseconds(400))
        let text=shell.view.terminalStateSnapshot().visibleRows.map(\.text).joined()
        try expect(text.contains("profile="+(profile.executable ?? "missing")) && text.contains(session.dir.lastPathComponent),profile.label+" started in task folder")
        if profile == .bash {
            try await drag(false,1,0,34)
            try await drag(false,0,1,16)
            try expect(session.terminal===shell.view && shell.view.process.running && original.process.shellPid==pid,"shell identity and selection preserved")
            hub.expandedTerminal=true
            await StudioWorkspace.capture(window,folder:folder,name:"Maximized")
            hub.expandedTerminal=false
            try await Task.sleep(for:.milliseconds(260))
            try expect(shell.view.process.running && session.terminal===shell.view,"restore preserves selected process")
        }
        session.closeShell(shell.id)
        try await Task.sleep(for:.milliseconds(220))
    }
    try expect(original.process.running && session.terminal===original && original.process.shellPid==pid,"initial shell remains live")
}
#endif
