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
    var id = UUID()
    var project:UUID?
    var sourceLink:ProjectLink?
    var destinationLink:ProjectLink?
    let items:[Entry]
    let from:Location
    var to:Location
    var existing:[Entry]
    let rightward:Bool
    // A ceiling only. Existing journals keep their original request limit.
    var parallelism = 12
    var recursive:Bool { items.contains { $0.folder } }
    var verb:String { transferVerb(from,to) }
    var logTarget:String { from.logTarget+" → "+to.logTarget }
}

struct TransferMark:View {
    let verb:String
    var size:CGFloat = 40
    var symbol:String {
        switch verb {
        case "Upload": return "arrow.up"
        case "Download": return "arrow.down"
        case "Transfers": return "arrow.up.arrow.down"
        default: return "doc.on.doc"
        }
    }
    var body:some View {
        Image(systemName:symbol).font(.system(size:size*0.45,weight:.semibold))
            .foregroundStyle(Ink.mint)
            .frame(width:size,height:size)
            .background(Ink.mint.opacity(0.09).gradient,in:Circle())
            .overlay(Circle().strokeBorder(Ink.mint.opacity(0.13)))
            .accessibilityHidden(true)
    }
}

struct TransferSummary:View {
    let plan:TransferPlan
    let title:String
    let size:String?
    var changeFolder:(()->Void)?
    var body:some View {
        VStack(spacing:16) {
            HStack(spacing:12) {
                TransferMark(verb:plan.verb)
                Text(title).font(.system(size:20,weight:.semibold)).tracking(-0.4)
                Spacer(minLength:6)
                if let size {
                    Text(size).font(.system(size:14,weight:.medium)).monospacedDigit().foregroundStyle(Ink.quiet)
                }
            }
            VStack(spacing:0) {
                endpoint("From",plan.from)
                Divider().padding(.leading,46)
                endpoint("To",plan.to,change:changeFolder)
            }.surface(13)
        }
    }
    private func endpoint(_ role:String,_ location:Location,change:(()->Void)? = nil) -> some View {
        let address = location.label.safeDisplay
        return HStack(spacing:11) {
            Image(systemName:location.symbol).font(.system(size:16)).foregroundStyle(Ink.symbol)
                .frame(width:22).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:3) {
                HStack(spacing:5) {
                    Text(role).foregroundStyle(Ink.quiet)
                    Text(location.providerTitle).fontWeight(.medium)
                    if let server = location.endpoint,!server.isEmpty {
                        Text(server.safeDisplay).foregroundStyle(Ink.quiet).lineLimit(1).truncationMode(.middle).help(server.safeDisplay)
                    }
                }.font(.callout)
                Text(address).lineLimit(2).truncationMode(.middle).help(address).textSelection(.enabled)
            }
            Spacer(minLength:0)
            if let change {
                Button("Change…",action:change).controlSize(.small)
                    .accessibilityLabel("Change save folder").help("Choose a different save folder")
            }
        }.padding(.horizontal,14).padding(.vertical,11)
    }
}

struct TransferPreview:View {
    let jobs:[CopyItem]
    var body:some View {
        if jobs.isEmpty {
            Text("No items left to copy").foregroundStyle(Ink.quiet).frame(maxWidth:.infinity,minHeight:52).surface(10)
        } else {
            ScrollView {
                LazyVStack(spacing:0) {
                    ForEach(jobs) { job in
                        let renamed = job.target != job.entry.name
                        let name = renamed ? job.entry.name.safeDisplay + " → " + job.displayPath : job.displayPath
                        HStack(spacing:9) {
                            Image(systemName:job.entry.artwork.0).frame(width:18)
                                .foregroundStyle(job.entry.folder ? Ink.mint : Ink.symbol)
                            Text(name).lineLimit(1).truncationMode(.middle).help(name)
                            Spacer(minLength:5)
                            if let size = job.entry.size,!job.entry.folder {
                                Text(formattedBytes(size)).foregroundStyle(Ink.quiet).monospacedDigit()
                            }
                        }.frame(height:28).font(.callout)
                    }
                }.padding(.horizontal,12).padding(.vertical,6)
            }.frame(height:CGFloat(min(4,jobs.count))*28+12).surface(11)
        }
    }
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
        let versions = Dictionary(plan.existing.compactMap { row in row.folder ? nil : row.version.map { (Data(row.name.utf8),$0) } },uniquingKeysWith:{ first,_ in first })
        let canReplace = download && conflicts > 0 && unique.allSatisfy { $0.entry.name == $0.target || versions[Data($0.entry.name.utf8)] != nil }
        let replace = canReplace && choice == .replace
        let jobs = replace ? plan.items.map { CopyItem(replacing:versions[Data($0.name.utf8)],entry:$0,target:$0.name) } :
            single ? [CopyItem(entry:plan.items[0],target:newName)] : choice == .keep ? unique : CopyItem.plan(plan.items,existing:plan.existing,keepBoth:false)
        let collision = single && !replace && plan.existing.contains { $0.name == newName }
        let invalid = single && (newName.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || (try? validateName(newName)) == nil)
        let knownSize = jobs.reduce(Int64(0)) { $0 + ($1.entry.size ?? 0) }
        let size = jobs.contains { $0.entry.size == nil } ? nil : formattedBytes(knownSize)
        VStack(alignment:.leading,spacing:14) {
            TransferSummary(plan:plan,title:plan.verb + (single ? " file" : " \(plan.items.count) files"),
                            size:size,changeFolder:download ? chooseFolder : nil)
                .disabled(loading)
            if loading { ProgressView("Checking destination…").controlSize(.small) }
            if !issue.isEmpty { Text(issue.safeDisplay).foregroundStyle(Ink.warning) }
            if single {
                HStack(spacing:14) {
                    Text("Save as").foregroundStyle(Ink.quiet)
                    TextField("Filename",text:replace ? .constant(plan.items[0].name) : $newName)
                        .controlSize(.large).disabled(replace || loading)
                }
                if collision { Text("This name is taken. Choose another name.").foregroundStyle(Ink.warning) }
                else if !replace && newName != plan.items[0].name {
                    Text("Original name · "+plan.items[0].name.safeDisplay).font(.callout).lineLimit(2).foregroundStyle(Ink.quiet)
                }
            } else {
                TransferPreview(jobs:jobs)
            }
            if conflicts > 0 && (!single || canReplace) {
                VStack(alignment:.leading,spacing:7) {
                    Text(conflicts == 1 ? "1 file already exists" : "\(conflicts) files already exist").font(.callout.weight(.medium))
                    ChoiceStrip("Existing files",$choice,[Conflict.keep] + (single ? [] : [.skip]) + (canReplace ? [.replace] : [])) {
                        $0 == .keep ? "Keep both" : $0 == .skip ? "Skip existing" : "Replace"
                    }
                    if replace {
                        Label("Existing files will be replaced after download.",systemImage:"exclamationmark.triangle")
                            .foregroundStyle(Ink.warning).font(.callout)
                    }
                }
            }
            Divider()
            HStack(spacing:10) {
                if !single && jobs.count != plan.items.count {
                    Text("\(jobs.count) of \(plan.items.count) files").foregroundStyle(Ink.quiet).font(.callout)
                }
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
                Button(queued ? "Add to queue" : plan.verb) {
                    if replace { warning = true }
                    else { dismiss(); confirm(plan,jobs) }
                }.buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction).disabled(loading || !issue.isEmpty || collision || (!replace && invalid) || jobs.isEmpty)
            }
        }.padding(22).frame(width:528).formSurface()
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
    @Published var retries:[Batch] = []
    @Published var current:Batch?
    @Published var lastID:UUID?
    @Published var showQueue = false
    @Published var rightward = true
    struct Batch:Identifiable {
        var id:UUID { plan.id }
        let plan:TransferPlan
        let jobs:[CopyItem]
        let target:Browser
        var cleanup = false
        var prepared:Task<TransferTicket,Error>?
    }
    private let board = TransferBoard.shared
    private var control = DownloadControl()
    func reservedNames(at destination:Location) -> [Entry] {
        (queue + (current.map { [$0] } ?? [])).filter { $0.plan.to == destination }.flatMap { batch in
            batch.jobs.compactMap { $0.targetParents.isEmpty ? $0.root : nil }
        }
    }
    func clear() {
        guard !busy else { return }
        status = ""; detail = ""; failures = []; revealURL = nil; stop = false; fraction = 0
        retries = []; lastID = nil
    }
    func pause() {
        guard !stop else { return }
        paused = true
        halt()
    }
    func halt() {
        stop = true
        control.set(paused:false,cancel:true)
    }
    func removeQueued(_ id:UUID? = nil) {
        for batch in queue where id == nil || batch.id == id {
            Task {
                do {
                    let ticket = try await batch.prepared?.value
                    board.rows[batch.id]?.ticket = ticket
                    board.rows[batch.id]?.state = batch.cleanup ? .cleanup : .stopped
                } catch { board.warning = "Couldn’t save a queued transfer. Review it before quitting." }
                board.rows[batch.id]?.owner = nil
            }
        }
        queue.removeAll { id == nil || $0.id == id }
    }
    func start(_ plan:TransferPlan,jobs:[CopyItem],target:Browser,cleanup:Bool = false) {
        guard !jobs.isEmpty,board.rows[plan.id]?.owner == nil else { return }
        let previous = board.rows[plan.id]
        if previous?.state == .complete || previous?.state == .preparing { return }
        let restore = previous?.ticket != nil
        board.rows[plan.id] = TransferBoard.Row(id:plan.id,project:plan.project,verb:plan.verb,
            count:previous?.count ?? jobs.count,ticket:previous?.ticket,state:.preparing,
            progress:previous?.progress ?? TransferProgress(),owner:self,sourceUnlocked:previous?.sourceUnlocked ?? false)
        let prepared = Task.detached(priority:.userInitiated) {
            if restore {
                let existing = try TransferJournal(plan.id)
                if cleanup { try existing.markCleanup() }
                return try existing.load()
            }
            let ticket = try TransferTicket(plan,jobs)
            try TransferJournal(plan.id,create:true).save(ticket)
            return ticket
        }
        queue.append(Batch(plan:plan,jobs:jobs,target:target,cleanup:cleanup,prepared:prepared))
        Task {
            if let ticket = try? await prepared.value,board.rows[plan.id]?.state == .preparing {
                board.rows[plan.id]?.ticket = ticket
                board.rows[plan.id]?.state = .queued
            }
        }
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
            if !failures.isEmpty { status += " · \(failures.count) failed"; detail = failures[0] }
        }
    }
    private func run(_ batch:Batch) async {
        let plan = batch.plan,id = batch.id
        current = batch
        lastID = id
        stop = false; paused = false; managed = true
        control = DownloadControl(limit:plan.parallelism)
        let gate = control
        status = "Saving transfer…"; fraction = 0; detail = ""
        ActivityLog.shared.record(.transfers,plan.verb+" started",plan.logTarget)
        defer {
            board.rows[id]?.owner = nil
            current = nil
        }
        do {
            guard let ticket = try await batch.prepared?.value else { throw TransferJournalError() }
            board.rows[id]?.ticket = ticket
            board.rows[id]?.state = .running
            for link in [plan.sourceLink,plan.destinationLink].compactMap({$0}) {
                guard ProjectCatalog.current().available(link) else { throw Failure("The saved connection changed or was removed.") }
            }
            status = batch.cleanup ? "Cleaning up…" : "Checking transfer…"
            let update:(TransferProgress)->Void = { [weak self] value in
                DispatchQueue.main.async {
                    guard let self,self.current?.id == id else { return }
                    self.board.update(id,value)
                    self.status = value.message.isEmpty ? plan.verb + " · " + value.active : value.message
                    if let row = self.board.rows[id] {
                        self.detail = row.detail
                        self.fraction = row.total.map { $0 > 0 ? min(1,Double(value.displayed)/Double($0)) : 0 } ?? 0
                    }
                }
            }
            let (failed,issues,progress) = try await Task.detached(priority:.userInitiated) {
                let journal = try TransferJournal(id)
                let worker = TransferWorker(plan,journal,gate,emit:update)
                try worker.run(cleanup:batch.cleanup)
                return (worker.failed,worker.failures,worker.progress)
            }.value
            board.update(id,progress)
            failures += issues
            board.rows[id]?.state = failed.isEmpty ? .complete : .review
            board.rows[id]?.note = batch.cleanup ? "Discarded partials. Completed files and folders were kept." : issues.first ?? ""
            if !failed.isEmpty { retries.append(Batch(plan:plan,jobs:failed,target:batch.target)) }
            status = batch.cleanup ? "Cleanup complete" : "\(progress.completed) of \(ticket.items.count) copied"
            detail = plan.to.label.safeDisplay
            fraction = failed.isEmpty ? 1 : fraction
            let failedIDs = Set(failed.map(\.token))
            let last = batch.jobs.last { !failedIDs.contains($0.token) }?.root
            if !batch.cleanup,let last,plan.to.provider == .local { revealURL = URL(fileURLWithPath:plan.to.child(last.name)) }
            if !batch.cleanup,batch.target.location == plan.to && !batch.target.loading {
                batch.target.refreshAfterTransfer(plan.to,highlight:last?.id)
            }
            ActivityLog.shared.record(.transfers,status,plan.logTarget,failed.isEmpty ? .success : .failed)
        } catch {
            let cancelled = error is CancellationError
            board.rows[id]?.state = batch.cleanup ? .cleanup : cancelled ? (paused ? .paused : .stopped) : .review
            status = cancelled ? (paused ? "Paused" : "Stopped") : "Needs review"
            let known = error is Failure || error is TransferJournalError || error is S3RequestFailure
            detail = cancelled ? "Open Transfers to continue." :
                (known ? error.localizedDescription : "Check transfer storage and the original connection.")
            board.rows[id]?.note = detail
            if !cancelled { failures.append(detail) }
            ActivityLog.shared.record(.transfers,status,plan.logTarget,cancelled ? .stopped : .failed)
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

private struct RecentTransferActions:View {
    @ObservedObject var board = TransferBoard.shared
    @ObservedObject var transfers:Transfers
    let tabs:Tabs

    var body:some View {
        let row = transfers.lastID.flatMap { board.rows[$0] }
        let retryable = transfers.retries.filter { board.rows[$0.id]?.state == .review }
        if !retryable.isEmpty {
            Button("Retry failed") {
                for batch in retryable where board.rows[batch.id]?.state == .review {
                    transfers.start(batch.plan,jobs:batch.jobs,target:batch.target)
                }
            }
        } else if let row,row.idleDownload && (row.state == .paused || row.state == .stopped) {
            Button("Resume") { board.resume(row,in:tabs) }
        }
        if let row,row.idleDownload {
            RemoveTransferButton(row:row) { transfers.clear() }
                .labelStyle(.iconOnly).help("Remove download and keep completed files")
        }
        if !transfers.failures.isEmpty {
            RowAction("View errors","exclamationmark.circle") { transfers.showIssues = true }
        }
        if let url = transfers.revealURL ?? row?.localFolder {
            RowAction("Show in Finder","folder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
        RowAction("Manage transfers","list.bullet") { transfers.showQueue = true }
        RowAction("Dismiss","xmark") { transfers.clear() }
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
                if transfers.busy && source.ready && !source.chosen.isEmpty && source.location.acceptsFiles {
                    Button("Add to queue") { review(rightward,source.chosen) }.buttonStyle(ActionStyle()).disabled(!source.ready || !destination.ready || !destination.location.acceptsFiles)
                }
                Button { transfers.showQueue = true } label: { Label("Transfers",systemImage:"arrow.up.arrow.down") }
                    .help("All transfers and interrupted jobs")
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
            let begin:(TransferPlan,[CopyItem])->Void = { plan,jobs in
                var route = plan
                route.project = tabs.projectID
                let origin = plan.rightward ? left : right, destination = plan.rightward ? right : left
                if (plan.from.fileLink != nil && (!origin.ready || origin.location != plan.from)) ||
                   (plan.to.fileLink != nil && (!destination.ready || destination.location != plan.to)) {
                    dropIssue = "The SFTP folder changed or disconnected. Reconnect and review the transfer again."
                    return
                }
                if origin.location == plan.from { route.sourceLink = origin.projectTarget }
                if destination.location == plan.to { route.destinationLink = destination.projectTarget }
                transfers.start(route,jobs:jobs,target:destination)
            }
            if plan.recursive {
                FolderReview(plan:plan,queued:transfers.busy,reserved:transfers.reservedNames,confirm:begin)
            } else {
                ReviewCopy(plan:plan,queued:transfers.busy,reserved:transfers.reservedNames,confirm:begin)
            }
        }.sheet(isPresented:$transfers.showQueue) {
            TransferDashboard(tabs:tabs)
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
                let batch = try await Task.detached(priority:.userInitiated) { try FinderBatch(urls,allowFolders:true) }.value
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
        guard from.ready, from.location.acceptsFiles, to.ready, to.location.acceptsFiles, !entries.isEmpty else { return }
        pending = TransferPlan(items:entries,from:from.location,to:to.location,existing:to.rows+transfers.reservedNames(at:to.location),rightward:forward)
    }
    private var pauseAction:some View {
        RowAction("Pause and keep progress","pause.fill") {
            transfers.pause()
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
                    RowAction("Show transfer details","list.bullet") { transfers.showQueue = true }
                    pauseAction
                    RowAction("Stop this batch and continue with the next one","stop.fill") { transfers.halt() }
                        .disabled(transfers.stop)
                } else {
                    RecentTransferActions(transfers:transfers,tabs:tabs)
                }
            } else if !files.isEmpty && (source.showingSnapshot || destination.showingSnapshot) {
                Image(systemName:"arrow.clockwise").foregroundStyle(Ink.quiet)
                Text("Refresh the SFTP folder before transferring.").foregroundStyle(Ink.quiet)
                Button("Refresh") { (source.showingSnapshot ? source : destination).refresh() }
                    .disabled(source.loading || destination.loading)
                Spacer()
            } else if files.isEmpty {
                Image(systemName:"arrow.left.arrow.right").font(.title3).foregroundStyle(Ink.mint)
                VStack(alignment:.leading,spacing:4) {
                    Text("Transfer files").fontWeight(.semibold)
                    Text("Drag files or folders from Finder or between panes.").foregroundStyle(Ink.quiet)
                }
                Spacer()
            } else {
                Image(systemName:files.count > 1 ? "doc.on.doc.fill" : files[0].artwork.0).font(.title2).foregroundStyle(Ink.mint)
                VStack(alignment:.leading,spacing:4) {
                    Text(files.count == 1 ? files[0].name : "\(files.count) items selected").fontWeight(.semibold)
                    Text(!source.location.acceptsFiles || !destination.location.acceptsFiles ? "Open a bucket first." : folders ? "Review contents before copying" : formattedBytes(files.reduce(0){ $0+($1.size ?? 0) })+"  ·  "+destination.location.label).foregroundStyle(Ink.quiet).font(.callout)
                }
                Spacer()
                if !source.location.acceptsFiles {
                    Button("Open bucket") { source.navigate(source.location.entering(files[0].name)) }.buttonStyle(ActionStyle()).disabled(files.count != 1)
                } else {
                    Button { review(rightward,files) } label: {
                        HStack {
                            if !rightward { Image(systemName:"arrow.left") }
                            Text(verb+" to "+destination.location.caption).lineLimit(1).truncationMode(.middle)
                            if rightward { Image(systemName:"arrow.right") }
                        }
                    }.buttonStyle(ActionStyle()).frame(maxWidth:250,alignment:.trailing).layoutPriority(1)
                        .disabled(!source.ready || !destination.ready || !destination.location.acceptsFiles)
                }
            }
        }.lineLimit(1).truncationMode(.middle).padding(.horizontal,18).frame(height:68).surface()
    }
}
