import SwiftUI
import ScreenCaptureKit
struct SampleWorkspace:View {
    @ObservedObject var tabs:Tabs
    var body:some View {
        HStack(spacing:0) { SiteRail(); Divider(); VStack(spacing:0) {
            TerminalStrip(closing:.constant(nil))
            if let selected=tabs.sessions.first(where:{$0.id.uuidString == tabs.selected}) {
                SearchWorkspace(primary:selected,search:tabs.search)
            }
        }}.environmentObject(tabs).environmentObject(tabs.transfers)
         .environment(\.colorScheme,Appearance.shared.theme.isLight ? .light : .dark)
         .foregroundStyle(Ink.white).background(Ink.canvas)
    }
}
class TestWindow:NSWindow {override var canBecomeKey:Bool {true}}
@main @MainActor enum QA {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        signal(SIGPIPE,SIG_IGN)
        Task { @MainActor in
            do { try await run(app); exit(0) } catch {print("ERROR",error);exit(1)}
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+(CommandLine.arguments.contains("--soak") ? 180 : 60)){exit(3)}
        app.run()
    }
    static func run(_ app:NSApplication) async throws {
        let home=ProcessInfo.processInfo.environment["HOME"]!
        guard home.contains("build/native-check.") else {exit(10)}
        let defaults=UserDefaults.standard
        for (key,val) in ["terminalTheme":"Workspace","terminalSize":14,"terminalHeight":1.2,"terminalBlink":false,"terminalFont":"Hack Nerd Font"] as [String:Any] {defaults.set(val,forKey:key)}
        let theme:WorkspaceTheme=CommandLine.arguments.last=="Porcelain" ? .porcelain : .carbon
        Appearance.shared.select(theme)
        app.appearance=NSAppearance(named:theme.isLight ? .aqua : .darkAqua)
        let switcher=ProjectSwitcher();let tabs=switcher.active
        tabs.open(path:home+"/Projects/store",studio:true)
        let s=tabs.sessions.first!
        defer {tabs.sessions.forEach{$0.stop()}}
        let win=TestWindow(contentRect:NSRect(x:0,y:0,width:1200,height:760),styleMask:[.borderless],backing:.buffered,defer:false)
        tabs.selectTerminal(s)
        let host=NSHostingView(rootView:SampleWorkspace(tabs:tabs).environmentObject(tabs).environmentObject(tabs.transfers))
        win.contentView=host;win.center();win.orderFrontRegardless();win.makeKey();app.activate(ignoringOtherApps:true)
        func wait(_ ms:Int)async throws {try await Task.sleep(for:.milliseconds(ms))}
        func check(_ ok:Bool,_ label:String)throws {
            guard ok else { throw Failure("FAIL "+label) }
            print("PASS",label)
        }
        try await wait(1200)
        guard let v=s.native else {throw Failure("missing native view")}
        try check(v.isUsingMetalRenderer,v.renderError ?? "Metal active")
        win.makeFirstResponder(v)
        v.drawMetalFrameNow()
        try check(win.isKeyWindow && v.window === win && s.hasOutput,"focused shell")
        func rows()->[String] {v.terminalStateSnapshot().visibleRows.map(\.text)}
        // Dispatch actual key events through the window so we catch focus traversal
        // and input-method interception as well as errors in the bundled profile.
        func key(_ code:UInt16,_ chars:String,_ flags:NSEvent.ModifierFlags = []) async throws {
            let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
                timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,
                characters:chars,charactersIgnoringModifiers:chars,isARepeat:false,keyCode:code)!
            win.sendEvent(event)
            try await wait(180)
            try check(win.firstResponder === v,"Studio keeps focus after key \(code)")
        }
        func expectLine(_ text:String) async throws {
            for _ in 0..<40 {
                if rows().contains(where:{ $0.contains(text) }) { return }
                try await wait(50)
            }
            throw Failure("Missing "+text+" in "+rows().filter { !$0.isEmpty }.joined(separator:" | "))
        }
        let directory = URL(fileURLWithPath:home+"/Projects/store")
        for file in ["report-A.txt","report-B.txt"] {
            try Data().write(to:directory.appendingPathComponent(file))
        }
        try check(NativeStudio.revealable("report-A.txt:12:2",in:directory.path)?.lastPathComponent == "report-A.txt","local file links")
        let shortcut = directory.appendingPathComponent("escape.txt")
        try FileManager.default.createSymbolicLink(at:shortcut,withDestinationURL:URL(fileURLWithPath:home+"/.zshrc"))
        defer { try? FileManager.default.removeItem(at:shortcut) }
        for bad in ["../worker/file","escape.txt","https://example.org","file:///etc/hosts","/etc/hosts","file:bad","a\nb"] {
            try check(NativeStudio.revealable(bad,in:directory.path)==nil,"reject unsafe or external path")
        }
        try check(NativeStudio.isStatusReply(Array("\u{1b}[2;10R".utf8)[...])
                  && !NativeStudio.isStatusReply(Array("\u{1b}[2;10R\n".utf8)[...])
                  && !NativeStudio.isStatusReply(Array("\u{1b}]52;a".utf8)[...]),"terminal reply allowlist")
        v.send(txt:"print -r -- report-")
        try await wait(150)
        try await key(48,"\t")
        try await expectLine("print -r -- report-A.txt")
        try await key(48,"\t")
        try await expectLine("print -r -- report-B.txt")
        try await key(48,"\u{19}",.shift)
        try await expectLine("print -r -- report-A.txt")
        try await key(36,"\r")
        try check(!rows().contains(where:{$0.hasPrefix("report-A.txt")}),"menu accepts without running")
        v.send(txt:"\r")
        try await expectLine("report-A.txt")
        try await wait(180)
        v.send(txt:"print -r -- DIFFERENT\rprint -r -- rep")
        try await wait(250)
        try await key(126,"\u{f700}",[.function,.numericPad])
        try await key(36,"\r")
        try check(rows().filter{$0.hasPrefix("report-A.txt")}.count == 2,"prefix history skips unrelated commands")
        v.send(txt:"print -r -- report-")
        try await wait(120)
        try await key(48,"\t")
        try await expectLine("report-B.txt")
        v.send(txt:"\u{7}cancelled\r")
        try await wait(200)
        try check(rows().contains(where:{$0.hasPrefix("report-cancelled")}),"cancel restores original input")
        v.send(txt:"\u{12}DIFFERENT")
        try await wait(180)
        v.send(txt:"\r")
        try await wait(200)
        try check(rows().filter{$0.hasPrefix("DIFFERENT")}.count == 2,"reverse history search")
        for file in ["report-A.txt","report-B.txt"] {
            try FileManager.default.removeItem(at:directory.appendingPathComponent(file))
        }
        let r=NSRange(location:NSNotFound,length:0)
        let sample="日本語 বাংলা প্রযুক্তি বিশ্ব 👩🏽‍💻 e\u{301}"
        v.setMarkedText("に",selectedRange:NSRange(location:1,length:0),replacementRange:r)
        try check(v.hasMarkedText(),"IME composition")
        v.insertText(NSAttributedString(string:"print -r -- '"+sample+"'"),replacementRange:r)
        try check(!v.hasMarkedText(),"IME commit")
        v.send(txt:"\r")
        try await wait(400)
        v.setMarkedText("discarded",selectedRange:NSRange(location:9,length:0),replacementRange:r)
        v.unmarkText()
        try check(!v.hasMarkedText() && !rows().joined().contains("discarded"),"composition canceled")
        try check(rows().contains(where:{$0.trimmingCharacters(in:.whitespaces)==sample}),"multilingual output")
        try check(v.find("日本語",backward:false,sensitive:true) && v.getSelection()=="日本語","wide selection")
        let range=v.accessibilitySelectedTextRange()
        try check(v.accessibilityRole() == .textArea && v.accessibilitySelectedText()=="日本語" && v.accessibilityString(for:range)=="日本語" && v.accessibilityNumberOfCharacters()==(v.accessibilityValue() as? String)?.utf16.count,"accessibility text and range")
        guard let row=rows().firstIndex(of:sample) else { throw Failure("missing sample") }
        v.setSelectionRange(start:.init(col:0,row:row),end:.init(col:6,row:row))
        let second=v.accessibilitySelectedTextRange()
        try check(v.accessibilityLine(for:second.location)==row && v.accessibilityString(for:second)=="日本語","repeated selection at actual row")
        v.selectNone()
        let longSample=String(repeating:"A",count:150)+"東京"
        v.render(Data(("\r\n"+longSample+"\r\n").utf8))
        let columns=v.terminalStateSnapshot().dimensions.cols
        guard let start=rows().firstIndex(where:{$0.hasPrefix("AAAAA")}) else { throw Failure("wrapped row missing") }
        v.setSelectionRange(start:.init(col:0,row:start),end:.init(col:154%columns,row:start+154/columns))
        try check(v.getSelection()==longSample,"wrapped selection with wide ending")
        v.selectNone()
        func reviewPaste(_ text:String,approve:Bool) async throws {
            guard win.isKeyWindow, win.attachedSheet==nil, !s.hasPendingPasteReview else { throw Failure("no focused terminal before review") }
            v.pasteString(text)
            for _ in 0..<80 {
                if win.attachedSheet?.isVisible==true && s.hasPendingPasteReview { break }
                try await wait(25)
            }
            guard let sheet=win.attachedSheet,sheet.isVisible,s.hasPendingPasteReview else { throw Failure("missing paste review") }
            try await wait(350)
            win.endSheet(sheet,returnCode:approve ? .alertSecondButtonReturn : .alertFirstButtonReturn)
            for _ in 0..<120 {
                if !s.hasPendingPasteReview,win.attachedSheet==nil,win.isKeyWindow { return }
                try await wait(25)
            }
            throw Failure("paste review did not return keyboard focus")
        }
        for unsafe in ["print NEVER_EXECUTE\n","print \u{1b}[201~NEVER_EXECUTE"] {
            try await reviewPaste(unsafe,approve:false)
            try await wait(150)
            try check(!rows().joined().contains("NEVER_EXECUTE"),"canceled paste")
        }
        try await reviewPaste("print -r -- SAFE\u{1b}''TEXT",approve:true)
        try await wait(150)
        v.send(txt:"\r")
        try await wait(250)
        try check(rows().contains(where:{$0.hasPrefix("SAFETEXT")}),"approved paste strips escape")
        v.pasteString("print -r -- PASTE''OK")
        v.send(txt:"\r")
        try await wait(400)
        try check(rows().contains(where:{$0.hasPrefix("PASTEOK")}),"single-line paste")
        try check(v.selectSemanticCommandOutput() && v.getSelection()?.contains("PASTEOK")==true,"command output selection")

        v.selectNone()
        tabs.draftTarget=s.id
        try check(s.insert("print -r -- COMPOSE''OK"),"Compose insert")
        tabs.draftTarget=nil
        try await wait(200)
        try check(!rows().contains(where:{$0.hasPrefix("COMPOSEOK")}),"no auto-run")
        v.send(txt:"\r")
        try await wait(250)
        try check(rows().contains(where:{$0.hasPrefix("COMPOSEOK")}),"Compose reached shell")
        tabs.search.open()
        tabs.search.edit("COMPOSEOK")
        try await wait(400)
        try check(tabs.search.results.count==1,"workspace search in native shell")
        tabs.search.close()
        try await wait(300)
        if CommandLine.arguments.contains("--soak") {
            let line = "\u{1b}[36m16:30:00\u{1b}[0m GET /orders    200   12ms\r\n"
            let data = Data(String(repeating:line,count:500).utf8)
            var samples = [UInt64]()
            for batch in 1...1200 {
                autoreleasepool { v.render(data) }
                try await wait(20)
                if batch % 200 == 0 {
                    var usage = rusage()
                    getrusage(RUSAGE_SELF,&usage)
                    samples.append(UInt64(usage.ru_maxrss))
                    print("lines",batch*500,"peak RSS bytes",usage.ru_maxrss)
                }
            }
            try check(samples.last! <= samples[1]+64*1024*1024,"bounded peak growth after 200k lines")
            v.send(txt:"print -r -- LIVE''AGAIN\r")
            try await expectLine("LIVEAGAIN")
        }
        if CommandLine.arguments.contains("--roundtrip") {
            if CommandLine.arguments.contains("--grid80") {
                v.resize(cols:80,rows:24)
                try await wait(120)
                let grid=v.terminalStateSnapshot().dimensions
                try check(grid.cols == 80 && grid.rows == 24,"80×24 comparison grid")
            }
            for i in 0..<3 {
                let path=home+"/result-"+String(i)+".json"
                if FileManager.default.fileExists(atPath:path) { try FileManager.default.removeItem(atPath:path) }
                v.send(txt:"/usr/bin/python3 -I ../../response.py ../../result-"+String(i)+".json\r")
                for _ in 0..<200 {
                    if FileManager.default.fileExists(atPath:path) { break }
                    try await wait(50)
                }
                let data=try Data(contentsOf:URL(fileURLWithPath:path))
                if CommandLine.arguments.contains("--grid80") {
                    let grid=v.terminalStateSnapshot().dimensions
                    try check(grid.cols == 80 && grid.rows == 24,"stable benchmark grid")
                }
                print("PTY round trip",String(decoding:data,as:UTF8.self))
            }
        }
        var timings=[Double]()
        for i in 0..<45 {
            let bytes=Data("\r\nframe \(i)".utf8)
            let start=CACurrentMediaTime()
            v.render(bytes)
            v.drawMetalFrameNow()
            if i>=5 { timings.append((CACurrentMediaTime()-start)*1000) }
            try await wait(16)
        }
        let sorted=timings.sorted()
        print("40 one-line feed and Metal draw calls, ms median",sorted[19],"p95",sorted[37])
        guard CommandLine.arguments.contains("--capture"),#available(macOS 14.4,*) else { return }
        let target=URL(fileURLWithPath:home+"/Projects/store")
        try FileManager.default.createDirectory(at:target.appendingPathComponent("logs"),withIntermediateDirectories:true)
        let log="""
        12:14:02   request   ord_4182   invoice queued
        12:14:03   worker    ord_4182   timeout after 5s
        12:14:08   worker    ord_4182   retry 1 of 3
        12:14:09   mail      ord_4182   delivered
        """
        try (log+"\n").write(to:target.appendingPathComponent("logs/worker.log"),atomically:true,encoding:.utf8)
        v.send(txt:"clear\r")
        try await wait(350)
        v.send(txt:"ls -1 logs\r")
        try await wait(250)
        v.send(txt:"tail -n 4 logs/worker.log\r")
        try await wait(450)
        v.send(txt:"grep delivered logs/worker.log\r")
        try await wait(300)
        v.send(txt:"gi")
        try await wait(650)
        v.drawMetalFrameNow()
        guard let window=try await SCShareableContent.currentProcess.windows.first(where:{$0.windowID==win.windowNumber}) else {throw Failure("no fixture window")}
        let config=SCStreamConfiguration()
        config.width=2400; config.height=1520; config.showsCursor=false; config.ignoreShadowsSingleWindow=true
        let shot=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:window),configuration:config)
        let file=URL(fileURLWithPath:"build/studio"+(theme.isLight ? "-light" : "")+".png")
        try NSBitmapImageRep(cgImage:shot).representation(using:.png,properties:[:])!.write(to:file)
        print("Captured",file.lastPathComponent)
        // Exercise the actual standard local renderer beside native Studio.
        let phrase="আমি বাংলায় কথা বলি। প্রযুক্তি, পরীক্ষা ও বিশ্ব"
        try (phrase+"\n").write(to:target.appendingPathComponent("bangla.txt"),atomically:true,encoding:.utf8)
        v.send(txt:"\u{15}clear\r")
        try await wait(300)
        v.send(txt:"cat bangla.txt\r")
        try await wait(300)
        try check(rows().contains(phrase),"Bangla conjuncts through Studio PTY")
        tabs.open(path:target.path,beside:s,studio:false)
        guard let local=tabs.sessions.last,local !== s,!local.usesNative else {throw Failure("standard local pane")}
        tabs.selectTerminal(local)
        for _ in 0..<80 {
            if local.started && local.hasOutput && local.surface.window === win { break }
            try await wait(100)
        }
        try check(local.started && local.hasOutput,"standard local shell")
        win.orderFrontRegardless()
        win.makeKey()
        app.activate(ignoringOtherApps:true)
        try await wait(300)
        tabs.selectTerminal(local)
        try await wait(250)
        try check(v.window === win && local.surface.window === win && v.bounds.width > 100 && local.surface.bounds.width > 100,"live split surfaces")
        try check(win.isKeyWindow && tabs.search.acceptsKeys(local),"split keyboard focus")
        local.receiveInput("clear\r",paste:false,reply:false,bracketed:false,unsafe:false)
        try await wait(200)
        local.receiveInput("cat bangla.txt\r",paste:false,reply:false,bracketed:false,unsafe:false)
        try await wait(600)
        local.receiveInput("caffeinate -t 4\r",paste:false,reply:false,bracketed:false,unsafe:false)
        for _ in 0..<32 {
            if local.displayedJob?.name=="caffeinate" { break }
            try await wait(80)
        }
        let joined=try await local.web.evaluateJavaScript("""
        Array.from(document.querySelectorAll('.xterm-rows [lang=bn]')).map(span=>span.textContent).join(' ')
        """) as? String
        try check(!s.readingHistory,"live edge after splitting")
        v.drawMetalFrameNow()
        try await wait(300)
        let split=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:window),configuration:config)
        let splitFile=URL(fileURLWithPath:"build/panes"+(theme.isLight ? "-light" : "")+".png")
        try NSBitmapImageRep(cgImage:split).representation(using:.png,properties:[:])!.write(to:splitFile)
        try check(joined?.contains("প্রযুক্তি")==true,"Bangla web shaping")
        try check(local.displayedJob?.name=="caffeinate","foreground coffee icon")
    }
}
