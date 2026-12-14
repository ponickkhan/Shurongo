import SwiftUI

func transferVerb(_ from:Location,_ to:Location) -> String {
    if from.provider == .local && to.provider != .local { return "Upload" }
    if from.provider != .local && to.provider == .local { return "Download" }
    return "Copy"
}

struct RouteRow:View {
    let location:Location
    let role:String
    var body:some View {
        HStack(spacing:12) {
            Image(systemName:location.symbol).foregroundStyle(location.color).font(.title3).frame(width:36,height:36).surface(9,color:location.color.opacity(0.1))
            VStack(alignment:.leading,spacing:4) {
                Text(role+"   ·   "+location.providerTitle.uppercased()).overline()
                Text(location.label).font(.system(size:13,design:.monospaced)).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                if let endpoint = location.endpoint,!endpoint.isEmpty { Text(endpoint).font(.caption).foregroundStyle(Ink.quiet) }
            }
            Spacer(minLength:0)
        }.padding(12).surface(10)
    }
}

struct TransferPlan:Identifiable {
    let id = UUID()
    let items:[Entry]
    let from:Location
    var to:Location
    var existing:[Entry]
    let rightward:Bool
    var parallelism = 8
    var verb:String { transferVerb(from,to) }
    var logTarget:String { from.logTarget+" → "+to.logTarget }
}

struct ReviewCopy:View {
    @State var plan:TransferPlan
    let queued:Bool
    let reserved:(Location)->[Entry]
    let confirm:(TransferPlan,[CopyItem])->Void
    @Environment(\.dismiss) var dismiss
    enum Conflict { case keep, skip, replace }
    @State private var choice = Conflict.keep
    @State private var issue = ""
    @State private var loading = false
    @State private var warning = false
    var download:Bool { plan.verb == "Download" }
    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath:plan.to.path)
        guard panel.runModal() == .OK,let url = panel.url else { return }
        let dest = Location(path:url.path)
        loading = true
        Task {
            defer { loading = false }
            do {
                let rows = try await Task.detached { try dest.list() }.value
                plan.to = dest
                plan.existing = rows + reserved(dest)
                choice = .keep
                issue = ""
                newName = CopyItem.plan(plan.items,existing:plan.existing,keepBoth:true).first?.target ?? ""
            } catch { issue = error.localizedDescription }
        }
    }
    @State private var newName = ""
    var single:Bool { plan.items.count == 1 }
    var body:some View {
        let unique = CopyItem.plan(plan.items,existing:plan.existing,keepBoth:true)
        let conflicts = unique.filter { $0.target != $0.entry.name }.count
        let versions = Dictionary(plan.existing.compactMap { row in row.version.map { (Data(row.name.utf8),$0) } },uniquingKeysWith:{ first,_ in first })
        let canReplace = download && conflicts > 0 && unique.allSatisfy { $0.entry.name == $0.target || versions[Data($0.entry.name.utf8)] != nil }
        let replace = canReplace && choice == .replace
        let jobs = replace ? plan.items.map { CopyItem(replacing:versions[Data($0.name.utf8)],entry:$0,target:$0.name) } :
            single ? [CopyItem(entry:plan.items[0],target:newName)] : choice == .keep ? unique : CopyItem.plan(plan.items,existing:plan.existing,keepBoth:false)
        let collision = single && !replace && plan.existing.contains { $0.name == newName }
        let invalid = single && (newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (try? validateName(newName)) == nil)
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text(plan.verb + (single ? " file" : " \(plan.items.count) files")).font(.title2.bold())
                Spacer()
                Text(formattedBytes(jobs.reduce(0){ $0+($1.entry.size ?? 0) })).foregroundStyle(Ink.mint).monospacedDigit()
            }
            RouteRow(location:plan.from,role:"FROM")
            RouteRow(location:plan.to,role:"TO")
            if download {
                HStack {
                    Button("Change save folder…",action:chooseFolder).buttonStyle(ActionStyle(primary:false))
                    if loading { ProgressView().controlSize(.small) }
                    Spacer()
                    if queued { Label("Add to queue",systemImage:"clock") }
                }
                if !issue.isEmpty { Text(issue).foregroundStyle(Ink.warning) }
            }
            if download && plan.from.provider == .s3 {
                HStack {
                    Text("Parallel requests").foregroundStyle(Ink.quiet)
                    ChoiceStrip("Parallel requests",$plan.parallelism,[1,4,8,12]) { String($0) }
                }.help("Shared across files. Large downloads use 8–32 MiB parts. More requests can increase S3 costs.")
            }
            if conflicts > 0 && (!single || canReplace) {
                ChoiceStrip("Existing files",$choice,[Conflict.keep] + (single ? [] : [.skip]) + (canReplace ? [.replace] : [])) {
                    $0 == .keep ? "Keep both" : $0 == .skip ? "Skip existing" : "Replace"
                }
            }
            if single {
                Text("SAVE AS").overline()
                TextField("Filename",text:replace ? .constant(plan.items[0].name) : $newName).controlSize(.large).disabled(replace)
                if collision { Text("This name is taken. Choose another name.").foregroundStyle(Ink.warning) }
                else if !replace && newName != plan.items[0].name { Text("Original name • "+plan.items[0].name).lineLimit(2).foregroundStyle(Ink.quiet) }
            } else {
                ScrollView {
                    LazyVStack(spacing:8) {
                        ForEach(jobs) { item in
                            HStack {
                                Image(systemName:item.entry.artwork.0).foregroundStyle(item.entry.artwork.1)
                                Text(item.entry.name == item.target ? item.target : item.entry.name+" → "+item.target).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if let size = item.entry.size { Text(formattedBytes(size)).foregroundStyle(Ink.quiet) }
                            }
                        }
                    }
                }.frame(height:min(CGFloat(jobs.count)*27,125))
            }
            if replace { Label(conflicts == 1 ? "Replace 1 existing file after download." : "Replace \(conflicts) existing files after download.",systemImage:"exclamationmark.triangle").foregroundStyle(Ink.warning) }
            else { Label("Existing files will be preserved.",systemImage:"checkmark.shield").foregroundStyle(Ink.quiet) }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Spacer()
                Button {
                    if replace { warning = true }
                    else { dismiss(); confirm(plan,jobs) }
                } label: {
                    Label(single ? plan.verb : plan.verb+" \(jobs.count) files",systemImage:plan.rightward ? "arrow.right" : "arrow.left")
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).disabled(loading || !issue.isEmpty || collision || (!replace && invalid) || jobs.isEmpty)
            }
        }.padding(24).frame(width:490).formSurface()
        .alert("Replace existing files?",isPresented:$warning) {
            Button("Cancel",role:.cancel) {}
            Button("Replace",role:.destructive) { dismiss(); confirm(plan,jobs) }
        } message: { Text("The selected originals in \(plan.to.path) will be permanently replaced as each download succeeds.") }
        .onAppear { newName = unique.first?.target ?? "" }
    }
}

@MainActor final class Transfers:ObservableObject {
    @Published var busy = false
    @Published var status = ""
    @Published var detail = ""
    @Published var fraction:Double = 0
    @Published var stop = false
    @Published var failures:[String] = []
    @Published var showIssues = false
    @Published var revealURL:URL?
    @Published var paused = false
    @Published var managed = false
    @Published var queue:[Batch] = []
    @Published var active:[Int:String] = [:]
    @Published var retries:[Batch] = []
    @Published var current:Batch?
    @Published var showQueue = false
    @Published var rightward = true
    struct Batch:Identifiable {
        let id = UUID()
        let plan:TransferPlan
        let jobs:[CopyItem]
        let target:Browser
    }
    private var control = DownloadControl()
    private var received:[Int:Int64] = [:]
    private var finishedBytes:Int64 = 0
    private var sample = 0.0, rate = 0.0
    private var baseline:Int64 = 0
    private var lastRefresh = 0.0
    private var total:Int64 = 0
    private var done = 0
    func reservedNames(at destination:Location) -> [Entry] {
        let batches = queue + (current.map { [$0] } ?? [])
        return batches.filter { $0.plan.to == destination }.flatMap { batch in
            batch.jobs.map { Entry($0.target,false) }
        }
    }
    func clear() {
        guard !busy else { return }
        status = ""; detail = ""; failures = []; revealURL = nil; stop = false; fraction = 0
        retries = []
    }
    func togglePause() {
        paused.toggle()
        if let current { ActivityLog.shared.record(.transfers,paused ? "Paused transfer" : "Resumed transfer",current.plan.logTarget) }
        control.set(paused:paused)
        sample = ProcessInfo.processInfo.systemUptime
        baseline = finishedBytes + received.values.reduce(0,+)
        rate = 0
        refresh()
    }
    func removeQueued(_ id:UUID? = nil) {
        for batch in queue where id == nil || batch.id == id {
            ActivityLog.shared.record(.transfers,batch.plan.verb+" removed from queue",batch.plan.logTarget,.stopped)
        }
        queue.removeAll { id == nil || $0.id == id }
    }
    func halt() {
        stop = true
        paused = false
        if managed { control.set(paused:false,cancel:true) }
    }
    private func refresh() {
        guard let batch = current else { return }
        let bytes = finishedBytes + received.values.reduce(0,+)
        let now = ProcessInfo.processInfo.systemUptime
        if now-sample >= 0.5 {
            let elapsed = now-sample
            let recent = Double(max(0,bytes-baseline))/elapsed
            let weight = rate == 0 ? 1 : 1-exp(-elapsed/3)
            rate += weight*(recent-rate)
            if rate < 1 { rate = 0 }
            sample = now
            baseline = bytes
        }
        fraction = total > 0 ? min(1,Double(bytes)/Double(total)) : Double(done)/Double(batch.jobs.count)
        let title = paused ? "Paused" : batch.plan.verb
        status = title+" · "+(batch.jobs.count == 1 ? batch.jobs[0].target : "\(done)/\(batch.jobs.count) finished · \(active.count) active")
        detail = formattedBytes(bytes)+" of "+formattedBytes(total)
        if managed && !paused { detail += "  ·  \(control.activeCount) requests" }
        if rate > 0 && !paused {
            detail += "  ·  "+formattedBytes(Int64(rate))+"/s"
            let seconds = Int(min(1e12,Double(max(0,total-bytes))/rate))
            if seconds > 0 { detail += seconds < 60 ? "  ·  ~\(seconds)s left" : "  ·  ~\(seconds/60)m left" }
        }
    }
    func start(_ plan:TransferPlan,jobs:[CopyItem],target:Browser) {
        guard !jobs.isEmpty else { return }
        if busy { ActivityLog.shared.record(.transfers,plan.verb+" queued",plan.logTarget) }
        queue.append(Batch(plan:plan,jobs:jobs,target:target))
        guard !busy else { return }
        clear()
        busy = true
        Task {
            while !queue.isEmpty {
                let batch = queue.removeFirst()
                await run(batch)
            }
            current = nil
            busy = false
            managed = false
            paused = false
            showQueue = false
            if !failures.isEmpty { status += " · \(failures.count) failed"; detail = failures[0] }
        }
    }
    private func run(_ batch:Batch) async {
        let plan = batch.plan, jobs = batch.jobs
        current = batch
        ActivityLog.shared.record(.transfers,plan.verb+" started · "+String(jobs.count)+(jobs.count == 1 ? " file" : " files"),plan.logTarget)
        managed = plan.from.provider == .s3 && plan.to.provider == .local
        let lanes = managed ? plan.parallelism : 1
        let width = min(4,lanes,jobs.count)
        control = DownloadControl(limit:lanes)
        let gate = managed ? control : nil
        stop = false; paused = false; done = 0
        sample = ProcessInfo.processInfo.systemUptime
        rate = 0; baseline = 0; finishedBytes = 0
        total = jobs.reduce(0){ $0+($1.entry.size ?? 0) }
        var next = 0, completed = 0, last:Data?
        var failed:[CopyItem] = []
        await withTaskGroup(of:(Int,Error?).self) { group in
            while true {
                while !stop && next < jobs.count && active.count < width {
                    let index = next, job = jobs[index]
                    next += 1
                    active[index] = job.target
                    let update:(Int64)->Void = { [weak self] bytes in
                        DispatchQueue.main.async {
                            guard let self,self.current?.id == batch.id,self.active[index] != nil else { return }
                            self.received[index] = min(job.entry.size ?? bytes,max(0,bytes))
                            let now = ProcessInfo.processInfo.systemUptime
                            if now-self.lastRefresh >= 0.2 {
                                self.lastRefresh = now
                                self.refresh()
                            }
                        }
                    }
                    group.addTask {
                        do {
                            try plan.from.copy(job.entry,to:plan.to,as:job.target,lanes:lanes,replacing:job.replacing,control:gate,progress:update)
                            return (index,nil)
                        } catch { return (index,error) }
                    }
                }
                refresh()
                guard let (index,error) = await group.next() else { break }
                let job = jobs[index]
                active[index] = nil
                received[index] = nil
                done += 1
                if let error {
                    if !(error is CancellationError) {
                        failures.append(job.target+" — "+error.localizedDescription)
                        failed.append(job)
                    }
                } else {
                    completed += 1
                    finishedBytes += job.entry.size ?? 0
                    last = Entry(job.target,false).id
                    if plan.to.provider == .local { revealURL = URL(fileURLWithPath:plan.to.child(job.target)) }
                }
            }
        }
        let result:ActivityEvent.Outcome = !failed.isEmpty ? .failed : stop || completed != jobs.count ? .stopped : .success
        let summary = plan.verb+" · "+String(completed)+" of "+String(jobs.count)+" copied"
        ActivityLog.shared.record(.transfers,summary,plan.logTarget,result)
        if !failed.isEmpty && managed { retries.append(Batch(plan:plan,jobs:failed,target:batch.target)) }
        status = (stop ? "Stopped · " : "")+"\(completed) of \(jobs.count) copied to \(plan.to.caption)"
        detail = plan.to.label
        if batch.target.location == plan.to && !batch.target.loading {
            batch.target.refreshAfterTransfer(plan.to,highlight:last)
        }
    }
}

private struct FileTabLabel:View {
    @ObservedObject var left:Browser
    @ObservedObject var right:Browser
    let active:Bool
    let select:()->Void
    let close:()->Void
    private var display:Browser {
        right.location.provider == .local && left.location.provider != .local ? left : right
    }
    var body:some View {
        HStack(spacing:5) {
            Button(action:select) {
                HStack(spacing:7) {
                    if left.loading || right.loading { ProgressView().controlSize(.mini) }
                    else { Image(systemName:display.location.symbol) }
                    Text(display.location.provider == .s3 && !display.location.bucket.isEmpty ? display.location.bucket+" / "+display.location.caption : display.projectTarget?.name ?? display.location.caption).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth:135,alignment:.leading)
                }.frame(height:30).contentShape(Rectangle())
            }.help(left.location.label+" ↔ "+right.location.label)
            Button(action:close) {
                Image(systemName:"xmark").font(.system(size:10,weight:.medium)).frame(width:20,height:24).contentShape(Rectangle())
            }.help("Close file tab").accessibilityLabel("Close file tab")
        }.padding(.leading,10).padding(.trailing,5).buttonStyle(.plain)
            .font(.system(size:12,weight:.medium)).foregroundStyle(active ? Ink.mint : Ink.quiet)
            .background(active ? Ink.highlight : Ink.subtle.opacity(0.45),in:RoundedRectangle(cornerRadius:8))
    }
}

struct Workspace:View {
    @EnvironmentObject var tabs:Tabs
    @ObservedObject var left:Browser
    @ObservedObject var right:Browser
    @EnvironmentObject var transfers:Transfers
    @State private var pending:TransferPlan?
    private var rightward:Bool { transfers.rightward }
    @State private var checkingDrop = false
    @State private var dropIssue:String?
    @State private var closingTab:FileTab?
    @State private var editingLocations:Project?
    private var fileStrip:some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {
                    ForEach(tabs.fileTabs) { tab in
                        FileTabLabel(left:tab.left,right:tab.right,active:tabs.currentFileTab === tab) {
                            tabs.selectFileTab(tab)
                        } close: {
                            if [tab.left,tab.right].contains(where:{ $0.location.provider != .local }) {
                                closingTab = tab
                            } else { tabs.closeFileTab(tab) }
                        }.id(tab.id)
                    }
                }
            }.onAppear { proxy.scrollTo(tabs.currentFileTab.id) }
        }.frame(height:31).disabled(checkingDrop)
    }
    private var locations:some View {
        Menu {
            if !tabs.projectFolders.isEmpty {
                Section(tabs.workspaceTitle) {
                    ForEach(tabs.projectFolders) { folder in
                        Button { tabs.openProjectFolder(folder) } label: { Label(folder.label,systemImage:folder.symbol) }
                    }
                }
            }
            if let item = tabs.projectStore.find(tabs.projectID) {
                Button("Edit project locations…") { editingLocations = item }
                Divider()
            }
            Menu("Open in left pane") { SavedHostMenu(pane:left) }.disabled(left.loading)
            Menu("Open in right pane") { SavedHostMenu(pane:right) }.disabled(right.loading)
        } label: {
            Label("Locations",systemImage:"folder")
        }.fixedSize().controlSize(.large).help("Project locations, S3 and SFTP").disabled(checkingDrop)
    }
    var source:Browser { rightward ? left : right }
    var destination:Browser { rightward ? right : left }
    var body:some View {
        VStack(spacing:15) {
            HStack(spacing:14) {
                PageHeading("Files","folder")
                if checkingDrop { ProgressView().controlSize(.small); Text("Checking files…").foregroundStyle(Ink.quiet) }
                Spacer()
                if transfers.busy && !source.chosen.isEmpty && !source.chosen.contains(where:{$0.folder}) {
                    Button(source.chosen.count == 1 ? "Queue file" : "Queue \(source.chosen.count) files") { review(rightward,source.chosen) }.buttonStyle(ActionStyle()).disabled(!destination.ready || !destination.location.acceptsFiles)
                }
                locations
                RowAction("New file tab · Open another pair of panes","plus",size:32) { tabs.newFileTab() }
                    .foregroundStyle(Ink.symbol).disabled(checkingDrop)
            }
            if tabs.fileTabs.count > 1 { fileStrip }
            HSplitView {
                Pane(pane:left,other:right,left:true,busy:false,review:{ review(true,$0) },drop:{ review(false,right.chosen) },finderDrop:{ reviewFinder($0,into:left,forward:false) }).padding(.trailing,6)
                Pane(pane:right,other:left,left:false,busy:false,review:{ review(false,$0) },drop:{ review(true,left.chosen) },finderDrop:{ reviewFinder($0,into:right,forward:true) }).padding(.leading,6)
            }
            transferBar
        }.pageInsets().background(Ink.canvas)
        .sheet(item:$editingLocations) { ProjectEditor(tabs:tabs,project:$0,section:.files) }
        .alert("Close file tab?",isPresented:Binding(get:{ closingTab != nil },set:{ if !$0 { closingTab = nil } }),presenting:closingTab) { tab in
            Button("Cancel",role:.cancel) {}
            Button("Close tab") { tabs.closeFileTab(tab) }
        } message: { _ in Text("Both panes will close. Saved locations and other tabs stay open. Queued and running transfers continue.") }
        .onChange(of:left.location) { _,_ in if !transfers.busy { transfers.clear() } }
        .onChange(of:right.location) { _,_ in if !transfers.busy { transfers.clear() } }
        .onChange(of:left.selection) { _,ids in select(true,ids) }
        .onChange(of:right.selection) { _,ids in select(false,ids) }
        .alert("Can’t add files",isPresented:Binding(get:{ dropIssue != nil },set:{ if !$0 { dropIssue = nil } })) {
            Button("OK") { dropIssue = nil }
        } message: { Text(dropIssue ?? "") }
        .sheet(item:$pending) { plan in
            ReviewCopy(plan:plan,queued:transfers.busy,reserved:transfers.reservedNames) { plan,jobs in
                transfers.start(plan,jobs:jobs,target:plan.rightward ? right : left)
            }
        }.sheet(isPresented:$transfers.showQueue) {
            VStack(alignment:.leading,spacing:14) {
                Text("Transfers").font(.title2.bold())
                Text(transfers.status).lineLimit(1)
                ProgressView(value:transfers.fraction).tint(Ink.mint)
                Text(transfers.current?.plan.to.label ?? "").foregroundStyle(Ink.quiet).lineLimit(2)
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(transfers.active.keys.sorted(),id:\.self) { i in
                            Label(transfers.active[i] ?? "",systemImage:"arrow.left.arrow.right")
                        }
                        ForEach(transfers.queue) { batch in
                            HStack {
                                Text("\(batch.jobs.count) queued → "+batch.plan.to.label)
                                Spacer()
                                RowAction("Remove queued transfer to "+batch.plan.to.label,"xmark") { transfers.removeQueued(batch.id) }
                            }
                        }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
                HStack {
                    if transfers.managed {
                        pauseAction
                        Button("Stop all",role:.destructive) {
                            transfers.removeQueued()
                            transfers.halt()
                        }.disabled(transfers.stop)
                    }
                    Spacer()
                    Button("Done") { transfers.showQueue = false }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width:480,height:340).formSurface()
        }.sheet(isPresented:$transfers.showIssues) {
            VStack(alignment:.leading,spacing:14) {
                Text("Files that couldn’t be copied").font(.title2.bold())
                ScrollView { Text(transfers.failures.joined(separator:"\n\n")).textSelection(.enabled) }
                Button("Done") { transfers.showIssues = false }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
            }.frame(width:440,height:260).padding(24).formSurface()
        }
    }
    func select(_ forward:Bool,_ ids:Set<Data>) {
        if !ids.isEmpty {
            transfers.rightward = forward
            (forward ? right : left).selection.removeAll()
            if !transfers.busy { transfers.clear() }
        }
    }
    func reviewFinder(_ urls:[URL],into target:Browser,forward:Bool) {
        guard !checkingDrop, pending == nil, target.ready, target.location.acceptsFiles else { return }
        let destination = target.location
        checkingDrop = true
        Task { @MainActor in
            defer { checkingDrop = false }
            do {
                let batch = try await Task.detached(priority:.userInitiated) { try FinderBatch(urls) }.value
                guard target.ready, target.location == destination else {
                    dropIssue = "The destination changed. Drop the files into the folder again."
                    return
                }
                pending = TransferPlan(items:batch.files,from:batch.source,to:destination,
                    existing:target.rows + transfers.reservedNames(at:destination),rightward:forward)
            } catch { dropIssue = error.localizedDescription }
        }
    }
    func review(_ forward:Bool,_ entries:[Entry]) {
        guard !checkingDrop else { return }
        let from = forward ? left : right, to = forward ? right : left
        guard from.ready, to.ready, to.location.acceptsFiles, !entries.isEmpty else { return }
        if entries.contains(where:{$0.folder}) {
            guard !transfers.busy else { return }
            transfers.clear()
            transfers.failures = ["Open a folder and select individual files to copy."]
            transfers.status = "Select files only"
            transfers.detail = "Open a folder to choose files inside it."
            return
        }
        pending = TransferPlan(items:entries,from:from.location,to:to.location,existing:to.rows+transfers.reservedNames(at:to.location),rightward:forward)
    }
    private var pauseAction:some View {
        RowAction(transfers.paused ? "Resume transfer" : "Pause transfer",transfers.paused ? "play.fill" : "pause.fill") {
            transfers.togglePause()
        }.disabled(transfers.stop)
    }
    @ViewBuilder var transferBar:some View {
        let files = source.chosen
        let verb = transferVerb(source.location,destination.location)
        let folders = files.contains(where:{$0.folder})
        HStack(spacing:14) {
            if !transfers.status.isEmpty {
                Image(systemName:transfers.busy ? "arrow.left.arrow.right" : transfers.failures.isEmpty && !transfers.stop ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(transfers.failures.isEmpty ? Ink.mint : Ink.warning).font(.title2)
                VStack(alignment:.leading,spacing:5) {
                    Text(transfers.status).fontWeight(.semibold)
                    if transfers.busy {
                        if transfers.fraction == 0 && !transfers.paused { ProgressView().progressViewStyle(.linear) }
                        else { ProgressView(value:transfers.fraction).tint(Ink.mint) }
                    }
                    Text(transfers.detail).font(.callout).foregroundStyle(Ink.quiet).help(transfers.detail)
                }
                Spacer()
                if transfers.busy {
                    Button("Queue (\(transfers.queue.count + 1))") { transfers.showQueue = true }
                    if transfers.managed {
                        pauseAction
                    }
                    if transfers.managed {
                        RowAction("Stop this batch and continue with the next one","stop.fill") { transfers.halt() }
                            .disabled(transfers.stop)
                    } else {
                        Button(transfers.stop ? "Stopping…" : "Stop after file") { transfers.halt() }.disabled(transfers.stop)
                    }
                } else {
                    if !transfers.retries.isEmpty {
                        Button("Retry failed") {
                            for batch in transfers.retries { transfers.start(batch.plan,jobs:batch.jobs,target:batch.target) }
                        }
                    }
                    if !transfers.failures.isEmpty { Button("Details") { transfers.showIssues = true } }
                    if let url = transfers.revealURL { RowAction("Show in Finder","folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                    Button { transfers.clear() } label:{ Image(systemName:"xmark") }.buttonStyle(.plain).help("Dismiss")
                }
            } else if files.isEmpty {
                Image(systemName:"arrow.left.arrow.right").font(.title3).foregroundStyle(Ink.mint)
                VStack(alignment:.leading,spacing:4) {
                    Text("Transfer files").fontWeight(.semibold)
                    Text("Drag files from Finder or between panes to review a copy.").foregroundStyle(Ink.quiet)
                }
                Spacer()
            } else {
                Image(systemName:files.count > 1 ? "doc.on.doc.fill" : files[0].artwork.0).font(.title2).foregroundStyle(Ink.mint)
                VStack(alignment:.leading,spacing:4) {
                    Text(files.count == 1 ? files[0].name : "\(files.count) items selected").fontWeight(.semibold)
                    Text(folders ? "Open the folder to select files inside." : !destination.location.acceptsFiles ? "Open a destination bucket first." : formattedBytes(files.reduce(0){ $0+($1.size ?? 0) })+"  ·  "+destination.location.label).foregroundStyle(Ink.quiet).font(.callout)
                }
                Spacer()
                if files.count == 1 && folders {
                    Button("Open folder") { source.navigate(source.location.entering(files[0].name)) }.buttonStyle(ActionStyle())
                } else {
                    Button { review(rightward,files) } label: {
                        HStack {
                            if !rightward { Image(systemName:"arrow.left") }
                            Text(verb+" to "+destination.location.caption).lineLimit(1).truncationMode(.middle)
                            if rightward { Image(systemName:"arrow.right") }
                        }
                    }.buttonStyle(ActionStyle()).frame(maxWidth:250,alignment:.trailing).layoutPriority(1)
                        .disabled(folders || !destination.ready || !destination.location.acceptsFiles)
                }
            }
        }.lineLimit(1).truncationMode(.middle).padding(.horizontal,18).frame(height:68).surface()
    }
}
