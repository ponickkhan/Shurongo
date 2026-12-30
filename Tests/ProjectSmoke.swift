import AppKit
import CryptoKit

@MainActor private final class OriginalWindowDelegate:NSObject,NSWindowDelegate {
    func windowShouldClose(_ sender:NSWindow) -> Bool { false }
    func windowWillResize(_ sender:NSWindow,to size:NSSize) -> NSSize { NSSize(width:800,height:600) }
}

@main struct ProjectSmoke {
    @MainActor static func checkSwitching(_ store:ProjectStore,_ project:Project) throws {
        _ = NSApplication.shared
        let native = NSWindow(contentRect:NSRect(x:0,y:0,width:800,height:600),styleMask:.borderless,backing:.buffered,defer:false)
        let original = OriginalWindowDelegate()
        let guardClose = WorkspaceCloseGuard()
        guardClose.original = original
        native.delegate = guardClose
        precondition(native.delegate?.windowShouldClose?(native) == false)
        precondition(native.delegate?.windowWillResize?(native,to:NSSize(width:400,height:400)) == NSSize(width:800,height:600))
        native.delegate = nil
        print("PASS window close guard forwards resizing and respects the original close veto")
        let window = ProjectSwitcher(store:store)
        let general = window.active
        let onlyFiles = Project(name:"Exports",folders:project.folders)
        try store.save(onlyFiles)
        window.mount(initial:nil)
        guardClose.projects = window
        general.hostSearch = "local work"
        general.selected = "Projects"
        window.open(project.id)
        let first = window.active
        let worker = first.sessions[1]
        precondition(first !== general && !general.isForeground && first.search.active(first.sessions[0]) === worker)
        precondition(first.sessions.allSatisfy { !$0.started && !$0.canEndSSH } && first.projectFolders == project.folders)
        precondition(first.selected == "Project details" && store.isOpen(project.id))
        first.showProjectTab(worker)
        precondition(first.selected == first.sessions[0].id.uuidString && first.search.selectedPane === worker)
        first.selected = "Projects"
        window.open(onlyFiles.id)
        let files = window.active
        precondition(files.selected == "Project details" && files.sessions.isEmpty)
        precondition(files.transfers !== first.transfers && files.left !== first.left)
        files.right.location = Location(path:"/tmp")
        files.right.filter = "draft"
        let old = files.currentFileTab
        files.right.selection = [Data([1])]
        let second = files.newFileTab()
        precondition(files.fileTabs.count == 2 && files.currentFileTab === second && files.transfers.rightward)
        second.left.filter = "invoices"
        second.right.location = Location(provider:.s3,path:"exports/",bucket:"sample")
        let pending = FileTab()
        let locked = SavedConnection(name:"Test S3",location:Location(provider:.s3,path:"",bucket:"archive"),hasKeys:true)
        var subfolder = locked
        subfolder.location.path = "reports/"
        files.openFiles(subfolder,in:pending.right,opening:pending,source:.file(locked))
        precondition(files.unlock?.matches(locked) == true)
        var changed = locked
        changed.location.endpoint = "https://replacement.invalid"
        precondition(files.unlock?.matches(changed) == false)
        precondition(files.unlock?.opening === pending && files.unlock?.pane === pending.right)
        files.unlock = nil
        precondition(files.currentFileTab === second && files.fileTabs.count == 2 && !pending.right.visited)
        precondition(second.right.location.bucket == "sample")
        print("PASS cancelling staged S3 unlock leaves existing file tabs and destinations unchanged")
        let third = files.newFileTab()
        precondition(files.filePanes.count == 6 && files.left !== second.left)
        files.selectFileTab(old)
        precondition(!files.transfers.rightward && files.right.filter == "draft")
        files.closeFileTab(third)
        files.selectFileTab(third)
        precondition(files.currentFileTab === old && files.fileTabs.count == 2)
        files.selected = "Files"
        files.transfers.busy = true
        files.railVisible = false
        for _ in 0..<20 {
            window.open(project.id)
            precondition(window.active === first && first.sessions[1] === worker && !first.railVisible)
            precondition(first.stacked && first.search.selectedPane === worker && first.partner(worker) === first.sessions[0])
            precondition(first.isForeground && !files.isForeground && files.transfers.busy && !files.transfers.stop)
            window.open(onlyFiles.id)
            precondition(window.active === files && files.selected == "Files" && !files.transfers.rightward)
            precondition(files.right.location.path == "/tmp" && files.right.filter == "draft")
        }
        files.selectFileTab(second)
        precondition(files.left.filter == "invoices" && files.right.location.bucket == "sample")
        files.closeFileTab(second)
        precondition(files.currentFileTab === old && second.right.location.provider == .local)
        precondition(files.transfers.busy && !files.transfers.stop && !files.transfers.rightward)
        files.closeFileTab(old)
        precondition(files.fileTabs.count == 1 && files.right.filter == "draft")
        print("PASS independent file tabs, retained filters and direction, closing one leaves active transfers alone")
        precondition(window.work.count == 3 && AppDelegate.workspaces.object(forKey:first) === first.transfers)
        let separate = ProjectSwitcher(store:store)
        separate.mount(initial:project.id)
        precondition(separate.active !== first && separate.active.sessions[1] !== worker)
        do { try store.delete(project.id); fatalError("Deleted an open project") } catch is Failure {}
        var revised = project
        revised.tunnels = []
        revised.folders.removeFirst()
        try store.save(revised)
        for open in [first,separate.active] {
            precondition(open.projectFolders == revised.folders && open.projectTunnels.isEmpty)
            open.openProjectFolder(project.folders[0])
            precondition(open.issue != nil && !open.left.visited && !open.right.visited && open.unlock == nil)
            open.issue = nil
        }
        precondition(first.sessions[1] === worker && !worker.started)
        try store.save(project)
        precondition(first.projectTunnels == project.tunnels && separate.active.projectFolders == project.folders)
        print("PASS overview, secondary pane, live file and tunnel shortcuts in two windows, stale shortcut rejection")
        window.requestClose(files)
        precondition(window.closing === files && window.active === files && !files.transfers.stop)
        window.closing = nil
        window.home()
        precondition(window.active === general && general.selected == "Connections" && general.hostSearch == "local work")
        precondition(window.windowWarnings.count == 1 && window.windowWarnings[0].contains("Exports"))
        window.requestClose(files)
        window.close(files)
        precondition(files.transfers.stop && window.active === general && window.find(onlyFiles.id) == nil)
        precondition(AppDelegate.workspaces.object(forKey:files) == nil && store.find(onlyFiles.id) != nil)
        window.open(project.id)
        window.requestClose(first)
        precondition(window.active === general && window.find(project.id) == nil && separate.active.sessions.count == 3)
        precondition(separate.active.isForeground && !first.isForeground)
        precondition(store.isOpen(project.id))
        do { try store.delete(project.id); fatalError("Deleted a project still open elsewhere") } catch is Failure {}
        window.open(onlyFiles.id)
        precondition(window.active.selected == "Project details")
        window.requestClose(window.active)
        precondition(window.active === general && general.selected == "Projects" && !store.isOpen(onlyFiles.id))
        window.shutdown()
        separate.shutdown()
        precondition(!store.isOpen(project.id) && store.find(project.id) == project)
        print("PASS closing from overview returns to library and preserves saved layout, delete protection extends to other windows")
        try store.delete(onlyFiles.id)
        print("PASS 20 in-window switches, split identity, Files, transfer direction, closure and independent windows")
    }
    @MainActor static func checkFolderQueue() throws {
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:root,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:root) }
        let mac = Location(path:root.path)
        try mac.makeFolder("server")
        try mac.makeFolder("out")
        let source = Location(provider:.sftp,account:"fixture.invalid",path:mac.child("server"))
        let dest = mac.entering("out")
        try source.makeFolder("Reports")
        let body = Data("fixture".utf8)
        try body.write(to:URL(fileURLWithPath:source.child("Reports/one.txt")))
        try body.write(to:URL(fileURLWithPath:source.child("two.txt")))
        let rows = try source.list()
        let plan = TransferPlan(items:rows,from:source,to:dest,existing:[],rightward:true)
        let manifest = try FolderManifest.scan(rows,from:source,to:dest,control:ListingControl())
        let ticket = try TransferTicket(plan,manifest.jobs)
        var display = TransferBoard.Row(id:plan.id,project:nil,verb:plan.verb,count:manifest.jobs.count,
                                        ticket:ticket,state:.running,speed:1)
        precondition(display.detail.contains("0 of 3 items") && display.detail.contains("14s left"))
        display.speed = 0.1
        precondition(display.detail.contains("~3m left"))
        display.progress.message = "Checking saved progress"
        precondition(!display.detail.contains("/s") && !display.detail.contains("left"))
        display.progress.message = ""
        display.state = .paused
        precondition(!display.detail.contains("/s") && !display.detail.contains("left"))
        print("PASS transfer details show copy speed and ETA only during active payload transfer")
        // A different process creates this directory between review and execution.
        try dest.makeFolder("Reports")
        let browser = Browser(root.path), queue = Transfers()
        browser.rows = rows
        browser.selectItems()
        precondition(browser.chosen.count == 2)
        func waitForQueue() {
            let limit = Date().addingTimeInterval(10)
            while queue.busy && limit.timeIntervalSinceNow > 0 {
                RunLoop.main.run(until:Date().addingTimeInterval(0.01))
            }
            precondition(!queue.busy)
        }
        queue.start(plan,jobs:manifest.jobs,target:browser)
        let competing = Transfers()
        competing.start(plan,jobs:manifest.jobs,target:browser)
        precondition(!competing.busy && TransferBoard.shared.rows[plan.id]?.owner === queue)
        precondition(queue.reservedNames(at:dest).count == 2)
        waitForQueue()
        precondition(queue.retries.count == 1 && queue.retries[0].jobs.count == 2)
        precondition(!fm.fileExists(atPath:dest.child("Reports/one.txt")))
        let finished = LocalVersion(dest.child("two.txt"))
        precondition(finished != nil)
        try fm.removeItem(atPath:dest.child("Reports"))
        let retry = queue.retries[0]
        queue.start(retry.plan,jobs:retry.jobs,target:browser)
        waitForQueue()
        let downloaded = try Data(contentsOf:URL(fileURLWithPath:dest.child("Reports/one.txt")))
        precondition(downloaded == body && queue.failures.isEmpty && queue.retries.isEmpty)
        precondition(LocalVersion(dest.child("two.txt")) == finished)
        precondition(TransferBoard.shared.rows[plan.id]?.state == .complete)
        print("PASS dashboard rejects a second owner and shows one completed batch")
        print("PASS queue blocks children on directory conflict, continues siblings and retries only failed items")
    }

    @MainActor static func checkFileActions() throws {
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at:scratch,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:scratch); S3Client.fixtureTransport = nil }
        func rejects(_ block:()throws->Void) {
            do { try block(); fatalError("Expected file operation to be refused") } catch {}
        }
        let local = Location(path:scratch.path)
        let remote = Location(provider:.sftp,account:"fixture.invalid",path:scratch.path)
        func file(_ name:String,_ text:String = "sample") throws {
            try Data(text.utf8).write(to:scratch.appendingPathComponent(name))
        }
        func action(_ folder:Location,_ kind:FileAction.Kind,_ names:[String]) throws -> FileAction {
            let entries = try folder.list().filter { names.contains($0.name) }
            precondition(entries.count == names.count)
            return FileAction(kind:kind,location:folder,items:entries)
        }
        try file("one")
        try file("two")
        let rename = try action(local,.rename,["one"])
        let initial = try rename.review()
        for invalid in ["","..","../test","bad\nname","two",".shurongo-stage.partial"] {
            rejects { try rename.apply(initial,name:invalid) }
        }
        try rename.apply(initial,name:"new name.txt")
        let removal = try action(local,.remove,["new name.txt","two"])
        let selected = try removal.review()
        try file("two","replacement")
        rejects { try removal.apply(selected,moveToTrash:{ _ in fatalError("Stale trash request") }) }
        let refreshed = try action(local,.remove,["new name.txt","two"])
        var trash = Set<String>()
        try refreshed.apply(refreshed.review(),moveToTrash:{ trash.insert($0.lastPathComponent) })
        precondition(trash == ["new name.txt","two"])
        try local.makeFolder("before")
        let folder = try action(local,.rename,["before"])
        try folder.apply(folder.review(),name:"after")
        precondition(fm.fileExists(atPath:local.child("after")))
        print("PASS local exclusive rename, folder rename, safe names, simulated multi-item Trash and stale selection refusal")

        let change = try action(remote,.rename,["new name.txt"])
        let prior = try change.review()
        rejects { try change.apply(prior,name:"two") }
        try change.apply(prior,name:"renamed")
        try file("after/child")
        try file("after/.hidden")
        let renameTree = try action(remote,.rename,["after"])
        try renameTree.apply(renameTree.review(),name:"folder")
        let remove = try action(remote,.remove,["renamed","folder"])
        let tree = try remove.review()
        precondition(tree.nodes.count == 4)
        try file("folder/child","new content")
        rejects { try remove.apply(tree) }
        precondition(fm.fileExists(atPath:local.child("renamed")))
        try file("folder/.shurongo-test.partial")
        rejects { _ = try action(remote,.remove,["folder"]).review() }
        try fm.removeItem(atPath:local.child("folder/.shurongo-test.partial"))
        try fm.createSymbolicLink(atPath:local.child("folder/link"),withDestinationPath:local.child("two"))
        rejects { _ = try action(remote,.remove,["folder"]).review() }
        try fm.removeItem(atPath:local.child("folder/link"))
        let clean = try action(remote,.remove,["renamed","folder"])
        try clean.apply(clean.review())
        let left = try remote.list()
        precondition(left.map(\.name) == ["two"])
        print("PASS SFTP rename and recursive delete with hidden files, collision, link, partial and stale-tree refusal")

        // A paused download protects the original on the server and a differently
        // named local copy. A second, moved upload still has a hidden partial.
        let board = TransferBoard()
        let out = local.entering("out")
        try local.makeFolder("out")
        try out.makeFolder("Sample copy 2")
        try out.makeFolder("Sample")
        let names = ["Sample","Sample copy","Sample copy test","Sample other"]
        for name in names { try local.makeFolder(name) }
        try file("Sample/large.bin")
        try file("Sample copy/one")
        try file("Sample copy test/!keep")
        try file("Sample copy test/.shurongo-active.partial")
        let job = CopyItem(entry:Entry("large.bin",false,6),target:"large.bin",
                           sourceParents:["Sample"],targetParents:["Sample copy 2"])
        let plan = TransferPlan(items:[Entry("Sample",true)],from:remote,to:out,existing:[],rightward:false)
        let ticket = try TransferTicket(plan,[job])
        board.rows[plan.id] = TransferBoard.Row(id:plan.id,project:nil,verb:"Download",count:1,ticket:ticket,state:.paused)
        let localBatch = try action(out,.remove,["Sample","Sample copy 2"])
        let localPreview = try localBatch.preview(keeping:board.protectedItems(localBatch))
        precondition(localPreview.kept[Entry("Sample copy 2",true).id] == "Download · Destination")
        var moved = [String]()
        try localPreview.request.apply(localPreview.review,moveToTrash:{ moved.append($0.lastPathComponent) })
        precondition(moved == ["Sample"])
        let group = try action(remote,.remove,names)
        let conflicts = try board.protectedItems(group)
        precondition(conflicts.count == 1 && conflicts[Entry("Sample",true).id] == "Download · Source")
        var unrelated = remote
        unrelated.account = "different.invalid"
        let otherMatches = try board.protectedItems(FileAction(kind:.remove,location:unrelated,items:group.items))
        precondition(otherMatches.isEmpty)
        let preview = try group.preview(keeping:conflicts)
        precondition(preview.foundPartial && preview.kept.count == 2)
        precondition(Set(preview.request.items.map(\.name)) == ["Sample copy","Sample other"])
        precondition(preview.review.nodes.count == 3)
        let allLocked = try action(remote,.remove,["Sample","Sample copy test"])
        let locked = try allLocked.preview(keeping:board.protectedItems(allLocked))
        precondition(locked.request.items.isEmpty && locked.review.nodes.isEmpty)
        rejects { try locked.request.apply(locked.review) }
        board.rows[plan.id]?.state = .complete
        let finished = try board.protectedItems(group)
        precondition(finished.isEmpty)
        // Finishing the download after review must not expand the deletion.
        try preview.request.apply(preview.review)
        precondition(!fm.fileExists(atPath:local.child("Sample copy")))
        precondition(!fm.fileExists(atPath:local.child("Sample other")))
        for name in ["Sample/large.bin","Sample copy test/!keep","Sample copy test/.shurongo-active.partial"] {
            precondition(fm.fileExists(atPath:local.child(name)))
        }
        print("PASS mixed multi-folder removal protects transfer roots, moved partials and their siblings, with exact confirmation scope")

        let upload = TransferPlan(items:[Entry("Sample",true)],from:local,to:remote,existing:[],rightward:true)
        let sending = try TransferTicket(upload,[job])
        let records = scratch.appendingPathComponent("records")
        do {
            let journal = try TransferJournal(upload.id,root:records,create:true)
            try journal.save(sending)
            rejects { try journal.unlockUploadSource() }
            try journal.markCleanup()
            precondition(!journal.sourceUnlocked)
            rejects { _ = try TransferJournal(upload.id,root:records) }
            try journal.unlockUploadSource()
            try journal.markCleanup() // Retry must preserve the original consent.
        }
        let saved = try TransferJournal.discover(records).0
        precondition(saved.count == 1 && saved[0].cleanup && saved[0].sourceUnlocked)
        let sourceAction = try action(local,.remove,["Sample"])
        let destinationAction = FileAction(kind:.remove,location:remote,items:[Entry("Sample copy 2",true)])
        board.rows[upload.id] = TransferBoard.Row(id:upload.id,project:nil,verb:"Upload",count:1,ticket:sending,state:.cleanup)
        let before = try board.protectedItems(sourceAction)
        precondition(before.values.first == TransferBoard.uploadCleanupReason)
        board.rows[upload.id]?.sourceUnlocked = saved[0].sourceUnlocked
        let after = try sourceAction.preview(keeping:board.protectedItems(sourceAction))
        var released = [String]()
        try after.request.apply(after.review,moveToTrash:{ released.append($0.lastPathComponent) })
        let remoteLocks = try board.protectedItems(destinationAction)
        precondition(released == ["Sample"] && remoteLocks.count == 1)
        for state in [TransferBoard.State.running,.preparing,.queued,.paused,.review,.stopped] {
            board.rows[upload.id]?.state = state
            let locks = try board.protectedItems(sourceAction)
            precondition(locks.count == 1)
        }
        board.rows[upload.id]?.state = .cleanup
        let otherUpload = TransferPlan(items:upload.items,from:local,to:remote,existing:[],rightward:true)
        board.rows[otherUpload.id] = TransferBoard.Row(id:otherUpload.id,project:nil,verb:"Upload",count:1,
            ticket:try TransferTicket(otherUpload,[job]),state:.paused)
        let overlapping = try board.protectedItems(sourceAction)
        precondition(overlapping.count == 1)
        board.rows[otherUpload.id] = nil
        board.rows[upload.id] = nil
        do {
            let download = try TransferJournal(ticket.id,root:records,create:true)
            try download.save(ticket)
            try download.markCleanup()
            rejects { try download.unlockUploadSource() }
            rejects { try download.archiveUploadCleanup() }
            let dest = out.entering("Sample copy 2")
            var receipt = TransferPoint()
            receipt.phase = .partial
            receipt.localParent = try DirectoryIdentity(dest.path)
            let name = dest.child(receipt.stageName)
            try Data([1,2]).write(to:URL(fileURLWithPath:name))
            receipt.localStage = LocalVersion(name)
            receipt.confirmed = 2
            try download.save(receipt,for:job)
            try file("out/Sample copy 2/finished")
            let exact = try action(out,.remove,["Sample copy 2"])
            board.rows[plan.id]?.state = .cleanup
            precondition(board.downloadBlocking(exact)?.id == plan.id && board.downloadBlocking(localBatch) == nil)
            board.rows[plan.id]?.state = .running
            precondition(board.downloadBlocking(exact) == nil)
            board.rows[plan.id]?.state = .cleanup
            try fm.moveItem(atPath:name,toPath:name+".saved")
            try fm.createSymbolicLink(atPath:name,withDestinationPath:dest.child("finished"))
            rejects { try download.discardDownload() }
            try fm.removeItem(atPath:name)
            try Data([1,2]).write(to:URL(fileURLWithPath:name))
            rejects { try download.discardDownload() }
            try fm.removeItem(atPath:name)
            try fm.moveItem(atPath:name+".saved",toPath:name)
            try download.discardDownload()
            board.rows[plan.id] = nil
            precondition(!fm.fileExists(atPath:name) && fm.fileExists(atPath:dest.child("finished")))
            let fresh = try exact.afterDownloadRemoval()
            let reviewed = try fresh.preview(keeping:board.protectedItems(fresh))
            var trashed = [String]()
            try reviewed.request.apply(reviewed.review,moveToTrash:{ trashed.append($0.lastPathComponent) })
            precondition(trashed == ["Sample copy 2"])
        }
        do {
            let old = try TransferJournal(upload.id,root:records)
            rejects { try old.discardDownload() }
            try old.archiveUploadCleanup()
        }
        let remaining = try TransferJournal.discover(records)
        precondition(remaining.0.isEmpty && remaining.1 == 0 && fm.fileExists(atPath:local.child("Sample/large.bin")))
        print("PASS offline removal, exact folder scope, symlink and replacement refusal, fresh Trash review and upload archive")
        print("PASS offline SFTP unlock, simulated Trash, restart, retry, overlapping jobs and destination protection")

        let cloud = Location(provider:.s3,path:"files/",bucket:"test-bucket",endpoint:"https://folders.invalid",
                             credentials:SessionKeys(access:"sample",secret:"sample",token:""))
        let object = Entry("one #1.txt",false,6,tag:"\"source\"")
        let move = FileAction(kind:.rename,location:cloud,items:[object])
        var methods = [String]()
        var mode = "ok"
        S3Client.fixtureTransport = { request,_ in
            let method = request.httpMethod!
            methods.append(method)
            switch method {
            case "PUT":
                precondition(request.value(forHTTPHeaderField:"If-None-Match") == "*")
                precondition(request.value(forHTTPHeaderField:"x-amz-copy-source-if-match") == object.tag)
                precondition(request.value(forHTTPHeaderField:"x-amz-copy-source") == "/test-bucket/files/one%20%231.txt")
                let xml = mode == "error" ? "<Error><Code>Denied</Code></Error>" : "<CopyObjectResult><ETag>&quot;new&quot;</ETag></CopyObjectResult>"
                return AWSReply(status:mode == "exists" ? 412 : 200,data:Data(xml.utf8),region:nil,tag:nil)
            case "HEAD":
                precondition(request.value(forHTTPHeaderField:"If-Match") == "\"new\"")
                return AWSReply(status:200,data:Data(),region:nil,tag:"\"new\"",length:mode == "short" ? 3 : 6)
            case "DELETE":
                precondition(request.value(forHTTPHeaderField:"If-Match") == object.tag)
                precondition(request.url?.path.hasSuffix("one #1.txt") == true)
                if mode == "denied" {
                    return AWSReply(status:403,data:Data("<Error><Code>AccessDenied</Code></Error>".utf8),region:nil,tag:nil)
                }
                return AWSReply(status:mode == "changed" ? 412 : 204,data:Data(),region:nil,tag:nil)
            default: fatalError("Unexpected request")
            }
        }
        let submit = try move.review()
        for failure in ["exists","error","short","changed"] {
            mode = failure
            methods = []
            rejects { try move.apply(submit,name:"new.txt") }
            if failure != "changed" { precondition(!methods.contains("DELETE")) }
        }
        mode = "denied"
        do { try move.apply(submit,name:"new.txt"); fatalError("Source removal was denied") }
        catch let issue as S3RequestFailure {
            precondition(issue.explanation.contains("copy succeeded") && issue.diagnostic == "DeleteObject · HTTP 403 · AccessDenied")
        }
        mode = "ok"
        methods = []
        try move.apply(submit,name:"new.txt")
        precondition(methods == ["PUT","HEAD","DELETE"])
        let delete = FileAction(kind:.remove,location:cloud,items:[object])
        methods = []
        try delete.apply(delete.review())
        precondition(methods == ["DELETE"])
        let prefix = Entry("folder",true)
        rejects { _ = try FileAction(kind:.rename,location:cloud,items:[prefix]).review() }
        print("PASS conditional S3 object rename and delete, conflict, embedded error, size, source change and prefix guards")
        try checkS3Removal(cloud,object,prefix)
    }

    private static func checkS3Removal(_ cloud:Location,_ object:Entry,_ folder:Entry) throws {
        func rejects(_ work:()throws->Void) {
            do { try work(); fatalError("Expected refusal") } catch {}
        }
        var aws = cloud
        aws.endpoint = nil
        precondition(aws.allowsChange(.remove,items:[folder,object]) && !aws.allowsChange(.rename,items:[folder]))
        precondition(!cloud.allowsChange(.remove,items:[folder]))
        aws.bucket = ""
        precondition(!aws.allowsChange(.remove,items:[folder]))
        rejects { try FileAction(kind:.remove,location:aws,items:[folder]).validate() }
        var mode = "ok",deleted = [String]()
        let prefix = "files/folder/"
        let operation = FileAction(kind:.remove,location:cloud,items:[folder,object])
        S3Client.fixtureTransport = { request,_ in
            let url = request.url!
            if request.httpMethod == "DELETE" {
                let path = url.path(percentEncoded:false)
                precondition(request.value(forHTTPHeaderField:"If-Match") == (path.hasSuffix("one #1.txt") ? object.tag : "\"v1\""))
                deleted.append(path)
                if mode == "denied" && deleted.count == 2 {
                    return AWSReply(status:403,data:Data("<Error><Code>AccessDenied</Code></Error>".utf8),region:nil,tag:nil)
                }
                return AWSReply(status:mode == "changed" ? 412 : 204,data:Data(),region:nil,tag:nil)
            }
            precondition(request.httpMethod == "GET")
            let query = url.query ?? ""
            precondition(query.contains("prefix=files%2Ffolder%2F") && !query.contains("delimiter="))
            let second = query.contains("continuation-token=next%2B")
            var keys = second ? [prefix+"nested/.env",prefix+"বাংলা +.txt"] : [prefix]
            if second {
                switch mode {
                case "outside": keys.append("files/folder-copy/other")
                case "duplicate": keys.append(prefix)
                case "added": keys.append(prefix+"extra")
                case "partial": keys.append(prefix+".shurongo-test.partial")
                case "dot": keys.append(prefix+"../outside")
                default: break
                }
            }
            let tag = mode == "stale" ? "\"v2\"" : "\"v1\""
            let contents = keys.map { key in
                "<Contents><Key>\(Signing.escape(key))</Key><Size>0</Size><ETag>\(tag)</ETag></Contents>"
            }.joined()
            let token = second || mode == "missing" ? "" : "<NextContinuationToken>next+</NextContinuationToken>"
            let xml = """
            <ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
            <EncodingType>url</EncodingType><Prefix>files%2Ffolder%2F</Prefix>
            <KeyCount>\(keys.count)</KeyCount><IsTruncated>\(!second)</IsTruncated>\(token)\(contents)
            </ListBucketResult>
            """
            return AWSReply(status:200,data:Data(xml.utf8),region:nil,tag:nil)
        }
        let review = try operation.review()
        precondition(review.nodes.count == 4 && deleted.isEmpty)
        for test in ["missing","outside","duplicate","added","stale","partial","dot"] {
            mode = test
            rejects { try operation.apply(review) }
            precondition(deleted.isEmpty)
        }
        mode = "changed"
        rejects { try operation.apply(review) }
        precondition(deleted.count == 1)
        mode = "denied"
        deleted = []
        do { try operation.apply(review); fatalError("Continued past a denial") }
        catch let issue as S3RequestFailure {
            precondition(deleted.count == 2 && issue.explanation.contains("Removed 1 of 4"))
            precondition(issue.diagnostic == "DeleteObject · HTTP 403 · AccessDenied")
        }
        print("PASS S3 denied delete during rename and partial batch retains context without copying file paths")
        mode = "ok"
        deleted = []
        let stop = ListingControl()
        rejects { try operation.apply(review,control:stop,progress:{ _ in stop.cancel() }) }
        precondition(deleted.count == 1)
        deleted = []
        try operation.apply(review)
        precondition(deleted == ["/test-bucket/files/folder/বাংলা +.txt","/test-bucket/files/folder/nested/.env",
                                 "/test-bucket/files/folder/","/test-bucket/files/one #1.txt"])
        print("PASS S3 folder review, hidden objects, markers, mixed selection, paging, changed keys, prefix boundaries and Stop")
    }

    @MainActor static func checkTunnelPanel() throws {
        let host = Host(name:"Test",address:"fixture.invalid")
        let web = Tunnel(hostID:host.id,name:"Dashboard",rule:Forward(listen:"18080",port:"8080"),database:false,pinned:true)
        let other = Tunnel(hostID:host.id,name:"Database")
        typealias Control = TunnelPanelState.Action
        precondition(Control.start.switchValue == false && Control.stop.switchValue == true)
        precondition([Control.retry,.open,.stopping].allSatisfy { $0.switchValue == nil })
        print("PASS tunnel switches keep retry, sign-in and stopping separate")
        let manager = TunnelManager(),panel = TunnelPanelState(manager)
        manager.saved = { [web,other] }
        manager.hosts = { [host] }
        manager.portStatus = { _ in .free }
        manager.recordUse = { _ in }
        var launches = 0
        manager.launch = { _,background in
            precondition(background)
            launches += 1
            return try SSHRun(fixture:{ ["/bin/sh","-c","printf %s "+$0+"; exec /bin/sleep 10"] })
        }
        func wait(_ test:()->Bool) {
            let deadline = Date().addingTimeInterval(3)
            while !test() && Date() < deadline { RunLoop.main.run(until:Date().addingTimeInterval(0.01)) }
            precondition(test())
        }
        panel.reload()
        precondition(panel.entries == [web])
        var shown:UUID?
        func act(_ action:TunnelPanelState.Action,_ run:TunnelRun?) {
            panel.perform(action,tunnel:web,run:run) { shown = $0 }
        }
        act(.start,nil)
        act(.start,nil)
        wait { manager.runs[web.id]?.running == true }
        let first = manager.runs[web.id]!
        precondition(first.owner == nil && launches == 1 && TunnelPanelState.action(first) == .stop)
        act(.stop,first)
        wait { !manager.busy }
        act(.start,nil)
        wait { manager.runs[web.id]?.running == true }
        act(.stop,first)
        precondition(manager.active(web.id) && launches == 2)
        act(.stop,manager.runs[web.id])
        wait { !manager.busy }
        manager.portStatus = { _ in .busy }
        act(.start,nil)
        let busy = manager.runs[web.id]!
        precondition(TunnelPanelState.action(busy) == .retry)
        manager.portStatus = { _ in .free }
        manager.launch = { _,_ in try SSHRun(fixture:{ _ in ["/bin/sh","-c","echo 'Host key verification failed'; exit 1"] }) }
        act(.retry,busy)
        wait { manager.runs[web.id]?.attention == .trust }
        precondition(TunnelPanelState.action(manager.runs[web.id]) == .open)
        act(.open,manager.runs[web.id])
        precondition(shown == web.id && !manager.busy)
        manager.quit()
        print("PASS quick tunnel start, stop, stale click protection, retry and host review without interactive background login")

        precondition(TunnelPanelState.webURL(web)?.absoluteString == "http://127.0.0.1:18080/")
        var rule = web
        rule.rule.port = "443"
        precondition(TunnelPanelState.webURL(rule)?.absoluteString == "https://127.0.0.1:18080/")
        for kind in [Forward.Kind.remote,.dynamic] {
            rule.rule.kind = kind
            precondition(TunnelPanelState.webURL(rule) == nil)
        }
        rule = web
        rule.rule.listen = "80/other"
        precondition(TunnelPanelState.webURL(rule) == nil && TunnelPanelState.webURL(other) == nil)
        for event in [TunnelEvent.connected,.interrupted,.restored,.stopped] {
            precondition(TunnelAlertMode.off.message(for:event) == nil && TunnelAlertMode.issues.message(for:event) == nil)
            precondition(TunnelAlertMode.all.message(for:event) != nil)
        }
        precondition(TunnelAlertMode.off.message(for:.attention(.login)) == nil)
        precondition(TunnelAlertMode.issues.message(for:.attention(.port)) == TunnelIssue.port.rawValue)
        print("PASS web shortcuts use local ports only and tunnel alerts respect off, attention and all changes")
    }

    #if OLONGHON_WORKSPACE
    // Run the actual fixed shell and awk locally with both executables replaced.
    // No host, live process list or Supervisor installation is needed.
    static func checkHorizonFallback() throws {
        let snapshot = """
        100 1 S supervisord /usr/bin/python3 /usr/bin/supervisord
        101 100 S php8.2 /usr/bin/php8.2 /app/artisan horizon
        102 101 S php /bin/php artisan horizon:supervisor
        103 102 R php php /app/artisan horizon:work private
        104 101 S php8.3 php8.3 -d memory_limit=64M artisan horizon:supervisor
        105 100 Z php php artisan horizon
        106 100 T php php artisan horizon
        107 100 S php php artisan horizon:status
        108 100 S other echo php artisan horizon
        109 133 S php php artisan horizon:work unrelated
        110 133 S php php artisan horizon:supervisor
        111 110 S php php artisan horizon:work unrelated
        """
        func run(_ status:String,_ code:Int,_ rows:String)throws ->String {
            let command = HorizonStatus.command
                .replacingOccurrences(of:"/usr/bin/supervisorctl",with:"/bin/sh")
                .replacingOccurrences(of:"/usr/local/bin/supervisorctl",with:"/bin/sh")
                .replacingOccurrences(of:#"report=$("$ctl" status 2>&1)"#,with:"report=$(printf '%s' '\(status)'; exit \(code))")
                .replacingOccurrences(of:"/usr/bin/ps -ww -eo pid=,ppid=,stat=,comm=,args=",with:"printf '%s\\n' '\(rows)'")
            precondition(!command.contains("/usr/bin/ps") && !command.contains("supervisorctl") && !command.contains("sudo"))
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(fileURLWithPath:"/bin/sh")
            process.arguments = ["-c",command]
            process.standardOutput = pipe
            try process.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
            return String(decoding:bytes,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        }
        let denied = try run("error: PermissionError [Errno 13] Permission denied",4,snapshot)
        precondition(denied == "HORIZON_SNAPSHOT 1 1 2 1")
        let summary = try HorizonStatus.summary(Data(denied.utf8))
        precondition(summary.contains("Horizon is running") && summary.contains("denied") && !summary.contains("private"))
        let normal = try run("horizon RUNNING pid 76",0,snapshot)
        let stopped = try run("horizon STOPPED Permission denied",3,snapshot)
        let missing = try run("connection refused",4,snapshot)
        precondition(normal == "horizon RUNNING pid 76" && stopped.hasPrefix("horizon STOPPED") && missing == "SUPERVISOR_UNAVAILABLE")
        let absent = try run("EACCES",4,"223 1 S php php artisan horizon:work")
        let unknown = try HorizonStatus.summary(Data(absent.utf8))
        precondition(unknown.contains("unknown") && !unknown.contains("running"))
        for invalid in ["0 0 1 1","1 2 1 1","1 1 0 3","1 1 3 -1","1 1 1 3 extra","1 1 2 3\ninjected"] {
            precondition((try? HorizonStatus.summary(Data(("HORIZON_SNAPSHOT "+invalid).utf8))) == nil)
        }
        print("PASS denied Supervisor access uses only filtered Horizon process counts, unrelated or absent processes never confirm health")
    }

    @MainActor static func checkAgentConnections() throws {
        let suite = "AgentRepairTests."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = ProjectStore(defaults:prefs)
        let a = Host(name:"API",address:"ops@api.invalid")
        let b = Host(name:"Queue",address:"ops@queue.invalid",keyPath:"/sample/key",environment:.production)
        var moved = b
        moved.address = "ops@new.invalid"
        let project = Project(name:"Repair",terminals:[.ssh(.ssh(a)),.ssh(.ssh(b)),.ssh(.ssh(a))])
        let other = Project(name:"Other",terminals:[.ssh(.ssh(a))])
        try store.save(project)
        try store.save(other)
        func resolve(_ project:Project,_ hosts:[Host])->ResourceCatalog {
            ResourceCatalog.resolve(project,.init(hosts:hosts,files:[],tunnels:[]),defaults:prefs)
        }
        let initial = resolve(project,[a,moved])
        precondition(initial.hosts.isEmpty && initial.issues.map(\.title) == ["API","Queue"])
        let issue = initial.issues[0]
        precondition(issue.reason.contains("environment") && issue.reason.contains("SSH key"))
        precondition(initial.issues[1].reason.contains("changed"))
        precondition(resolve(project,[a]).issues.last?.host == nil)
        precondition(resolve(project,[a,b,b]).issues.last?.reason.contains("Duplicate") == true)
        var fixed = a
        fixed.keyPath = "/sample/key"
        fixed.environment = .staging
        var broken = fixed
        broken.identityID = UUID()
        broken.forwarding = Forward(listen:"8080",port:"80")
        broken.port = "65536"
        let issues = AgentSSHProblem.requirements(broken,identities:[])
        precondition(issues.count == 3 && issues[0].contains("removed"))
        var conflict = fixed
        conflict.address = b.address
        let clash = Project(name:"Conflict",terminals:[.ssh(.ssh(conflict)),.ssh(.ssh(b))])
        let blocked = resolve(clash,[conflict,b])
        precondition(blocked.hosts.isEmpty && blocked.issues.count == 2)
        let many = (0...64).map { Host(address:"server\($0).invalid",keyPath:"/sample/key",environment:.staging) }
        let full = resolve(Project(name:"Limit",terminals:many.map { .ssh(.ssh($0)) }),many)
        precondition(full.hosts.isEmpty && full.issues.count == 65)
        let saved = try JSONEncoder().encode([a,moved])
        prefs.set(saved,forKey:"savedHosts.v1")
        precondition((try? store.repairAgentSSH(issue,project:project,updated:broken)) == nil)
        precondition(prefs.data(forKey:"savedHosts.v1") == saved && store.find(project.id) == project)
        let next = try store.repairAgentSSH(issue,project:project,updated:fixed)
        precondition(next.terminals == [.ssh(.ssh(fixed)),.ssh(.ssh(b)),.ssh(.ssh(fixed))])
        precondition(store.find(other.id) == other && resolve(other,[fixed]).hosts.isEmpty)
        precondition((try? store.repairAgentSSH(initial.issues[1],project:project,updated:moved)) == nil)
        let final = try store.repairAgentSSH(initial.issues[1],project:next,updated:moved)
        let hosts = try JSONDecoder().decode([Host].self,from:prefs.data(forKey:"savedHosts.v1")!)
        precondition(hosts == [fixed,moved] && resolve(final,hosts).issues.isEmpty)
        let target = resolve(final,hosts).hosts[1]
        let metrics = ResourceBinding(target:target,action:.server_metrics)
        var permission = InvestigationPolicy()
        precondition(permission[metrics.tool] == .block && metrics.tool.ReadOnly)
        var monitorRules = ResourcePolicy(routes:[target.route])
        permission.resources=monitorRules
        precondition(permission[metrics.tool] == .ask)
        monitorRules[.production,.server_metrics] = .allow
        precondition(monitorRules[.production,.server_metrics] == .allow)
        monitorRules[.production,.disk] = .ask
        precondition(monitorRules[.production,.server_metrics] == .ask)
        monitorRules[.production,.disk] = .block
        precondition(monitorRules[.production,.server_metrics] == .block)
        let request = #"{"target":"\#(target.alias)","action":"server_metrics"}"#
        precondition((try? metrics.command(request)) == ServerMetrics.command)
        precondition((try? metrics.command(String(request.dropLast()) + #","command":"ps"}"#)) == nil)
        let header="V1 12.25 8000 2000 10000 4000 5500 65536 200\n"
        let row="104 php-fpm 125.25 10240\n"
        let valid=try ServerMetrics(Data((header+row).utf8))
        precondition(valid.cpu==12.25 && valid.memoryPercent==25 && valid.diskPercent==40 && valid.diskAvailable==5500)
        precondition(valid.incoming==65536 && valid.outgoing==200 && valid.processes.first?.cpu==125.25)
        let mixed = "5 db 0 6000\n7 app 25 100\n3 api 25 200\n"
        let sample = try ServerMetrics(Data((header+mixed).utf8))
        precondition(sample.processes.map(\.id)==[3,7,5])
        precondition(sample.report.contains("Top six visible processes by RSS"))
        let overflow = (1...13).map { "\($0) app 1 100\n" }.joined()
        precondition((try? ServerMetrics(Data((header+overflow).utf8))) == nil)
        let report=try metrics.filtered(Data((header+row).utf8))
        precondition(report.contains("104 php-fpm") && report.contains("65536") && report.utf8.count<4096)
        for malformed in ["", header+row+row,header+"1 php --password 1 10\n",header+"1 php 0 10",header+"1 bad/name 1 1\n",header+"1 php nan 3\n",header+"1 php 5 -1\n",header+String(repeating:row,count:15),"V1 0 1 2 1 0 0 0 0\n","V1 101 80 0 2 1 1 0 0\n","V1 1 80 1 1 1 1 0 0\n"] {
            precondition((try? metrics.filtered(Data(malformed.utf8))) == nil)
        }
        print("PASS server metrics, snapshot bounds, per-core CPU, malformed data, target and disk permissions")
        let binding = ResourceBinding(target:target,action:.horizon_status)
        var rules = ResourcePolicy(routes:[resolve(project,[a,b]).hosts[0].route])
        var policy = InvestigationPolicy()
        policy.resources = rules
        precondition(policy[binding.tool] == .block && binding.tool.ReadOnly)
        rules.routes.insert(target.route)
        for mode in [InvestigationRule.allow,.ask,.block] {
            rules[.production,.service_status] = mode
            policy.resources = rules
            precondition(policy[binding.tool] == mode)
        }
        let args = #"{"target":"\#(target.alias)","action":"horizon_status"}"#
        precondition((try? binding.command(args)) == HorizonStatus.command)
        precondition((try? binding.command(String(args.dropLast()) + #","command":"restart"}"#)) == nil)
        func summary(_ text:String)throws ->String { try binding.filtered(Data(text.utf8)) }
        let states = try summary("horizon:horizon_00 RUNNING pid 123\nlaravel-horizon STOPPED secret\nother RUNNING pid 765\nhorizon_02 FATAL failure\n")
        precondition(states.contains("1 RUNNING, 1 STOPPED, 1 FATAL") && !states.contains("secret") && !states.contains("123"))
        for input in ["", "horizon-metrics RUNNING pid 1", "SUPERVISOR_MISSING", "horizon RUNNING\nSUPERVISOR_UNAVAILABLE"] {
            let response = try summary(input)
            precondition(response.contains("unknown") && !response.contains("RUNNING"))
        }
        for bad in ["horizon INCORRECT", "horizon RUNNING\nmalformed", String(repeating:" ",count:HorizonStatus.limit+1)] {
            precondition((try? summary(bad)) == nil)
        }
        print("PASS per-host SSH diagnostics, project repair, stale edits, access isolation and read-only Horizon status")
    }
    #endif

    #if OLONGHON_WORKSPACE
    @MainActor static func checkChats() throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let secret=SymmetricKey(size:.bits256)
        let vault=AgentChatVault(root:directory,key:{secret})
        defer {try? FileManager.default.removeItem(at:directory)}
        let suite="test.request-limits."+UUID().uuidString
        let defaults=UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let project=UUID(), key=ToolAccessLimit.key(project,.codex)
        precondition(ToolAccessLimit.load(project,.codex,defaults:defaults) == .five)
        defaults.set(10,forKey:key)
        let snapshot=InvestigationPlan(InvestigationPolicy(),includeAsk:true,operation:.workflow,
                                       accessLimit:.load(project,.codex,defaults:defaults))
        precondition(ToolAccessLimit.load(project,.claude,defaults:defaults) == .five)
        precondition(ToolAccessLimit.load(UUID(),.codex,defaults:defaults) == .five)
        defaults.set(999,forKey:key)
        precondition(ToolAccessLimit.load(project,.codex,defaults:defaults) == .five)
        precondition(snapshot.accessLimit.seconds==600 && snapshot.budget=="Up to 24 calls · 10 min")
        precondition(InvestigationPlan(InvestigationPolicy(),includeAsk:true,operation:.recovery,accessLimit:.fifteen).accessLimit == .five)
        print("PASS per-project access limits, client isolation, default, immutable active budget and lab cap")
        let chats=AgentChats(vault:vault)
        let scope=AgentChats.Scope(project:UUID(),client:"Codex")
        let other=AgentChats.Scope(project:scope.project,client:"Claude Code")
        chats.prepare(scope)
        let id=chats.current(scope)!.id
        chats.drafts[id]="Private draft"
        chats.create(scope)
        let empty=chats.current(scope)!.id
        precondition(chats.drafts[empty]==nil && chats.drafts[id]=="Private draft")
        func turn(_ name:String,closed:Bool=true,outcome:String="Completed",tool:String="count",answer:String="private answer")->AgentTurn {
            let record=InvestigationRecord(id:UUID(),project:scope.project,date:Date(),client:"Codex",outcome:outcome,
                reads:[tool],delivered:1,bytes:4,auditClosed:closed,requested:[tool],prompted:[],operation:.workflow,workerStarts:nil)
            return AgentTurn(question:name,answer:answer,record:record)
        }
        let horizon="shurongo.production_75b4dba119.horizon_status"
        precondition(turn("check",tool:horizon).sourceTitle=="Production · Horizon status")
        precondition(turn("check",tool:"other.production_75b4dba119.horizon_status").sourceTitle=="Tool result")
        precondition(turn("check",tool:"shurongo.production_invalid.disk").sourceTitle=="Tool result")
        precondition(turn("check",outcome:"Denied",tool:horizon).sourceTitle=="Denied")
        precondition(turn("check",outcome:"Discussion only").sourceTitle=="From chat · No live check")
        var sample=AgentChat(id:UUID(),project:scope.project,client:scope.client,title:"")
        sample.turns=[turn("recent",outcome:"Discussion only",answer:String(repeating:"é",count:2400))]
        precondition(sample.requestCount=="1 request" && sample.exchanges().first?.answer.count==1600)
        precondition(sample.context().utf8.count<=12000)
        let foreign=AgentChat(id:UUID(),project:scope.project,client:other.client,title:"",turns:sample.turns)
        precondition(foreign.exchanges().isEmpty)
        precondition(chats.history(scope).map(\.id)==[id] && chats.history(scope,savedOnly:true).isEmpty)
        for n in 0..<10 {chats.finish(id,turn("observation-\(n)"))}
        chats.finish(id,turn("unverified",closed:false))
        chats.finish(id,turn("denied",outcome:"Denied"))
        let context=chats.threads[id]!.context()
        let preview=chats.threads[id]!.exchanges()
        let sent=try JSONDecoder().decode([AgentChat.Exchange].self,from:Data(context.utf8))
        precondition(preview==sent && preview.count==8)
        precondition(!context.contains("observation-1") && context.contains("observation-2") && context.contains("observation-9"))
        precondition(!context.contains("unverified") && !context.contains("denied") && context.utf8.count<=12000)
        precondition(!FileManager.default.fileExists(atPath:directory.path))
        chats.close(id)
        precondition(chats.tabs(scope).count==1 && chats.list(scope).count==2)
        chats.select(id)
        chats.rename(id," Private   issue ")
        chats.save(id)
        precondition(chats.saved.contains(id))
        let file=(FileManager.default.enumerator(at:directory,includingPropertiesForKeys:nil)!.allObjects as! [URL]).first{$0.pathExtension=="chat"}!
        let raw=try Data(contentsOf:file)
        precondition(raw.range(of:Data("Private issue".utf8))==nil && raw.range(of:Data("private answer".utf8))==nil)
        let restored=AgentChats(vault:vault)
        restored.prepare(other)
        restored.prepare(scope)
        precondition(restored.threads[id]?.title=="Private issue" && restored.threads[id]?.turns.count==12)
        precondition(restored.list(other).count==1 && restored.drafts.isEmpty && restored.threads[empty]==nil)
        let savedChats=restored.history(scope,savedOnly:true,query:"PRIVATE ANSWER")
        precondition(savedChats.map(\.id)==[id] && savedChats[0].requestCount=="12 requests")
        precondition(savedChats[0].matchingTurn("OBSERVATION-7")?.question=="observation-7")
        precondition(restored.history(other,query:"Private").isEmpty)
        restored.reopen(id,in:other)
        precondition(restored.current(other)?.id != id)
        restored.reopen(id,in:scope)
        precondition(restored.tabs(scope).map(\.id)==[id])
        restored.create(scope)
        let draftID=restored.current(scope)!.id
        restored.drafts[draftID]="work in progress"
        restored.reopen(id,in:scope)
        precondition(restored.tabs(scope).count==2 && restored.drafts[draftID]=="work in progress")
        print("PASS source labels, scoped history, matching exchanges, draft-safe reopen and follow-up preview")
        var damaged=raw
        damaged[0] ^= 1
        try damaged.write(to:file)
        do { _=try vault.load(scope.project,scope.client);preconditionFailure() } catch {}
        try raw.write(to:file)
        restored.close(id,delete:true)
        precondition(!FileManager.default.fileExists(atPath:file.path))
        print("PASS independent chat drafts, closed tabs, bounded history, privacy, encrypted restore, tamper rejection and deletion")
    }
    #endif
    @MainActor static func checkSnippets() throws {
        let old = Snippet(name:"Docker",command:"docker ps --format '{{.Names}}'")
        let raw = try JSONEncoder().encode([old])
        precondition(!String(decoding:raw,as:UTF8.self).contains("usesVariables"))
        let legacy = try SnippetTemplate(Snippet.library(raw)![0]).render([:],context:[:])
        precondition(legacy == old.command && Snippet.library(Data("broken".utf8)) == nil)
        let item = Snippet(name:"Logs",command:"journalctl -u {{unit}} -n {{lines:number}} {{unit}}",usesVariables:true)
        let template = try SnippetTemplate(item)
        precondition(template.inputs.map(\.name) == ["unit","lines"])
        let values = ["unit":"O'Brien $(echo test); *","lines":"30"]
        let result = try template.render(values,context:[:])
        precondition(result == #"journalctl -u 'O'\''Brien $(echo test); *' -n 30 'O'\''Brien $(echo test); *'"#)
        let saved = try JSONEncoder().encode([item])
        precondition(!String(decoding:saved,as:UTF8.self).contains("O'Brien"))
        for args in [[:], ["lines":"5","unit":" "], ["lines":"10;","unit":"a"], ["lines":"5","unit":"a\rwhoami"], ["lines":"5","unit":"a\u{1B}"], ["lines":"5","unit":"a\u{202E}b"]] {
            precondition((try? template.render(args,context:[:])) == nil)
        }
        for bad in ["echo {{x","echo {{x}} {{x:number}}","echo '{{x}}'","echo --arg={{x}}","{{cmd}} {{x}}","echo {{@unknown}}","echo {{x}}\nexit","echo {{}}"] {
            precondition((try? SnippetTemplate(Snippet(name:"Bad",command:bad,usesVariables:true))) == nil)
        }
        let target = SnippetTarget(id:UUID(),workspace:UUID(),project:UUID(),projectName:"Invoice service",label:"Worker",endpoint:"ops@alpha",environment:.staging,host:"alpha")
        let automatic = try SnippetTemplate(Snippet(name:"Context",command:"echo {{@host}} {{@project}} {{@environment}}",usesVariables:true))
        let filled = try automatic.render(["@host":"other"],context:target.context)
        precondition(filled == "echo 'alpha' 'Invoice service' 'Staging'" && automatic.inputs.isEmpty)
        precondition((try? automatic.render([:],context:[:])) == nil)
        let search=PaletteSearch("  LoGs ")
        let exact=search.rank("Logs",detail:"",keywords:"",project:false)!
        let prefix=search.rank("Logs today",detail:"",keywords:"",project:true)!
        let match=search.rank("Recent",detail:"",keywords:"docker logs",project:false)!
        precondition(exact < prefix && prefix < match)
        precondition(search.rank("Logs",detail:"",keywords:"",project:true)! < exact)
        precondition(PaletteSearch("logs nginx").rank("Logs",detail:"Snippet",keywords:"systemctl",project:true)==nil)
        print("PASS legacy and dynamic snippets, quoting, controls, repeated inputs, destination values and palette ranking")
    }

    @MainActor static func checkTerminalWindow(_ store:ProjectStore) {
        let origin = Tabs(store:store), destination = Tabs(store:store)
        let a = Session(restoring:.local(path:"/tmp",studio:false))
        let b = Session(restoring:.local(path:"/tmp",studio:true))
        a.owner = origin
        b.owner = origin
        origin.sessions = [a,b]
        origin.pair(a,b)
        origin.showProjectTab(a)
        let frame = CGRect(x:50,y:120,width:1024,height:640)
        precondition(TerminalWindow.returnZone(CGPoint(x:72,y:745),frame:frame))
        precondition(!TerminalWindow.returnZone(CGPoint(x:72,y:640),frame:frame))
        precondition(!TerminalWindow.returnZone(CGPoint(x:40,y:745),frame:frame))
        precondition(Session.lostSSH(255<<8,connected:true,requested:false,rendererFailed:false))
        precondition(!Session.lostSSH(255<<8,connected:false,requested:false,rendererFailed:false))
        precondition(!Session.lostSSH(255<<8,connected:true,requested:true,rendererFailed:false))
        precondition(!Session.lostSSH(1<<8,connected:true,requested:false,rendererFailed:false))
        print("PASS reattach zone and SSH interruption vs login failure, command exit and deliberate stop")
        precondition(!TerminalWindow.outside(CGPoint(x:45,y:430),frame:frame))
        precondition(TerminalWindow.outside(CGPoint(x:38,y:430),frame:frame))
        precondition(TerminalWindow.outside(CGPoint(x:800,y:780),frame:frame))
        origin.draftTarget = a.id
        precondition(TerminalWindow(a,from:origin,at:nil) == nil)
        origin.draftTarget = nil
        let request = TerminalWindow(a,from:origin,at:nil)!
        precondition(!request.move(to:origin))
        precondition(request.move(to:destination))
        precondition(!request.move(to:destination))
        precondition(a.owner === destination && destination.sessions.first === a)
        precondition(origin.sessions.count == 1 && origin.search.selectedPane === b)
        precondition(origin.partner(b) == nil && origin.closedTabs.isEmpty)
        precondition(TerminalWindow(a,from:destination,at:nil)!.move(to:origin))
        precondition(a.owner === origin && a.returnTab == nil && origin.sessions.first === a)
        precondition(origin.partner(a) === b && origin.search.selectedPane === a)
        precondition(destination.sessions.isEmpty && destination.lastTerminal == nil)
        precondition(destination.closedTabs.isEmpty && !a.started && !b.started)
        // Pane order may differ from the tab strip. Starting a restored
        // tab while detached must preserve its way back to this split.
        origin.selected = b.id.uuidString
        precondition(origin.isSplitLead(b))
        precondition(TerminalWindow(b,from:origin,at:nil)!.move(to:destination))
        let replacement = Session(restoring:b.layout)
        destination.install(replacement,in:b,focus:true)
        precondition(replacement.returnTab?.source === origin)
        precondition(TerminalWindow(replacement,from:destination,at:nil)!.move(to:origin))
        precondition(origin.partner(a) === replacement && origin.isSplitLead(replacement))
        precondition(origin.search.selectedPane === replacement && origin.sessions.first === a)
        print("PASS outside-window threshold, stale transfer, same terminal identity, return, split and focus")
    }
    static func checkWorkspaceContrast() {
        func luminance(_ color:Int) -> Double {
            func linear(_ byte:Int) -> Double {
                let value = Double(byte & 255)/255
                return value <= 0.04045 ? value/12.92 : pow((value+0.055)/1.055,2.4)
            }
            return linear(color >> 16)*0.2126 + linear(color >> 8)*0.7152 + linear(color)*0.0722
        }
        func ratio(_ a:Int,_ b:Int) -> Double {
            let x = luminance(a), y = luminance(b)
            return (max(x,y)+0.05)/(min(x,y)+0.05)
        }
        for theme in [WorkspaceTheme.carbon,.porcelain] {
            let p = theme.palette
            for bg in [p.canvas,p.bar,p.rail,p.field,p.panel,p.subtle,p.highlight] {
                for fg in [p.text,p.quiet,p.link] {
                    precondition(ratio(fg,bg) >= 4.5,"Low text contrast in "+theme.rawValue)
                }
            }
            precondition(ratio(0xffffff,p.button) >= 4.5)
        }
        print("PASS Carbon and Porcelain text contrast across navigation, fields, panels and selections")
    }
    @MainActor static func main() throws {
        checkWorkspaceContrast()
        checkSecurity()
        try checkSecurityChannels()
        try checkWatchPersistence()
        let domain = "shurongo.starter."+UUID().uuidString
        let fresh = UserDefaults(suiteName:domain)!
        defer { fresh.removePersistentDomain(forName:domain) }
        precondition(StarterGuide.claimFirstVisit(defaults:fresh,hasProjects:false))
        precondition(!StarterGuide.claimFirstVisit(defaults:fresh,hasProjects:false))
        fresh.removePersistentDomain(forName:domain)
        fresh.set(Data(),forKey:"savedHosts.v1")
        precondition(!StarterGuide.claimFirstVisit(defaults:fresh,hasProjects:false))
        fresh.removePersistentDomain(forName:domain)
        precondition(!StarterGuide.claimFirstVisit(defaults:fresh,hasProjects:true))
        print("PASS onboarding only once in empty workspaces")
        let chatRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let linkedURL = chatRoot.appendingPathComponent("Project with spaces")
        let nested = linkedURL.appendingPathComponent("Sources")
        try FileManager.default.createDirectory(at:nested,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:chatRoot) }
        let savedLink = try ChatLink(project:UUID(),url:linkedURL)
        precondition(savedLink.matches(linkedURL) && !savedLink.matches(nested))
        try FileManager.default.moveItem(at:linkedURL,to:chatRoot.appendingPathComponent("moved"))
        try FileManager.default.createDirectory(at:linkedURL,withIntermediateDirectories:false)
        precondition(!savedLink.matches(linkedURL))
        print("PASS linked chat folder identity, subfolder and replacement protection")
        let imported = SSHStarter.drafts("""
        Host staging
            HostName app.example.test
            User dev
            Port 2200
            IdentityFile ~/.ssh/unused
        Host *
            HostName ignored.example.test
        Host jump
            HostName other.example.test
            ProxyJump ignored
        Host local
            HostName hidden.example.test
            LocalCommand echo ignore
        Host invalid
            HostName %h
        Host multi another
            HostName ignored.example.test
        Match exec "ignored"
            HostName ignored.example.test
        """)
        precondition(imported.count == 1 && imported[0].address == "dev@app.example.test" && imported[0].port == "2200")
        precondition(imported[0].identityID == nil && imported[0].environment == nil && imported[0].keyPath == nil)
        print("PASS simple SSH draft import never copies commands, keys or environment permissions")

        if try RecoverySmoke.placementChild() { return }
        #if OLONGHON_WORKSPACE
        try checkSnippets()
        try checkChats()
        try checkAgentConnections()
        try checkHorizonFallback()
        #endif
        try checkTunnelPanel()
        try checkFileActions()
        try checkFolderQueue()
        try RecoverySmoke.run()
        let suite = "local.shurongo.project-test."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = ProjectStore(defaults:prefs)
        checkTerminalWindow(store)
        let api = Host(name:"API",address:"api.invalid",keyPath:"/test/key-path-sentinel")
        let worker = Host(name:"Worker",address:"worker.invalid")
        let hosts = [api,worker]
        let tunnel = Tunnel(hostID:api.id,name:"Database",rule:Forward(listen:"15001",destination:"db.invalid",port:"5432"))
        let sftp = SavedConnection(name:"Reports",location:Location(provider:.sftp,account:"reports.invalid",path:"."),hasPassword:true)
        let s3 = SavedConnection(name:"Archive",location:Location(provider:.s3,path:"jobs/",bucket:"test",region:"us-west-2"),hasKeys:true)
        let catalog = ProjectCatalog(hosts:hosts,files:[sftp,s3],tunnels:[tunnel])
        var folder = sftp.location
        folder.path = "/data/reports"
        var prefix = s3.location
        prefix.path = "jobs/2026/"
        prefix.credentials = SessionKeys(access:"access-sentinel",secret:"secret-sentinel")
        let left = ProjectFolder(side:.left,location:folder,target:.file(sftp))!
        let right = ProjectFolder(side:.right,location:prefix,target:.file(s3))!
        var otherPrefix = right
        otherPrefix.id = UUID()
        otherPrefix.path = "other/2026/"
        precondition(right.overviewName == "2026" && right.overviewSubtitle(in:[right]) == "Archive")
        let similar = [right,otherPrefix]
        precondition(right.overviewSubtitle(in:similar) == "s3://test/jobs/2026/")
        precondition(right.overviewSubtitle(in:similar) != otherPrefix.overviewSubtitle(in:similar))
        print("PASS short file labels and distinct paths for matching folder names")
        let db = ProjectLink.tunnel(tunnel,hosts:hosts)
        let project = Project(name:"Sample",terminals:[.ssh(.ssh(api)),.ssh(.ssh(worker)),.local(path:"/tmp",studio:true)],
                              splits:[.init(first:0,second:1)],stacked:true,selected:0,focused:1,
                              folders:[left,right],tunnels:[db])
        try store.save(project)
        let data = prefs.data(forKey:ProjectStore.key)!
        let json = String(decoding:data,as:UTF8.self)
        for value in ["secret-sentinel","access-sentinel","key-path-sentinel",".invalid","credentials","password","command","scrollback"] {
            precondition(!json.contains(value))
        }
        let restored = ProjectStore(defaults:prefs).find(project.id)!
        precondition(restored == project)
        var legacy = try JSONSerialization.jsonObject(with:JSONEncoder().encode(right)) as! [String:Any]
        legacy.removeValue(forKey:"bookmarkID")
        let decoded = try JSONDecoder().decode(ProjectFolder.self,from:JSONSerialization.data(withJSONObject:legacy))
        precondition(decoded.side == .right && decoded.sameLocation(as:right))
        var more = project
        var other = decoded
        other.setBucket("s3://sample-bucket/other/")
        more.folders.append(other)
        more.folders.append(ProjectFolder(side:.right,location:folder,target:.file(sftp))!)
        try store.save(more)
        let many = ProjectStore(defaults:prefs).find(project.id)!
        precondition(many == more && many.folders.count == 4 && !other.sameLocation(as:right))
        more.folders.append(other)
        precondition(!more.valid)
        try store.save(project)
        print("PASS legacy pane migration, many locations per side, repeated connection and unique bookmark IDs")
        precondition(left.resolved(in:catalog)?.location.path == folder.path)
        precondition(right.resolved(in:catalog)?.location.path == prefix.path)
        precondition(right.resolved(in:catalog)?.location.credentials == nil)
        var bookmark = right
        bookmark.setBucket("s3://sample-bucket/reports/June")
        precondition(bookmark.bucket == "sample-bucket" && bookmark.path == "reports/June/")
        precondition(bookmark.address == "s3://sample-bucket/reports/June/" && bookmark.target == right.target)
        bookmark.setBucket("other-bucket")
        precondition(bookmark.path == "reports/June/" && bookmark.providerName == "Amazon S3")
        bookmark.setBucket("s3://sample-bucket/")
        precondition(bookmark.path.isEmpty && bookmark.problem == nil)
        bookmark.setBucket("s3://")
        precondition(bookmark.address == "All buckets" && bookmark.problem == nil)
        bookmark.setBucket("s3://bad bucket/path")
        precondition(bookmark.problem != nil)
        print("PASS S3 address paste, prefix preservation, bucket root and all buckets")
        precondition(ProjectFolder(side:.right,location:prefix,target:nil) == nil)
        print("PASS saved references, SFTP and S3 subfolders, credential and command exclusion")

        var editor = ProjectLayout(Project(name:"Offline"))
        editor.add(.ssh(.ssh(api)))
        editor.add(.ssh(.ssh(worker)))
        editor.add(.local(path:"/tmp",studio:true))
        let ids = editor.tabs.map(\.id)
        editor.split(ids[0],with:ids[1])
        editor.select(ids[1])
        editor.project.stacked = true
        editor.project.folders = [left,right]
        editor.project.tunnels = [db]
        editor.project.id = project.id
        editor.project.name = project.name
        precondition(editor.result == project)
        editor.move(ids[1],to:ids[2])
        precondition(editor.result.valid && editor.result.focused == 2 && editor.preview.map(\.id) == [ids[0],ids[1]])
        editor.remove(ids[0])
        precondition(editor.result.valid && editor.result.focused == 1 && editor.result.splits.isEmpty)
        editor.remove(ids[1])
        editor.remove(ids[2])
        precondition(editor.result.valid && editor.result.focused == nil)
        var bad = right
        bad.bucket = "s3://invalid/"
        precondition(bad.problem != nil && right.problem == nil)
        print("PASS offline builder, split, drag reorder, focus, removal and file-only layout")

        precondition(Session.cleanPaste("a\u{1b}\u{7f}\u{009b}\u{202e}\u{0}b\t\r\n") == "ab\t\r\n")
        precondition(Session.cleanPaste("λ 🎨") == "λ 🎨")
        var recall = CommandRecall()
        let separate = CommandRecall()
        precondition(recall.matches("dkps").contains("docker ps"))
        let draftID=UUID()
        let localDrafts=UserDefaults(suiteName:draftID.uuidString)!
        CommandRecall.pin("git diff",in:draftID,defaults:localDrafts)
        CommandRecall.pin(" private",in:draftID,defaults:localDrafts)
        precondition(CommandRecall.saved(draftID,defaults:localDrafts)==["git diff"])
        precondition(CommandRecall.saved(UUID(),defaults:localDrafts).isEmpty)
        localDrafts.removePersistentDomain(forName:draftID.uuidString)
        precondition(recall.matches("doc").first == "docker ps")
        precondition(recall.matches("disk-usage").isEmpty)
        for invalid in [""," \t","one\ntwo","one\rtwo","~.","\u{1b}[A","x\u{202e}","a\u{200b}",String(repeating:"a",count:4097)] {
            precondition(!CommandRecall.valid(invalid))
            recall.remember(invalid)
        }
        recall.remember(" hidden")
        precondition(recall.recent.isEmpty)
        recall.remember("du -sh /srv/checkout")
        recall.remember("df -h")
        recall.remember("du -sh /srv/checkout")
        precondition(recall.recent == ["du -sh /srv/checkout","df -h"])
        precondition(recall.matches("CHECKOUT").first == recall.recent.first)
        precondition(recall.matches("df").filter { $0 == "df -h" }.count == 1)
        precondition(separate.matches("checkout").isEmpty)
        for i in 0..<50 { recall.remember("echo \(i)") }
        precondition(recall.recent.count == 40 && recall.recent.last == "echo 10")
        print("PASS command draft validation, prefix completion, separate recall, deduplication and limit")
        let preview = Session.pastePreview("hello\rworld\u{1b}\u{202e}")
        precondition(preview.hasPrefix("hello↵\nworld") && !preview.contains("\u{1b}") && !preview.contains("\u{202e}"))
        precondition(Session.pastePreview(String(repeating:"x",count:1025)).hasSuffix("Preview truncated"))
        func confirm(_ input:String,_ paste:Bool = false) -> Bool {
            Session.needsConfirmation(input,paste:paste,environment:.production,defaults:prefs)
        }
        precondition(!confirm("\r") && !confirm("hello",true) && confirm("\r",true))
        precondition(confirm("command\n") && confirm("\u{1b}[200~a\rb\u{1b}[201~"))
        precondition(!Session.needsConfirmation("a\nb",paste:true,environment:.staging,defaults:prefs))
        prefs.set(false,forKey:SessionEnvironment.pasteKey)
        precondition(!confirm("command\n",true))
        var forwarded = worker
        forwarded.forwarding = Forward(listen:"14567",destination:"service.invalid",port:"80")
        let fromHome = try forwarded.terminalArguments(fromFile:".")
        precondition(fromHome.contains("-oClearAllForwardings=yes") && !fromHome.contains("-L") && fromHome.last == worker.address)
        let quoted = try worker.terminalArguments(fromFile:"./worker's logs")
        precondition(quoted.last!.contains("'./worker'\\''s logs'"))
        precondition(api.reportedDirectory("file://api.invalid/srv/worker%20logs") == "/srv/worker logs")
        for path in ["file://other.invalid/srv","https://api.invalid/srv","file://api.invalid/%0a","file://a@api.invalid/test"] {
            precondition(api.reportedDirectory(path) == nil)
        }
        print("PASS production paste policy, quoted relative SFTP folder and endpoint-bound OSC 7")
        try checkSwitching(store,project)
        let tabs = Tabs(store:store)
        tabs.restoreProject(restored)
        precondition(tabs.sessions.count == 3 && tabs.sessions.allSatisfy { $0.closed && !$0.started && !$0.hasOutput })
        precondition(tabs.selected == tabs.sessions[0].id.uuidString && tabs.search.selectedPane === tabs.sessions[1])
        precondition(tabs.stacked && tabs.partner(tabs.sessions[0]) === tabs.sessions[1])
        precondition(tabs.search.sources.isEmpty && tabs.recent.isEmpty && !TunnelManager.shared.busy)
        precondition(!tabs.left.visited && !tabs.right.visited && tabs.unlock == nil)
        tabs.selected = "Projects"
        precondition(tabs.projectDraft(catalog:catalog) == project)
        let closed = tabs.sessions[1]
        tabs.close(closed)
        precondition(tabs.sessions.count == 3 && tabs.sessions[1].dormant == project.terminals[1])
        precondition(tabs.projectDraft(catalog:catalog).terminals == project.terminals)
        precondition(tabs.partner(tabs.sessions[0]) === tabs.sessions[1])
        tabs.close(closed) // delayed exit from the old process cannot remove the restored pane
        precondition(tabs.closedTabs.count == 1)
        tabs.reopenTab()
        precondition(tabs.sessions.map(\.layout) == project.terminals && tabs.stacked)
        precondition(tabs.partner(tabs.sessions[0]) === tabs.sessions[1] && tabs.sessions[1] !== closed)
        precondition(tabs.sessions.allSatisfy { $0.closed && !$0.started } && tabs.closedTabs.isEmpty)
        print("PASS disconnected restore, saved split order and focus, no PTY, file listing or tunnel, reopen closed tab")

        let suiteTabs = Tabs(store:store)
        suiteTabs.restoreProject(project)
        let first = suiteTabs.sessions[0]
        let selectedWorker = suiteTabs.sessions[1]
        precondition(SnippetTarget.live(selectedWorker,in:suiteTabs) == nil)
        suiteTabs.showProjectTab(selectedWorker)
        let selectedBeforeMove = suiteTabs.search.selectedPane
        precondition(suiteTabs.newTabDirectory == nil, "Inactive project slots cannot provide a shell path")
        for width in [210,325,465,622,755,980] {
            for count in 0...24 {
                let fit = TabStripMetrics(count:count,available:CGFloat(width))
                precondition(CGFloat(fit.slots)*(fit.width+2)+(fit.overflow ? 56 : 0) <= CGFloat(width))
                for target in 0..<count {
                    let base = fit.start(999,showing:target)
                    precondition(base <= target && target < base+fit.slots && base+fit.slots <= count)
                }
            }
        }
        print("PASS tab strip fits complete slots and reveals selected tab at narrow and wide sizes")
        for stride:CGFloat in [146,191,245] {
            let buttons = [true,false,true]
            for slot in buttons.indices {
                let edge = CGFloat(slot)*stride
                for y:CGFloat in [0,2,4.5,23,42,45.5] {
                    for x:CGFloat in [0,1,20,stride/2,stride-32,stride-3,stride-0.5] {
                        precondition(TabHitArea.slot(at:CGPoint(x:edge+x,y:y),stride:stride,closable:buttons) == slot)
                    }
                }
                let close = TabHitArea.closeRect(slot:slot,stride:stride)
                let center = CGPoint(x:close.midX,y:close.midY)
                precondition(TabHitArea.slot(at:center,stride:stride,closable:buttons) == (buttons[slot] ? nil : slot))
                for y in [close.minY-1,close.maxY+1] {
                    precondition(TabHitArea.slot(at:CGPoint(x:center.x,y:y),stride:stride,closable:buttons) == slot)
                }
            }
            for point in [CGPoint(x:-1,y:23),CGPoint(x:stride*3,y:0),CGPoint(x:20,y:46)] {
                precondition(TabHitArea.slot(at:point,stride:stride,closable:buttons) == nil)
            }
        }
        print("PASS full-height tab hit areas include edges and gaps but exclude actual close buttons and empty space")
        precondition(TabReorder.steps(grab:65,distance:-100,stride:245) == -1)
        precondition(TabReorder.steps(grab:65,distance:-64,stride:245) == 0)
        precondition(TabReorder.steps(grab:210,distance:36,stride:245) == 1)
        precondition(TabReorder.steps(grab:210,distance:281,stride:245) == 2)
        precondition(TabReorder.steps(grab:4,distance:-6,stride:245) == 0)
        precondition(TabReorder.steps(grab:30,distance:123,stride:245) == 1)
        precondition(TabReorder.steps(grab:30,distance:-276,stride:245) == -2)
        print("PASS short tab drags across either edge, small slips and multi-tab drags")
        suiteTabs.moveTerminal(selectedWorker,by:-1)
        precondition(suiteTabs.sessions.first === selectedWorker && suiteTabs.partner(first) === selectedWorker)
        precondition(suiteTabs.search.selectedPane === selectedBeforeMove && suiteTabs.isSplitLead(selectedWorker))
        suiteTabs.moveTerminal(selectedWorker,by:-100)
        suiteTabs.moveTerminal(closed,by:1)
        precondition(suiteTabs.sessions.count == 3 && suiteTabs.sessions.first === selectedWorker)
        suiteTabs.moveTerminal(selectedWorker,by:1)
        precondition(suiteTabs.sessions[0] === first && suiteTabs.sessions[1] === selectedWorker)
        precondition(suiteTabs.isSplitLead(first) && suiteTabs.search.selectedPane === selectedBeforeMove)
        suiteTabs.stacked = true
        suiteTabs.moveTerminal(first,by:1)
        precondition(suiteTabs.isSplitLead(selectedWorker) && suiteTabs.search.selectedPane === selectedBeforeMove)
        suiteTabs.moveTerminal(first,by:-1)
        precondition(suiteTabs.isSplitLead(first) && suiteTabs.search.selectedPane === selectedBeforeMove)
        print("PASS crossing a split partner reorders horizontal and vertical panes with their tabs")
        print("PASS tab moves preserve pane focus and split identity, clamped and stale moves are safe")
        let tabBounds = CGRect(x:0,y:0,width:243,height:34)
        let strip = CGRect(x:-245,y:0,width:772,height:34)
        precondition(!PaneMove.contains(CGPoint(x:-123,y:17),bounds:tabBounds,visible:strip))
        precondition(PaneMove.contains(CGPoint(x:120,y:17),bounds:tabBounds,visible:strip))
        precondition(!PaneMove.contains(CGPoint(x:120,y:17),bounds:tabBounds,visible:CGRect(x:130,y:0,width:113,height:34)))
        let spare = suiteTabs.sessions[2]
        precondition(!suiteTabs.placePane(selectedWorker,over:spare,tab:true,expecting:.split))
        precondition(!suiteTabs.placePane(selectedWorker,over:closed,tab:true,expecting:.split))
        for vertical in [false,true] {
            suiteTabs.stacked = vertical
            precondition(suiteTabs.placePane(first,over:selectedWorker,tab:false,expecting:.swap))
            precondition(suiteTabs.isSplitLead(selectedWorker) && suiteTabs.search.selectedPane === selectedWorker)
            precondition(suiteTabs.placePane(selectedWorker,over:first,tab:false,expecting:.swap))
            precondition(suiteTabs.isSplitLead(first) && suiteTabs.search.selectedPane === selectedWorker)
        }
        precondition(suiteTabs.placePane(selectedWorker,over:selectedWorker,tab:true,expecting:.separate))
        precondition(suiteTabs.partner(first) == nil && suiteTabs.search.selectedPane === selectedWorker)
        precondition(!suiteTabs.placePane(selectedWorker,over:first,tab:false,expecting:.swap))
        precondition(suiteTabs.placePane(selectedWorker,over:first,tab:true,expecting:.split))
        precondition(suiteTabs.partner(first) === selectedWorker && suiteTabs.search.selectedPane === selectedWorker)
        precondition(suiteTabs.isSplitLead(first) && suiteTabs.sessions.map(\.id) == [first.id,selectedWorker.id,spare.id])
        precondition(suiteTabs.sessions.allSatisfy { !$0.started })
        print("PASS pane handle swaps both layouts, separates and pairs without starting shells or replacing sessions")
        suiteTabs.compose(selectedWorker)
        precondition(suiteTabs.draftTarget == nil)
        suiteTabs.draftTarget = selectedWorker.id
        suiteTabs.selected = "Files"
        precondition(suiteTabs.draftTarget == nil)
        precondition(Tabs.destinations == ["Connections","Keychain","Port forwarding","Files","Activity log","Share","Account"])
        print("PASS inactive terminal rejects Compose, navigation clears draft focus and sidebar shortcuts stay in order")
        suiteTabs.showProjectTab(selectedWorker)
        suiteTabs.toggleExpandedPane()
        precondition(suiteTabs.expandedPane && suiteTabs.search.selectedPane === selectedWorker)
        suiteTabs.stepTerminal(-1)
        precondition(suiteTabs.expandedPane && suiteTabs.search.selectedPane === first)
        suiteTabs.stepTerminal(1)
        precondition(suiteTabs.expandedPane && suiteTabs.selected == first.id.uuidString)
        precondition(suiteTabs.search.selectedPane === selectedWorker && suiteTabs.isSplitLead(first))
        suiteTabs.stepTerminal(1)
        precondition(!suiteTabs.expandedPane && suiteTabs.search.selectedPane === suiteTabs.sessions[2])
        suiteTabs.stepTerminal(1)
        precondition(suiteTabs.search.selectedPane === first && suiteTabs.partner(first) === selectedWorker)
        suiteTabs.selectTerminal(selectedWorker)
        precondition(suiteTabs.search.selectedPane === selectedWorker && suiteTabs.isSplitLead(first))
        print("PASS next, previous and wrap, split order, expanded pane switching and leaving the split")
        suiteTabs.close(selectedWorker)
        precondition(suiteTabs.sessions[0] === first && suiteTabs.partner(first) === suiteTabs.sessions[1])
        precondition(suiteTabs.selected == "Project details")
        let originalSlot = suiteTabs.sessions[1]
        var revised = project
        revised.terminals.append(project.terminals[1])
        suiteTabs.applyOpeningLayout(revised)
        precondition(suiteTabs.sessions.count == 4 && suiteTabs.sessions[1] === originalSlot && suiteTabs.sessions[3] !== originalSlot)
        suiteTabs.applyOpeningLayout(project)
        precondition(suiteTabs.sessions.count == 3 && suiteTabs.sessions[1] === originalSlot)
        precondition(suiteTabs.sessions.allSatisfy { !$0.started && $0.dormant != nil })
        print("PASS project tab close keeps the saved slot and split, repeated SSH targets stay distinct after editing")
        suiteTabs.selected = "Project details"
        let replacement = Session(restoring:project.terminals[0])
        suiteTabs.install(replacement,in:first,focus:false)
        suiteTabs.install(Session(restoring:project.terminals[1]),in:originalSlot,focus:false)
        precondition(suiteTabs.selected == "Project details" && suiteTabs.isSplitLead(replacement))
        suiteTabs.showProjectTab(suiteTabs.sessions[1])
        precondition(suiteTabs.selected == replacement.id.uuidString && suiteTabs.search.selectedPane === suiteTabs.sessions[1])
        suiteTabs.selected = "Project details"
        let plan = ProjectLaunch(project:project,tabs:suiteTabs,catalog:catalog)
        precondition(plan.choices.count == 4 && plan.suggested.count == 3)
        precondition(!plan.suggested.contains(.tunnel(db.id)))
        try plan.validate(plan.suggested.union([.tunnel(db.id)]),tabs:suiteTabs,catalog:catalog)
        let missing = ProjectCatalog(hosts:[api],files:[],tunnels:[])
        do { try plan.validate(plan.suggested,tabs:suiteTabs,catalog:missing); fatalError("Missing SSH target passed review") } catch is Failure {}
        suiteTabs.close(suiteTabs.sessions[1])
        do { try plan.validate(plan.suggested,tabs:suiteTabs,catalog:catalog); fatalError("Replaced tab used a stale selection") } catch is Failure {}
        var production = api
        production.environment = .production
        let restricted = Project(name:"Restricted",terminals:[.ssh(.ssh(production)),.ssh(.ssh(forwarded))])
        let reviewTabs = Tabs(store:store)
        reviewTabs.restoreProject(restricted)
        let review = ProjectLaunch(project:restricted,tabs:reviewTabs,catalog:ProjectCatalog(hosts:[production,forwarded],files:[],tunnels:[]))
        precondition(review.suggested.isEmpty && review.choices.count == 2 && review.choices[1].warning != nil)
        precondition(suiteTabs.sessions.allSatisfy { !$0.started } && !TunnelManager.shared.busy)
        print("PASS workspace launch preflight, explicit production and forwarding opt-in, stale and missing targets blocked")
        var renamed = api
        renamed.favorite = true
        renamed.name = "Web"
        precondition(ProjectLink.ssh(api).matches(.ssh(renamed)))
        var changed = api
        changed.address = "replacement.invalid"
        var changedFolder = sftp
        changedFolder.location.account = "other.invalid"
        var changedBucket = s3
        changedBucket.location.region = "eu-west-1"
        let moved = ProjectCatalog(hosts:[changed,worker],files:[changedFolder,changedBucket],tunnels:[tunnel])
        precondition(!moved.available(.ssh(api)) && moved.available(.ssh(worker)) && !moved.available(db))
        precondition(left.resolved(in:moved) == nil && right.resolved(in:moved) == nil)
        var substitute = api
        substitute.id = UUID()
        precondition(ProjectCatalog(hosts:[substitute],files:[],tunnels:[]).host(.ssh(api)) == nil)
        tabs.repairPane(tabs.sessions[0],host:substitute)
        precondition(tabs.sessions.first?.layout == .ssh(.ssh(substitute)) && tabs.sessions.allSatisfy(\.closed))
        var malformed = project
        malformed.splits = [.init(first:0,second:3)]
        precondition(!malformed.valid)
        print("PASS missing, changed and same-name targets blocked, explicit repair stays disconnected")

        let another = Tabs(store:store)
        another.restoreProject(project)
        precondition(another.sessions.first !== tabs.sessions.first)
        store.closed(tabs.workspaceID)
        let interrupted = ProjectStore(defaults:prefs)
        precondition(interrupted.recovery == [project.id])
        interrupted.dismissRecovery(project.id)
        precondition(ProjectStore(defaults:prefs).recovery.isEmpty)
        store.quit()
        precondition(ProjectStore(defaults:prefs).recovery.isEmpty)
        try store.duplicate(project)
        var copy = store.projects.first { $0.id != project.id }!
        copy.name = "Pinned"
        copy.pinned = true
        try store.save(copy)
        precondition(store.ordered.first == copy)
        try store.delete(copy.id)
        precondition(store.projects == [project])
        prefs.set(Data("bad data".utf8),forKey:ProjectStore.key)
        let damaged = ProjectStore(defaults:prefs)
        do { try damaged.save(project); fatalError("Overwrote invalid project library") } catch is Failure {}
        print("PASS project management, independent windows, interruption offer and damaged library protection")
    }
}
