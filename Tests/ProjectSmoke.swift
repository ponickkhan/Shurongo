import AppKit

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
    @MainActor static func main() throws {
        let suite = "local.shurongo.project-test."+UUID().uuidString
        let prefs = UserDefaults(suiteName:suite)!
        defer { prefs.removePersistentDomain(forName:suite) }
        let store = ProjectStore(defaults:prefs)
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
