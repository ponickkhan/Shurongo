import SwiftUI
import AppKit
import ScreenCaptureKit
import AVFoundation
@available(macOS 15.0,*)
private final class FilmOutput:NSObject,SCRecordingOutputDelegate {
    private let state=NSLock()
    private var done=false
    var finished:Bool{state.withLock{done}}
    func recordingOutputDidFinishRecording(_ recordingOutput:SCRecordingOutput){
        state.withLock{done=true}
    }
    func recordingOutput(_ recordingOutput:SCRecordingOutput,didFailWithError error:Error){
        print("Recording error",error.localizedDescription)
    }
}

@MainActor func exercise(_ hub:Hub,_ life:Lifecycle)async{
    func require(_ value:Bool,_ message:String)throws{
        if !value {throw Issue.message("FAIL "+message+" "+hub.error)}
        print("PASS "+message);fflush(stdout)
    }
    func wait(_ n:UInt64)async{try? await Task.sleep(nanoseconds:n*1_000_000)}
    func capture(_ win:NSWindow,_ file:String)async throws{
        guard #available(macOS 14.4,*),let window=try await SCShareableContent.currentProcess.windows.first(where:{Int($0.windowID)==win.windowNumber}) else {throw Issue.message("No sample window")}
        let config=SCStreamConfiguration()
        config.width=Int(win.frame.width*2);config.height=Int(win.frame.height*2);config.showsCursor=false;config.ignoreShadowsSingleWindow=true
        let shot=try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:window),configuration:config)
        let path=URL(fileURLWithPath:args.last!).appendingPathComponent(file+".png")
        try NSBitmapImageRep(cgImage:shot).representation(using:.png,properties:[:])!.write(to:path)
    }
    func check()async throws{
        hub.validate()
        for _ in 0..<1800 where hub.checking{await wait(100)}
        try require(hub.outcome != nil,"received Git rehearsal results")
    }
    do{
        await wait(850)
        try require(tools.available && !hub.missingTools && !hub.tabs.isEmpty && tools.git.hasPrefix(Bundle.main.bundlePath+"/"),"bundled Git and native runtime prepare tasks without a host toolchain")
        guard let setupWindow=NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}) else{throw Issue.message("No setup window")}
        if args.contains("--studio-film"){
            guard testing,root.lastPathComponent.hasPrefix("studio-test-"),hub.tabs.count==5,
                  hub.tabs.map(\.id)==["checkout","retries","shipping","receipt","export"] else{
                throw Issue.message("The walkthrough requires the disposable Parcel fixture.")
            }
            let win=setupWindow
            func frame(_ name:String,_ pause:UInt64=550)async throws{
                await wait(pause)
                try await capture(win,name)
                if let sheet=win.attachedSheet{try await capture(sheet,name+"Panel")}
                print("Captured "+name);fflush(stdout)
            }
            let order=hub.tabs[0],shipping=hub.tabs[2],export=hub.tabs[4]
            if args.contains("--studio-motion"){
                guard #available(macOS 15.0,*),let own=try await SCShareableContent.currentProcess.windows.first(where:{Int($0.windowID)==win.windowNumber}) else{throw Issue.message("Preview window unavailable")}
                let config=SCStreamConfiguration()
                config.width=Int(win.frame.width*2);config.height=Int(win.frame.height*2)
                config.showsCursor=false;config.capturesAudio=false;config.ignoreShadowsSingleWindow=true
                config.minimumFrameInterval=CMTime(value:1,timescale:30)
                let stream=SCStream(filter:SCContentFilter(desktopIndependentWindow:own),configuration:config,delegate:nil)
                let dest=SCRecordingOutputConfiguration()
                dest.outputURL=URL(fileURLWithPath:args.last!).appendingPathComponent("Workspace.mp4")
                dest.outputFileType = .mp4;dest.videoCodecType = .h264
                guard !files.fileExists(atPath:dest.outputURL.path) else{throw Issue.message("Use an empty output folder.")}
                let delegate=FilmOutput()
                let recording=SCRecordingOutput(configuration:dest,delegate:delegate)
                hub.visibleTerminal=false;hub.chatVisible=false;hub.open(order)
                order.tree=true;order.openFile("src/checkout.py",mode:.source)
                await wait(650)
                try stream.addRecordingOutput(recording)
                try await stream.startCapture()
                await wait(850)
                order.splitEditor(.right,path:"tests/test_checkout.py")
                await wait(1550)
                order.editLayout{$0.join()};order.openFile("src/checkout.py",mode:.source)
                hub.chatVisible=true
                await wait(940)
                order.attachments=[try Attachment.load(order.dir.appendingPathComponent("src/checkout.py"))]
                await wait(420)
                for (i,k) in "Where is the order total calculated?".enumerated(){
                    order.question.append(k)
                    await wait([42,59,38,65,53,97][i%6])
                }
                await wait(850)
                try await frame("Context",80)
                let peer=hub.tabs[1]
                hub.open(peer);peer.tree=true;peer.openFile("src/queue.py",mode:.source)
                await wait(1100)
                hub.open(order);await wait(1060)
                try require(order.question.hasSuffix("calculated?") && peer.question.isEmpty,"task switch keeps the draft")
                hub.chatVisible=false;hub.visibleTerminal=true
                await wait(650)
                guard let terminal=order.terminal,order.dir.deletingLastPathComponent().standardizedFileURL==root.standardizedFileURL else{throw Issue.message("Sample shell required")}
                for k in "git branch --show-current"{terminal.send(txt:String(k));await wait(57)}
                terminal.send(txt:"\r")
                await wait(980)
                hub.visibleTerminal=false
                order.splitEditor(.right,path:"tests/test_checkout.py")
                await wait(660)
                try await frame("Pair",60)
                hub.gitOpen=true
                await wait(1330)
                hub.gitOpen=false
                await wait(740)
                try await stream.stopCapture()
                for _ in 0..<80 where !delegate.finished{await wait(80)}
                try require(delegate.finished,"finalized own-window recording")
                hub.pathTimer?.invalidate();hub.tabs.forEach{$0.stopShells()}
                try files.removeItem(at:root)
                print("PASS Studio walkthrough");fflush(stdout);exit(0)
            }
            hub.visibleTerminal=false;hub.chatVisible=true;hub.open(order)
            order.tree=true;order.openFile("src/checkout.py",mode:.source)
            try await frame("Studio",900)
            order.attachments=[try Attachment.load(order.dir.appendingPathComponent("src/checkout.py"))]
            for (i,word) in ["Which"," orders"," qualify"," for"," free"," shipping?"].enumerated(){
                order.question+=word
                try await frame("Ask\(i)",160)
            }
            hub.chatVisible=false
            hub.open(shipping);shipping.tree=true
            shipping.openFile("src/shipping.py",mode:.source)
            try await frame("Shipping")
            shipping.splitEditor(.right,path:"tests/test_checkout.py")
            try await frame("Split")
            hub.open(export);export.tree=true
            let path="tests/test_export.py"
            export.openFile("src/export.py",mode:.source)
            export.splitEditor(.right,path:path)
            try await frame("Export")
            hub.inspecting=true
            try await frame("Tasks",760)
            try await check()
            try require(hub.outcome!.checks.values.allSatisfy{$0.ok} && !hub.outcome!.ok && Set(hub.outcome!.pair)==["shipping","export"],"independent tasks pass, shipping and export fail together")
            try await frame("Conflict")
            hub.inspecting=false;await wait(500)
            hub.reviewPage=2;hub.reviewing=true
            try await frame("Evidence",820)
            hub.reviewing=false;await wait(550)
            export.openFile(path,mode:.source)
            export.checkpoint("Before updating the shipping expectation")
            export.draft=export.draft.replacingOccurrences(of:", 5000)",with:", 5450)")
            try require(export.draft.contains(", 5450)"),"expected total includes shipping")
            try await frame("Fix")
            try export.saveAll()
            export.saved.after="shipping";hub.sync()
            hub.inspecting=true
            try await frame("Order",760)
            try await check()
            try require(hub.outcome!.ok && hub.outcome!.regression?.ok==true && hub.outcome!.log.contains("Ran 7 tests"),"seven combined tests and original suite passed")
            try await frame("Success",700)
            hub.inspecting=false;await wait(500)
            hub.reviewPage=2;hub.reviewing=true
            try await frame("Tests",820)
            hub.reviewPage=0;try await frame("Review")
            hub.reviewPage=4;try await frame("Decision")
            hub.reviewing=false;await wait(450)
            hub.open(order);hub.chatVisible=true
            try await frame("Return")
            hub.pathTimer?.invalidate();hub.tabs.forEach{$0.stopShells()}
            try files.removeItem(at:root)
            print("PASS Studio walkthrough");fflush(stdout);exit(0)
        }
        if args.contains("--verify-multi-file"){
            await wait(650)
            guard tools.available else{throw Issue.message("Incomplete Studio app bundle.")}
            try await verifyEditors(hub,window:setupWindow,capture:capture)
            try await verifyLocalFolder(life,window:setupWindow,capture:capture)
            hub.pathTimer?.invalidate();hub.tabs.forEach{$0.stopShells()}
            if root.lastPathComponent.hasPrefix("studio-test-"){try? files.removeItem(at:root)}
            print("PASS Studio multi-file workspace");fflush(stdout);exit(0)
        }
        try await capture(setupWindow,"WorkspaceReady")
        if let source=ProcessInfo.processInfo.environment["STUDIO_CHECK_PROJECT"]{
            try await checkRepository(life,source,setupWindow,capture)
            hub.tabs.forEach{$0.terminal?.terminate()}
            await wait(450)
            if root.lastPathComponent.hasPrefix("studio-test-"){try files.removeItem(at:root)}
            exit(0)
        }
        try require(hub.tabs.count==5 && hub.tabs.allSatisfy{$0.currentBranch==$0.saved.info.branch},"5 branches")
        let initial=hub.tabs
        for task in initial{
            let raw=try run(tools.git,["status","--porcelain=v1","-uall"],task.dir)
            let paths=String(decoding:raw,as:UTF8.self).split(separator:"\n").map{String($0.dropFirst(3))}.sorted()
            try require(paths==task.changed,"Git agrees with file list for "+task.id)
        }
        let s=initial[0]
        for task in initial{hub.open(task);await wait(160)}
        hub.open(s)
        await wait(900)
        try require(initial.allSatisfy{$0.terminal?.process.running==true},"5 live shell processes")
        let rows=s.terminal!.terminalStateSnapshot().visibleRows.map(\.text)
        print(rows.prefix(6))
        try require(rows.contains{$0.contains("checkout.py")},"PTY status in original tab")
        let report=try run(s.dir.appendingPathComponent("task-status").path,[],s.dir)
        try require(String(decoding:report,as:UTF8.self).contains("test_checkout.py"),"agent status report")
        _=try run(s.dir.appendingPathComponent("task-status").path,["claim","src/checkout.py"],s.dir)
        hub.refreshClaims()
        try require(hub.claims["src/checkout.py"]==s.id,"claim visible in Tasks")
        try require(!hub.allows(initial[3],for:s),"cycle rejected")
        guard let win=NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}) else{throw Issue.message("No visible workspace window")}
        try await checkExplorer(hub,s,win,capture)
        try await productChecks(hub,s,win,capture)
        if ProcessInfo.processInfo.environment["STUDIO_FILES_ONLY"]=="1"{
            hub.tabs.forEach{$0.terminal?.terminate()}
            await wait(300)
            if root.lastPathComponent.hasPrefix("studio-test-"){try? files.removeItem(at:root)}
            exit(0)
        }
        s.question="What happens when a coupon exceeds the subtotal?"
        hub.open(initial[1]);hub.open(s)
        try require(!s.question.isEmpty && initial[1].question.isEmpty,"draft survives switching sessions and stays private")
        await wait(350)
        s.attachments=[try Attachment.load(s.dir.appendingPathComponent("src/checkout.py"))]
        await wait(450)
        try await capture(win,"ReviewStudioChat")
        s.saved.chatProvider="Claude Code"
        hub.accounts[s.provider] = .login
        await wait(380)
        try await capture(win,"ReviewStudioLogin")
        hub.accounts[s.provider] = .ready
        s.saved.chatProvider="Codex"
        s.attachments=[]
        hub.creating=true
        await wait(650)
        try await capture(win,"ReviewStudioSetup")
        hub.creating=false
        await wait(550)
        hub.setupFlow = .graph
        hub.creating=true
        await wait(660)
        try await capture(win,"ReviewStudioGraph")
        hub.creating=false
        await wait(550)
        hub.setupFlow = .swarm
        hub.creating=true
        await wait(650)
        try await capture(win,"ReviewStudioSwarm")
        hub.creating=false
        await wait(550)
        for (i,item) in initial.enumerated(){
            item.saved.chatProvider=agentNames[i%2]
            item.question="Test prompt for "+item.id
            hub.send(item,simulate:true)
        }
        try require(initial.allSatisfy{$0.speaking},"five simultaneous simulated requests")
        for _ in 0..<80 where hub.chatting{await wait(100)}
        try require(initial.allSatisfy{$0.messages.last?.reply=="First answer"},"both CLI adapters capture final replies using local stand-ins")
        try require(s.prior("Claude Code").isEmpty && !s.prior("Codex").contains("retries"),"no transfer of provider or task history")
        s.question="Follow-up request"
        hub.send(s,simulate:true)
        for _ in 0..<80 where hub.chatting{await wait(100)}
        try require(s.messages.last?.reply=="Follow-up verified","prior turn included in follow-up")
        let copy=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:stateFile))
        try require(copy.sessions[0].messages?.last?.reply=="Follow-up verified","conversation persisted to disk")
        for item in initial{item.saved.messages=nil;item.unread=false}
        hub.sync()
        hub.inspecting=true
        await wait(650)
        try await check()
        try require(hub.outcome!.checks.values.allSatisfy{$0.ok} && !hub.outcome!.ok && Set(hub.outcome!.pair)==["shipping","export"],"five pass with dependencies, shipping and export fail together")
        await wait(600)
        try await capture(win,"ReviewStudioTasks")
        hub.inspecting=false
        await wait(430)
        hub.reviewPage=2
        hub.reviewing=true
        await wait(600)
        try await capture(win,"Evidence")
        hub.reviewPage=0
        await wait(430)
        try await capture(win,"Review")
        hub.reviewing=false
        await wait(420)
        let e=initial[4]
        hub.open(e)
        e.checkpoint("Before changing the export expectation")
        let point=e.saved.points!.last!
        e.setReview()
        try require(e.reviewed(e.file),"review recorded")
        e.select(e.file,edit:true)
        e.draft=e.draft.replacingOccurrences(of:", 5000)",with:", 5450)")
        try e.save()
        try require(e.unseen.contains(e.file) && hub.outcome==nil,"review and check invalidated")
        e.saved.after="shipping";hub.sync()
        let big=e.dir.appendingPathComponent("docs/generated")
        try files.createDirectory(at:big,withIntermediateDirectories:true)
        for n in 1...350{
            try "Record \(n)\n".write(to:big.appendingPathComponent("record-\(n).md"),atomically:true,encoding:.utf8)
        }
        e.refreshFiles();hub.sync()
        try require(hub.editCount==361 && e.inventory.status.count==352,"350 additional files discovered in Git and review")
        try require(hub.reviewGroups(.shared,query:"").flatMap{$0.paths}.count==2,"shared filter finds the two sides of the overlap")
        try require(hub.reviewGroups(.all,query:"record-347").first?.paths==["docs/generated/record-347.md"],"path filter isolates a single match")
        try require(hub.reviewGroups(.tests,query:"").allSatisfy{$0.paths.allSatisfy{$0.hasPrefix("tests/")}},"test filter excludes generated documentation")
        try require(!hub.canAccept,"failed or stale checks cannot be approved")
        try await check()
        try require(hub.outcome!.ok && hub.outcome!.log.contains("Ran 7 tests"),"combined 7 tests passed")
        try require(hub.outcome!.regression?.ok==true && hub.book.history.count==2,"original tests survived, two runs in history")
        try require(hub.canAccept && hub.pendingReview==361,"passing revision can be confirmed without individual clicks")
        hub.reviewPage=0;hub.reviewing=true
        await wait(650)
        try await capture(win,"LargeReview")
        hub.reviewing=false;await wait(520)
        let before=hub.pendingReview
        var rejected=false
        do{try hub.decide(true,confirming:"stale")}catch{rejected=true}
        try require(rejected && hub.currentDecision != "Approved","confirmation rejects a mismatched revision")
        hub.book.objective="A $50 order includes a $4.50 shipping fee."
        try hub.decide(true,confirming:hub.revision)
        try require(hub.currentDecision=="Approved" && hub.pendingReview==before,"whole revision approval does not mark any file")
        try require(hub.summary().contains("361 changes without individual review marks"),"summary distinguishes file marks from revision approval")
        hub.reviewPage=4;hub.reviewing=true
        await wait(580)
        try await capture(win,"Decision")
        hub.reviewPage=1;await wait(450)
        try await capture(win,"Timeline")
        try require(hub.currentDecision=="Approved","approval survives switching review pages")
        hub.reviewPage=3
        hub.rehearse()
        for _ in 0..<450 where hub.rehearsing{await wait(100)}
        try require(hub.book.rehearsals.first?.ready==true,"disposable HTTP service restart and cleanup verified")
        await wait(370)
        try await capture(win,"Infrastructure")
        hub.reviewing=false;await wait(410)
        let record=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:stateFile))
        try require(record.books?["sample"]?.decision=="Approved" && record.books?["sample"]?.rehearsals.count==1,"decision and recovery receipt persisted")
        e.select(e.file,edit:true);e.draft+="\n# New work\n";try e.save()
        try require(hub.currentDecision != "Approved" && !hub.canAccept && hub.outcome==nil,"edit invalidates approval and test status")
        let extra=e.dir.appendingPathComponent("not-in-snapshot.bin")
        try Data([1]).write(to:extra)
        try require(!e.scopeMatches,"Git-only file prevents sign-off")
        try files.removeItem(at:extra)
        let original=readFiles(e.dir)
        try hub.fork(point)
        try require(hub.active!.live==point.content && readFiles(e.dir)==original,"restore in a new worktree leaves original untouched")
        hub.dispatch((1...5).map{"Work item \($0)"},client:"Terminal")
        for _ in 0..<110 where hub.inBatch{await wait(100)}
        await wait(650)
        try require(hub.tabs.count==11 && hub.tabs.suffix(5).allSatisfy{$0.terminal?.process.running==true && !$0.head.isEmpty},"batch created 5 new terminal tasks")
        let saved=try JSONDecoder().decode(Workspace.self,from:Data(contentsOf:stateFile))
        try require(saved.sessions.count==11 && saved.sessions[4].after=="shipping","persistent dependencies and tasks")
        hub.dispatch(practiceTasks,client:"Practice",automatic:true)
        for _ in 0..<1800 where hub.inBatch{await wait(100)}
        try require(hub.batch.count==5 && hub.outcome?.ok==true,"offline loop combined checks")
        try require(hub.claims.isEmpty,"old file reservations excluded")
        let retried=hub.batch.filter{$0.saved.activity.contains(where:{$0.action=="Retrying"})}
        try require(retried.map{$0.saved.info.title}==["Reward points"],"only failed points task retried")
        await wait(700)
        try await capture(win,"ReviewStudioRun")
        hub.inspecting=false
        try await workflowTests(hub,Array(hub.tabs.suffix(5)))
        hub.tabs.forEach{$0.terminal?.terminate()}
        await wait(300)
        if root.lastPathComponent.hasPrefix("studio-test-"){try? files.removeItem(at:root)}
        exit(0)
    }catch{
        print(error.localizedDescription)
        hub.tabs.forEach{$0.terminal?.terminate()}
        exit(1)
    }
}
