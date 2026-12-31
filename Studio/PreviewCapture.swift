#if STUDIO_PREVIEW
import ScreenCaptureKit
import AppKit
import SwiftUI
import SwiftTerm
extension StudioWorkspace{
    public static var themeCheck: [(String, @MainActor () -> StudioPalette)] = []
    public static func capture(_ win:NSWindow,folder:String,name file:String) async{
        guard #available(macOS 14.4,*) else{return}
        do{
        try await Task.sleep(for:.seconds(1))
        guard let window=try await SCShareableContent.currentProcess.windows.first(where:{Int($0.windowID)==win.windowNumber}) else{return}
        let config=SCStreamConfiguration()
        config.width=Int(win.frame.width*2);config.height=Int(win.frame.height*2)
        config.showsCursor=false;config.ignoreShadowsSingleWindow=true
        let image=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:window),configuration:config)
        let url=URL(fileURLWithPath:folder).appendingPathComponent(file+".png")
        try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])?.write(to:url)
        }catch{print(error)}
    }
}
@MainActor func captureWorkspace(_ hub:Hub,_ folder:String) async{
    func shot(_ win:NSWindow,_ file:String) async throws{
        await StudioWorkspace.capture(win,folder:folder,name:file)
    }
    do{
        try await Task.sleep(for:.seconds(2))
        guard let win=NSApp.mainWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}),let s=hub.active,hub.project?.name=="Storefront",s.live["README.md"] != nil else{throw Issue.message("Storefront window unavailable")}
        FileActions(s:s,hub:hub).open("README.md")
        try await shot(win,"Studio")
        FileActions(s:s,hub:hub).open("checkout.php")
        try await shot(win,"Editor")
        // Only the explicitly selected, unchanged disposable fixture may run from the preview harness.
        guard let expected=ProcessInfo.processInfo.environment["STUDIO_FIXTURE_SHA"],
              hub.project?.sha==expected,s.head==expected,try s.checkedCopy()==hub.baseline else{return}
        if CommandLine.arguments.contains("--preview-shell-tabs") {
            if s.shells.count==1 {
                let login=CommandLine.arguments.contains("--preview-personal-zsh")
                hub.newShell(login ? .personal:.bash)
                if login,let term=hub.active?.terminal {
                    // Let the asynchronous Git segment finish without typing into the shell.
                    for _ in 0..<60 {
                        try await Task.sleep(for:.milliseconds(250))
                        if term.terminalStateSnapshot().visibleRows.contains(where:{$0.text.contains(s.currentBranch)}) {break}
                    }
                }
            }
            await StudioWorkspace.capture(win,folder:folder,name:"Sessions")
            if CommandLine.arguments.contains("--show-syntax") {
                NotificationCenter.default.post(name:Notification.Name("studio.preview.syntax"),object:nil)
                try await Task.sleep(for:.milliseconds(420))
                if let panel=NSApp.windows.first(where:{$0 !== win && $0.isVisible && $0.frame.width>=285 && $0.frame.width<=370 && $0.frame.height>150}) {
                    await StudioWorkspace.capture(panel,folder:folder,name:"SyntaxPanel")
                }
            }
            return
        }
        if CommandLine.arguments.contains("--verify-studio-tabs") {
            try await verifyStudioTabs(hub,s,win,folder)
        }
        if !StudioWorkspace.themeCheck.isEmpty {
            let original=s.selectedShell
            hub.newShell(.bash)
            try await Task.sleep(for:.milliseconds(350))
            let extra=s.selectedShell
            s.activateShell(original)
            try await Task.sleep(for:.milliseconds(300))
            try await verifyThemes(s, win, folder)
            if let extra,extra != original { s.closeShell(extra) }
        }
        hub.validate()
        for _ in 0..<450 where hub.checking{try await Task.sleep(for:.milliseconds(100))}
        guard hub.outcome?.ok==true else{throw Issue.message("Checks unavailable")}
        hub.reviewPage=2;hub.reviewing=true
        try await Task.sleep(for:.seconds(1))
        if win.attachedSheet != nil{try await shot(win,"Checks");hub.reviewing=false}
        if CommandLine.arguments.contains("--finish-sample-check") && !s.dirty && !hub.chatting && !hub.inBatch {
            s.stopShells()
            print("PASS Storefront in Shurongo, editor and checks")
            exit(0)
        }
    }catch{print(error); if CommandLine.arguments.contains("--finish-sample-check"){exit(1)}}
}

@MainActor private func verifyThemes(_ session:Session, _ win:NSWindow, _ folder:String) async throws {
    func editor(in view:NSView?) -> NSTextView? {
        guard let view else {return nil}
        if view.identifier?.rawValue == "studio.source.editor" {return view as? NSTextView}
        for child in view.subviews {if let text=editor(in:child){return text}}
        return nil
    }
    guard let text=editor(in:win.contentView),let term=session.terminal,term.process.running else {
        throw Issue.message("Theme check needs an open source file and terminal")
    }
    let pid=term.process.shellPid,source=text.string
    let cursor=(source as NSString).range(of:"return")
    guard cursor.location != NSNotFound else{throw Issue.message("Expected Storefront checkout")}
    text.setSelectedRange(NSRange(location:cursor.location,length:0))
    // SwiftTerm echoes its RGB channels back in a new NSColor instance.
    // Compare the displayed values in sRGB, including 8-bit rounding.
    func matches(_ actual:NSColor?, _ expected:NSColor) -> Bool {
        guard let a=actual?.usingColorSpace(.sRGB), let b=expected.usingColorSpace(.sRGB) else{return false}
        return abs(a.redComponent-b.redComponent) <= 1.0/255
            && abs(a.greenComponent-b.greenComponent) <= 1.0/255
            && abs(a.blueComponent-b.blueComponent) <= 1.0/255
            && abs(a.alphaComponent-b.alphaComponent) <= 1.0/255
    }
    var failures=[String]()
    for (name,select) in StudioWorkspace.themeCheck {
        let expected=select()
        try await Task.sleep(for:.milliseconds(330))
        try Task.checkCancellation()
        await StudioWorkspace.capture(win,folder:folder,name:name)
        let tint=text.layoutManager?.temporaryAttribute(.foregroundColor,atCharacterIndex:cursor.location,effectiveRange:nil) as? NSColor
        guard StudioPalette.current == expected,editor(in:win.contentView) === text,
              text.string==source,text.selectedRange()==NSRange(location:cursor.location,length:0),
              matches(tint,NSColor(SourceSyntax.Tone.keyword.color)),
              matches(text.textColor,NSColor(ink)),session.terminal === term,term.process.running,
              term.process.shellPid==pid,matches(term.nativeBackgroundColor,NSColor(paper))
        else {
            print("Palette",StudioPalette.current == expected,"Text",matches(text.textColor,NSColor(ink)),
                  "Keyword",matches(tint,NSColor(SourceSyntax.Tone.keyword.color)),"Terminal",matches(term.nativeBackgroundColor,NSColor(paper)))
            print(name,"terminal color",term.nativeBackgroundColor,"expected",NSColor(paper))
            failures.append(name)
            continue
        }
        print("PASS",name,"syntax, editor, caret and same shell");fflush(stdout)
    }
    if !failures.isEmpty {throw Issue.message("Theme checks failed for "+failures.joined(separator:", "))}
    guard CommandLine.arguments.contains("--verify-studio-syntax") else{return}
    let prefs=SyntaxPreferences.shared, original=prefs.style
    defer{prefs.style=original}
    guard let sourceView=text as? SourceEditorView else{throw Issue.message("Missing native source view")}
    for theme in SyntaxTheme.allCases {
        for level in [0.0,0.5,1.0] {
            let next=SyntaxStyle(theme:theme,emphasis:level,lineFocus:level>0)
            prefs.style=next
            try await Task.sleep(for:.milliseconds(220))
            let tint=text.layoutManager?.temporaryAttribute(.foregroundColor,atCharacterIndex:cursor.location,effectiveRange:nil) as? NSColor
            guard matches(tint,NSColor(SourceSyntax.Tone.keyword.color)),
                (sourceView.focusRect != nil)==next.lineFocus,
                SyntaxPreferences().style==next, text.string==source, text.selectedRange().location==cursor.location,
                !session.dirty,session.terminal===term,term.process.shellPid==pid else{throw Issue.message("Style mismatch "+theme.rawValue)}
            if level==1 {await StudioWorkspace.capture(win,folder:folder,name:theme.rawValue+"Syntax")}
        }
        print("PASS",theme.rawValue,"intensity, line focus, persisted preferences and unchanged editor")
    }
    prefs.style=original
    session.select(session.file,edit:false)
    try await Task.sleep(for:.milliseconds(620))
    guard let reader=editor(in:win.contentView),!reader.isEditable,reader.string==source,
          matches(reader.layoutManager?.temporaryAttribute(.foregroundColor,atCharacterIndex:cursor.location,effectiveRange:nil) as? NSColor,NSColor(SourceSyntax.Tone.keyword.color))
    else {throw Issue.message("Read-only syntax did not match editor")}
    print("PASS unchanged file opens with identical grammar and read-only selection")
    await StudioWorkspace.capture(win,folder:folder,name:"ReadingCode")
}
#endif
