import SwiftUI

// Use a short moving window of useful file bytes. A single network callback
// or a late UI refresh should not set the transfer speed and ETA.
struct TransferRate {
    private var samples = [(time:TimeInterval,bytes:Int64)]()
    private var rate:Double = 0

    mutating func sample(_ bytes:Int64,now:TimeInterval) -> Double {
        if let last = samples.last {
            if bytes < last.bytes || now < last.time {
                samples.removeAll(keepingCapacity:true)
                rate = 0
            } else if now-last.time < 0.25 { return rate }
        }
        samples.append((now,bytes))
        while samples.count > 2 && samples[1].time <= now-6 { samples.removeFirst() }
        if let start = samples.first,now-start.time >= 1 {
            rate = Double(bytes-start.bytes)/(now-start.time)
        }
        return rate
    }
}

@MainActor final class TransferBoard:ObservableObject {
    static let shared = TransferBoard()
    enum State:String,CaseIterable {
        case preparing = "Saving",queued = "Queued",running = "Running",paused = "Paused",stopped = "Stopped"
        case review = "Needs review",cleanup = "Cleanup pending",complete = "Complete"
    }
    struct Row:Identifiable {
        let id:UUID
        let project:UUID?
        let verb:String
        let count:Int
        var ticket:TransferTicket?
        var state:State
        var progress = TransferProgress()
        var note = ""
        var speed:Double = 0
        var rate = TransferRate()
        weak var owner:Transfers?
        var sourceUnlocked = false
        var idleUploadCleanup:Bool {
            owner == nil && state == .cleanup && ticket?.from.provider == .local && ticket?.to.provider == .sftp
        }
        var idleDownload:Bool {
            guard owner == nil,[State.paused,.stopped,.review,.cleanup].contains(state),let ticket else { return false }
            return ticket.to.provider == .local && ticket.from.provider != .local
        }
        var localFolder:URL? {
            guard let ticket else { return nil }
            let endpoint = ticket.to.provider == .local ? ticket.to : ticket.from
            return endpoint.provider == .local ? URL(fileURLWithPath:endpoint.path,isDirectory:true) : nil
        }
        var total:Int64? { ticket?.total }
        var detail:String {
            let size = formattedBytes(progress.displayed) + (total.map { " / " + formattedBytes($0) } ?? "")
            let items = count > 1 ? "\(progress.completed) of \(count) items   ·   " : ""
            var text = items + (state == .complete ? formattedBytes(progress.displayed) : size)
            if state == .running && speed > 0 && progress.message.isEmpty {
                text += "   ·   " + formattedBytes(Int64(speed)) + "/s"
                if let total,total > progress.displayed {
                    let seconds = ceil(Double(total-progress.displayed)/speed)
                    if seconds < 60 { text += "   ·   \(Int(seconds))s left" }
                    else if seconds < 3600 { text += "   ·   ~\(Int(ceil(seconds/60)))m left" }
                    else if seconds < 86400 { text += "   ·   ~\(Int(seconds/3600))h \(Int(seconds/60)%60)m left" }
                    else { text += "   ·   Over a day left" }
                }
            }
            return text
        }
    }
    @Published var rows:[UUID:Row] = [:]
    @Published var warning = ""
    private var loaded = false
    private(set) var discovering = false
    func load() {
        guard !loaded else { return }
        loaded = true
        discovering = true
        Task {
            defer { discovering = false }
            do {
                let (snapshots,damaged) = try await Task.detached { try TransferJournal.discover() }.value
                for snap in snapshots where rows[snap.ticket.id] == nil {
                    let ticket = snap.ticket
                    let verb = ticket.from.provider == .local ? (ticket.to.provider == .local ? "Copy" : "Upload") : "Download"
                    rows[ticket.id] = Row(id:ticket.id,project:ticket.project,verb:verb,count:ticket.items.count,
                        ticket:ticket,state:snap.cleanup ? .cleanup : .paused,
                        progress:TransferProgress(completed:snap.completed,committed:snap.verified,payload:snap.payload,validation:snap.validation),
                        note:snap.cleanup ? "" : "Open the original connection in Files to resume.",sourceUnlocked:snap.sourceUnlocked)
                }
                if damaged > 0 { warning = "\(damaged) unreadable batches isolated. Keep these records for recovery." }
            } catch { warning = "Couldn’t load all transfers. Check storage permissions and other running copies." }
        }
    }
    func update(_ id:UUID,_ progress:TransferProgress) {
        guard var row = rows[id],row.owner != nil else { return }
        if progress.message.isEmpty {
            row.speed = row.rate.sample(progress.displayed,now:ProcessInfo.processInfo.systemUptime)
        } else {
            row.speed = 0
            row.rate = TransferRate()
        }
        row.progress = progress
        rows[id] = row
    }
    func stopRunning() {
        let owners = rows.values.compactMap(\.owner)
        for owner in owners { owner.removeQueued(); owner.halt() }
    }
    func removeIdleTransfer(_ id:UUID) async throws {
        guard let row = rows[id],row.idleDownload || row.idleUploadCleanup else {
            throw Failure("This transfer changed. Review it in Transfers.")
        }
        let download = row.idleDownload
        rows[id]?.state = .preparing
        do {
            try await Task.detached(priority:.userInitiated) {
                let journal = try TransferJournal(id)
                if download { try journal.discardDownload() }
                else { try journal.archiveUploadCleanup() }
            }.value
            rows[id] = nil
        } catch {
            // A competing lease can fail before the user’s discard was saved.
            let pending = await Task.detached { (try? TransferJournal(id).needsCleanup) == true }.value
            rows[id]?.state = pending ? .cleanup : row.state
            rows[id]?.note = error.localizedDescription
            throw error
        }
    }
    func unlockSource(_ id:UUID) async {
        guard let row = rows[id],row.idleUploadCleanup,!row.sourceUnlocked else { return }
        rows[id]?.state = .preparing
        defer { rows[id]?.state = .cleanup }
        do {
            try await Task.detached { try TransferJournal(id).unlockUploadSource() }.value
            rows[id]?.sourceUnlocked = true
            rows[id]?.note = ""
        } catch {
            rows[id]?.note = "Couldn’t unlock the source. " + error.localizedDescription
        }
    }
    func resume(_ requested:Row,in tabs:Tabs,discard:Bool = false) {
        guard let row = rows[requested.id],row.owner == nil,row.state != .preparing,row.state != .complete,
              let ticket = row.ticket else { return }
        do {
            guard tabs.projectID == ticket.project else { throw Failure("Open the original project first.") }
            func resolve(_ endpoint:TransferEndpoint) throws -> (Location,ProjectLink?) {
                if endpoint.provider == .local { return (Location(path:endpoint.path),nil) }
                for pane in tabs.filePanes where pane.ready && pane.visited && pane.location.provider == endpoint.provider {
                    let link = pane.projectTarget
                    if let link,!ProjectCatalog.current().available(link) { continue }
                    if (try? endpoint.require(pane.location,link:link)) != nil { return (pane.location,link) }
                }
                throw Failure("Reconnect the original service and open its original folder. Check that its saved settings still match.")
            }
            let (source,a) = try resolve(ticket.from)
            let (dest,b) = try resolve(ticket.to)
            let plan = TransferPlan(id:ticket.id,project:ticket.project,sourceLink:a,destinationLink:b,
                items:ticket.items.filter { $0.sourceParents.isEmpty }.map(\.entry),from:source,to:dest,existing:[],
                rightward:ticket.rightward,parallelism:ticket.lanes)
            let target = tabs.filePanes.first { $0.location == dest } ?? tabs.right
            tabs.transfers.start(plan,jobs:ticket.items,target:target,cleanup:discard || row.state == .cleanup)
        } catch {
            rows[row.id]?.note = error.localizedDescription
            if discard {
                rows[row.id]?.state = .preparing
                Task {
                    do {
                        try await Task.detached { try TransferJournal(row.id).markCleanup() }.value
                        rows[row.id]?.state = .cleanup
                    } catch {
                        rows[row.id]?.state = row.state
                        warning = "Couldn’t save the cleanup request. Keep the original transfer."
                    }
                }
            }
        }
    }
}

private extension TransferBoard.State {
    var rank:Int {
        switch self {
        case .running: return 0
        case .preparing,.queued: return 1
        case .review,.cleanup: return 2
        case .paused,.stopped: return 3
        case .complete: return 4
        }
    }
    var tint:Color {
        switch self {
        case .review,.cleanup: return Ink.warning
        case .running: return Ink.mint
        case .complete: return Ink.live
        default: return Ink.quiet
        }
    }
}

struct RemoveTransferButton:View {
    let row:TransferBoard.Row
    var removed:()->Void = {}
    @State private var confirm = false
    @State private var issue:String?

    private var title:String { row.idleDownload ? "Remove download" : "Remove from list" }
    private var message:String {
        let name = row.ticket?.items.first?.displayPath ?? row.verb
        let scope = row.count > 1 ? "\(name) · \(row.count) items" : name
        let explanation = row.idleDownload ?
            "Delete the unfinished parts of this download from your Mac? Completed files and folders stay in place. You can’t resume this download." :
            "Remove this upload from Transfers and release its local files? Nothing will be deleted from your Mac or the server. Unfinished files may remain on the server and cleanup won’t be retried."
        return scope + "\n\n" + explanation
    }
    var body:some View {
        Button { confirm = true } label: { Label(title + "…",systemImage:"trash") }
            .alert(title + "?",isPresented:$confirm) {
                Button("Cancel",role:.cancel) {}
                Button(title,role:.destructive) {
                    Task {
                        do {
                            try await TransferBoard.shared.removeIdleTransfer(row.id)
                            removed()
                        } catch { issue = error.localizedDescription }
                    }
                }
            } message: { Text(message) }
            .alert("Couldn’t remove transfer",isPresented:Binding(get:{issue != nil},set:{if !$0 {issue = nil}})) {
                Button("OK",role:.cancel) {}
            } message: { Text(issue ?? "") }
    }
}

struct TransferDashboard:View {
    @ObservedObject var board = TransferBoard.shared
    @ObservedObject var tabs:Tabs
    @Environment(\.dismiss) private var dismiss
    @State private var filter:TransferBoard.State?
    @State private var projectOnly = false
    @State private var discard:TransferBoard.Row?
    @State private var unlock:TransferBoard.Row?
    var body:some View {
        let visible = board.rows.values.filter {
            (!projectOnly || $0.project == tabs.projectID) && (filter == nil || $0.state == filter)
        }.sorted {
            if $0.state.rank != $1.state.rank { return $0.state.rank < $1.state.rank }
            return $0.id.uuidString < $1.id.uuidString
        }
        let finished = visible.filter { $0.state == .complete && $0.owner == nil }
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:10) {
                TransferMark(verb:"Transfers",size:35)
                Text("Transfers").font(.system(size:20,weight:.semibold)).tracking(-0.4)
                Spacer()
                Toggle("This project",isOn:$projectOnly).toggleStyle(.switch).controlSize(.small)
                Picker("Status",selection:$filter) {
                    Text("All states").tag(TransferBoard.State?.none)
                    ForEach(TransferBoard.State.allCases,id:\.self) { value in Text(value.rawValue).tag(Optional(value)) }
                }.labelsHidden().frame(width:146)
            }
            if !board.warning.isEmpty {
                Text(board.warning).foregroundStyle(Ink.warning)
                Button("Show transfer records") { NSWorkspace.shared.open(TransferJournal.root) }
            }
            if visible.isEmpty {
                if filter != nil || projectOnly {
                    ContentUnavailableView {
                        Label("No matching transfers",systemImage:"line.3.horizontal.decrease.circle")
                    } actions: {
                        Button("Show all transfers") { filter = nil; projectOnly = false }
                    }
                } else {
                    ContentUnavailableView("No transfers",systemImage:"tray",description:Text("Drag a file or folder between panes to get started."))
                }
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:10) {
                        ForEach(visible) { row in card(row) }
                    }
                }
            }
            Divider()
            HStack {
                if !finished.isEmpty {
                    Button("Clear completed") {
                        for row in finished { board.rows[row.id] = nil }
                    }.buttonStyle(.plain).foregroundStyle(Ink.quiet).help("Dismiss completed transfers in this view. Files stay in place.")
                } else if visible.contains(where:{ $0.state == .running }) {
                    Text("Transfers continue when you close this window.").font(.callout).foregroundStyle(Ink.quiet)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width:620,height:480).formSurface()
        .alert("Discard unfinished work?",isPresented:Binding(get:{discard != nil},set:{if !$0 {discard = nil}}),presenting:discard) { row in
            Button("Cancel",role:.cancel) {}
            Button("Discard",role:.destructive) { board.resume(row,in:tabs,discard:true) }
        } message: { row in Text((row.ticket?.items.first?.displayPath ?? row.verb) + "\n\nOnly this job’s partial files and multipart upload will be removed. Completed files and folders stay in place. Reconnect to retry offline cleanup.") }
        .alert("Unlock local files?",isPresented:Binding(get:{unlock != nil},set:{if !$0 {unlock = nil}}),presenting:unlock) { row in
            Button("Cancel",role:.cancel) {}
            Button("Unlock source") { Task { await board.unlockSource(row.id) } }
        } message: { row in
            Text("This releases all local files in this discarded upload. No files will be deleted. If you move or change the originals, Shurongo may be unable to verify and remove the partial files on the SFTP server.")
        }
    }
    private func card(_ row:TransferBoard.Row) -> some View {
        let project = row.project.map { tabs.projectStore.find($0)?.name ?? "Missing project" } ?? "General"
        let route = row.ticket.map { $0.from.provider.rawValue + " → " + $0.to.provider.rawValue } ?? "Preparing"
        let title = row.ticket?.items.first.map { item in
            row.count == 1 ? item.displayPath : item.displayPath + "  ·  \(row.count) items"
        } ?? row.verb
        return VStack(alignment:.leading,spacing:10) {
            HStack(spacing:10) {
                TransferMark(verb:row.verb,size:36)
                VStack(alignment:.leading,spacing:3) {
                    Text(title).font(.headline).lineLimit(1).truncationMode(.middle).help(title)
                    Text(route+"  ·  "+project).font(.callout).foregroundStyle(Ink.quiet).lineLimit(1)
                }
                Spacer(minLength:0)
                Text(row.idleDownload && row.state == .cleanup ? "Unfinished" : row.state.rawValue).font(.system(size:11,weight:.medium))
                    .padding(.horizontal,8).padding(.vertical,4)
                    .foregroundStyle(row.state.tint).background(row.state.tint.opacity(0.09),in:Capsule()).fixedSize()
                HStack(spacing:2) { actions(row) }.foregroundStyle(Ink.symbol)
            }
            if row.state != .complete,let total = row.total,total > 0 {
                let fraction = min(1,max(0,Double(row.progress.displayed)/Double(total)))
                ProgressView(value:fraction).tint(row.state.tint)
                    .accessibilityLabel("File progress")
            }
            HStack(spacing:10) {
                Text(row.detail).foregroundStyle(Ink.quiet)
                Spacer(minLength:0)
                if row.state == .running,let total = row.total,total > 0,row.progress.message.isEmpty {
                    Text("\(min(100,Int(100 * Double(row.progress.displayed) / Double(total))))%")
                        .fontWeight(.medium)
                }
            }.font(.callout).monospacedDigit()
            if !row.note.isEmpty { Text(row.note).foregroundStyle(Ink.warning).font(.callout) }
            if row.idleDownload || row.idleUploadCleanup {
                HStack(spacing:10) {
                    if row.idleDownload && row.state == .cleanup {
                        Text("Completed files will be kept.").foregroundStyle(Ink.quiet)
                    } else if row.idleUploadCleanup {
                        Button("Retry cleanup") { board.resume(row,in:tabs) }
                    } else {
                        Button(row.state == .review ? "Retry" : "Resume") { board.resume(row,in:tabs) }
                    }
                    Spacer()
                    RemoveTransferButton(row:row)
                }
                .font(.callout).controlSize(.small)
            }
            if row.state == .running {
                if !row.progress.message.isEmpty {
                    HStack {
                        Text(row.progress.message)
                        if let next = row.progress.retryAt { Text(next,style:.timer) }
                    }.font(.callout).foregroundStyle(Ink.mint).monospacedDigit()
                }
                if !row.progress.active.isEmpty && row.progress.active != title {
                    Text(row.progress.active).font(.callout).lineLimit(1).truncationMode(.middle).help(row.progress.active)
                }
            }
            if let ticket = row.ticket { details(row,ticket) }
        }.padding(15).surface(14)
    }

    @ViewBuilder private func actions(_ row:TransferBoard.Row) -> some View {
        if let folder = row.localFolder {
            RowAction("Show local folder in Finder","folder") { NSWorkspace.shared.activateFileViewerSelecting([folder]) }
        }
        RowAction("Open project files","arrow.up.right.square") {
            dismiss()
            if let id = row.project { tabs.switcher?.open(id) } else { tabs.switcher?.home() }
            let workspace = tabs.switcher?.active ?? tabs
            if workspace.projectID == row.project {
                workspace.selected = "Files"
                if let ticket = row.ticket,let tab = workspace.fileTabs.first(where:{
                    $0.left.location.path == (ticket.rightward ? ticket.from.path : ticket.to.path) &&
                    $0.right.location.path == (ticket.rightward ? ticket.to.path : ticket.from.path)
                }) { workspace.selectFileTab(tab) }
            }
        }
        if let owner = row.owner {
            if owner.current?.id == row.id && owner.stop {
                Text(owner.paused ? "Pausing…" : "Stopping…").font(.caption)
            } else if owner.current?.id == row.id {
                RowAction("Pause and keep progress","pause.fill") { owner.pause() }
                RowAction("Stop transfer","stop.fill") { owner.halt() }
            } else { RowAction("Stop queued transfer","stop.fill") { owner.removeQueued(row.id) } }
        } else if row.state == .preparing {
            ProgressView().controlSize(.small)
        } else if row.state == .complete || row.ticket == nil {
            RowAction("Dismiss completed transfer","xmark") { board.rows[row.id] = nil }
        } else if !row.idleDownload && !row.idleUploadCleanup {
            RowAction(row.state == .cleanup ? "Retry cleanup" : row.state == .review ? "Retry" : "Resume",row.state == .review || row.state == .cleanup ? "arrow.clockwise" : "play.fill") { board.resume(row,in:tabs) }
            if row.state != .cleanup { RowAction("Discard partials","trash") { discard = row } }
        }
    }

    private func details(_ row:TransferBoard.Row,_ ticket:TransferTicket) -> some View {
        DisclosureGroup("Details") {
            VStack(alignment:.leading,spacing:6) {
                Text(ticket.from.path.safeDisplay + " → " + ticket.to.path.safeDisplay).textSelection(.enabled)
                if row.idleUploadCleanup {
                    if row.sourceUnlocked { Text("Local files unlocked.") }
                    else { Button("Unlock source and keep cleanup pending…") { unlock = row } }
                }
                Text("Payload " + formattedBytes(row.progress.payload) + " · Verification " + formattedBytes(row.progress.validation))
                if ticket.from.provider == .sftp || ticket.to.provider == .sftp {
                    Text("Verification reads are counted separately from file progress.")
                } else if ticket.from.provider == .s3 {
                    if row.progress.receiving > 0 {
                        Text("Saved " + formattedBytes(row.progress.committed) + " · Receiving " + formattedBytes(row.progress.receiving))
                    }
                    Text("S3 version and length checked during download. Local SHA-256 protects saved progress.")
                } else if ticket.to.provider == .s3 {
                    Text("Shurongo requests SHA-256 confirmation for each upload or multipart block.")
                }
                LazyVStack(alignment:.leading) {
                    ForEach(ticket.items) { Text($0.displayPath).lineLimit(1).truncationMode(.middle) }
                }
            }.font(.callout).foregroundStyle(Ink.quiet)
        }.font(.callout).foregroundStyle(Ink.quiet)
    }
}
