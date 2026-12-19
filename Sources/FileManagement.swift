import SwiftUI

extension Location {
    func allowsChange(_ kind:FileAction.Kind,items:[Entry]) -> Bool {
        guard acceptsFiles,!items.isEmpty,kind == .remove || items.count == 1 else { return false }
        guard provider == .s3 else { return true }
        return (endpoint ?? "").isEmpty && (kind == .remove || !items[0].folder)
    }
}

// The sheet captures the location and exact selected entries before presenting
// confirmation. Never fetch a replacement selection from another tab.
struct FileAction:Identifiable {
    enum Kind { case rename, remove }
    let id = UUID()
    let kind:Kind
    let location:Location
    let items:[Entry]
    var trash:Bool { kind == .remove && location.provider == .local }
    var title:String { kind == .rename ? "Rename" : trash ? "Move to Trash" : "Delete" }
    var symbol:String { kind == .rename ? "pencil" : "trash" }

    static func protected(_ name:String) -> Bool {
        name.hasPrefix(".shurongo-") && name.hasSuffix(".partial")
    }
    func checkName(_ name:String) throws {
        try validateName(name)
        guard name == name.safeDisplay,!Self.protected(name),
              !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {
            throw Failure("Use a name without hidden controls or a reserved transfer suffix.")
        }
        if location.provider == .s3 {
            guard location.child(name).utf8.count <= 1024 else { throw Failure("The object key exceeds 1,024 bytes.") }
        } else if name.utf8.count > NAME_MAX {
            throw Failure("Choose a shorter name.")
        }
    }
    func validate() throws {
        guard !items.isEmpty,kind != .rename || items.count == 1,location.acceptsFiles else {
            throw Failure("Choose a file or folder inside this location.")
        }
        for item in items {
            try validateName(item.name)
            guard !Self.protected(item.name) else { throw Failure("Use Transfers to resume or discard partial files.") }
            if location.provider == .s3 {
                if item.folder {
                    guard kind == .remove else { throw Failure("Renaming S3 folders isn’t supported.") }
                    continue
                }
                try Self.checkTag(item)
                if kind == .rename {
                    guard let size = item.size,size >= 0,size <= 5_000_000_000 else {
                        throw Failure("Server-side rename supports S3 objects up to 5 GB.")
                    }
                }
            }
        }
        if location.provider == .s3,let endpoint = location.endpoint,!endpoint.isEmpty {
            #if TESTING
            if endpoint == "https://folders.invalid",S3Client.fixtureTransport != nil { return }
            #endif
            throw Failure("This operation requires Amazon S3 conditional requests. Custom endpoints are unsupported.")
        }
    }
    private static func checkTag(_ item:Entry) throws {
        guard let tag = item.tag,tag.count > 2,tag.first == "\"",tag.last == "\"",tag == tag.safeDisplay,
              !tag.dropFirst().dropLast().contains("\"") else {
            throw Failure("Refresh to check the object version first.")
        }
    }

    struct Node:Equatable {
        let path:String
        let item:Entry
        let parents:[String]
    }
    struct Review:Equatable {
        let parent:DirectoryIdentity?
        let nodes:[Node]
    }
    struct Preview {
        let request:FileAction
        let review:Review
        let kept:[Data:String]
        let foundPartial:Bool
    }
    private struct Partial:LocalizedError {
        var errorDescription:String? { "Finish or discard the transfer in this folder first." }
    }

    // Only the initial preview may narrow the selection. The confirmation
    // and the final, strict rescan must use exactly the same roots.
    func preview(keeping conflicts:[Data:String],control:ListingControl = ListingControl()) throws -> Preview {
        var kept = conflicts
        for item in items where Self.protected(item.name) { kept[item.id] = "Partial file" }
        let candidates = FileAction(kind:kind,location:location,items:items.filter { kept[$0.id] == nil })
        var foundPartial = false
        let review = try candidates.scan(control:control) {
            foundPartial = true
            kept[$0.id] = "Contains a partial file"
        }
        let request = FileAction(kind:kind,location:location,items:candidates.items.filter { kept[$0.id] == nil })
        return Preview(request:request,review:review,kept:kept,foundPartial:foundPartial)
    }

    // SFTP has no Trash. Collect the exact tree before confirmation, including
    // dotfiles. Reject links, unlisted special files and active staging data.
    func review(control:ListingControl = ListingControl()) throws -> Review {
        try scan(control:control,skipPartial:nil)
    }
    private func scan(control:ListingControl,skipPartial:((Entry)->Void)?) throws -> Review {
        if items.isEmpty,skipPartial != nil { return Review(parent:nil,nodes:[]) }
        try validate()
        let parent = try location.provider == .local ? DirectoryIdentity(location.path) : nil
        let client = try location.provider == .sftp ? SFTP(location,listing:control) : nil
        let s3 = try location.provider == .s3 && items.contains(where:{ $0.folder }) ?
            S3Client(location,control:control.network) : nil
        var nodes = [Node]()
        func append(_ item:Entry,in folder:Location,parents:[String]) throws {
            try control.network.checkpoint()
            guard parents.count <= 128,nodes.count < 100_000 else { throw Failure("Choose a smaller folder tree.") }
            try validateName(item.name)
            guard !Self.protected(item.name) else { throw Partial() }
            let path = folder.child(item.name)
            if let s3,item.folder {
                let objects = try s3.objectsForRemoval(under:path + "/",limit:100_000-nodes.count)
                for object in objects {
                    try Self.checkTag(object)
                    if object.name.split(separator:"/").contains(where:{ Self.protected(String($0)) }) { throw Partial() }
                    nodes.append(Node(path:object.name,item:object,parents:[]))
                }
                return
            }
            if let client {
                try client.checkEntry(item,at:path)
                if kind == .remove && item.folder {
                    let entries = try client.list(path,listing:control)
                    guard control.excluded == 0 else { throw Failure("Folder contains links or special files. No files were removed.") }
                    for child in entries.sorted(by:{ $0.id.lexicographicallyPrecedes($1.id) }) {
                        try append(child,in:folder.entering(item.name),parents:parents+[path])
                    }
                }
            } else if folder.provider == .local {
                try checkLocal(item,at:path)
            }
            nodes.append(Node(path:path,item:item,parents:parents))
        }
        for item in items {
            let start = nodes.count
            do { try append(item,in:location,parents:[]) }
            catch is Partial {
                guard let skipPartial else { throw Partial() }
                // Never leave earlier siblings from a protected tree in the delete list.
                nodes.removeSubrange(start...)
                skipPartial(item)
            }
        }
        return Review(parent:parent,nodes:nodes)
    }
    private func checkLocal(_ item:Entry,at path:String) throws {
        var info = stat()
        guard lstat(path,&info) == 0, info.st_mode & S_IFMT == (item.folder ? S_IFDIR : S_IFREG),
              let version = item.version,LocalVersion(info) == version else {
            throw Failure("This item changed. Refresh and select it again.")
        }
    }
    func apply(_ original:Review,name:String = "",control:ListingControl = ListingControl(),
               progress:(Int)->Void = { _ in },
               moveToTrash:(URL)throws -> Void = { try fm.trashItem(at:$0,resultingItemURL:nil) }) throws {
        if kind == .rename {
            try checkName(name)
            guard items.first?.name != name else { throw Failure("Choose a different name.") }
        }
        guard try review(control:control) == original else { throw Failure("Selection changed. Refresh and review it again.") }
        let newPath = location.child(name)
        let session = try location.provider == .sftp ? SFTP(location) : nil
        let s3 = try location.provider == .s3 ? S3Client(location) : nil
        var completed = 0
        for node in original.nodes {
            // Let an in-flight delete finish so the reported count is accurate.
            if s3 != nil,kind == .remove {
                do { try control.network.checkpoint() }
                catch { throw Failure("Stopped after deleting \(completed) of \(original.nodes.count) objects.") }
            }
            do {
                if let session {
                    for parent in node.parents { try session.requireKind(parent,folder:true) }
                    try session.checkEntry(node.item,at:node.path,allowDirectoryChanges:kind == .remove)
                    if kind == .rename { try session.publishStage(node.path,to:newPath) }
                    else { try session.removeItem(node.path,folder:node.item.folder) }
                } else if let s3 {
                    try changeObject(node,client:s3,destination:newPath)
                } else {
                    guard try DirectoryIdentity(location.path) == original.parent else { throw Failure("The parent folder changed.") }
                    try checkLocal(node.item,at:node.path)
                    if trash { try moveToTrash(URL(fileURLWithPath:node.path)) }
                    else if renamex_np(node.path,newPath,UInt32(RENAME_EXCL)) != 0 {
                        throw Failure(errno == EEXIST ? "That name is already taken." : "Couldn’t rename this item. Check folder permissions.")
                    }
                }
                completed += 1
                if s3 != nil,kind == .remove { progress(completed) }
            } catch {
                if completed == 0 { throw error }
                let context = "Removed \(completed) of \(original.nodes.count) items. Stopped at “\(node.item.name.safeDisplay)”."
                if var failure = error as? S3RequestFailure {
                    failure.context = context
                    throw failure
                }
                throw Failure(context + " Refresh before retrying.")
            }
        }
    }

    // Amazon S3 has no atomic move across general-purpose bucket keys.
    // Never remove the source if copying or validating the target is uncertain.
    private func changeObject(_ node:Node,client:S3Client,destination:String) throws {
        guard let tag = node.item.tag else { throw Failure("Missing object version.") }
        if kind == .rename {
            let source = Signing.escape("/"+location.bucket+"/"+node.path,path:true)
            let copy = try client.request("PUT",key:destination,headers:[
                "x-amz-copy-source":source,"x-amz-copy-source-if-match":tag,"if-none-match":"*"
            ])
            guard let root = try? copy.xml().rootElement(),root.localName == "CopyObjectResult",
                  let resultTag = root.elements(forName:"ETag").first?.stringValue,resultTag.count > 2,
                  resultTag.first == "\"",resultTag.last == "\"",resultTag == resultTag.safeDisplay,
                  let head = try? client.request("HEAD",key:destination,headers:["if-match":resultTag]),
                  head.tag == resultTag,head.length == node.item.size else {
                throw Failure("Couldn’t verify the new object. The original was kept. Refresh to check both names.")
            }
        }
        do { try client.request("DELETE",key:node.path,headers:["if-match":tag]) }
        catch {
            if kind == .rename {
                let context = "The copy succeeded. Removal of the original was not confirmed. Refresh to check both names."
                if var failure = error as? S3RequestFailure {
                    failure.context = context
                    throw failure
                }
                throw Failure(context)
            }
            throw error
        }
    }
}

struct FileActionSheet:View {
    let action:FileAction
    @ObservedObject var pane:Browser
    @ObservedObject var other:Browser
    @Environment(\.dismiss) private var dismiss
    let openTransfers:()->Void
    @State private var prepared:FileAction.Preview?
    @State private var removable:TransferBoard.Row?
    @State private var name = ""
    @State private var issue = ""
    @State private var s3Issue:S3RequestFailure?
    @State private var working = false
    @State private var removedCount = 0
    @State private var stopping = false
    @State private var control = ListingControl()
    @FocusState private var editing:Bool

    private var rename:Bool { action.kind == .rename }
    private var validation:String? {
        guard rename else { return nil }
        do { try action.checkName(name) } catch { return error.localizedDescription }
        if name != action.items.first?.name,pane.rows.contains(where:{ $0.name == name }) {
            return "That name is already in use."
        }
        return nil
    }
    private var eligible:Int { prepared?.request.items.count ?? 0 }
    private var kept:Int { prepared?.kept.count ?? 0 }
    private var removeTitle:String {
        if action.location.provider == .s3,let count = prepared?.review.nodes.count,count > 0 {
            return count == 1 ? "Delete 1 object" : "Delete \(count) objects"
        }
        if kept == 0 { return action.title }
        return action.trash ? "Move \(eligible) to Trash" : "Delete \(eligible)"
    }
    private var explanation:String {
        if action.trash { return "You can restore these items from Trash in Finder." }
        if action.location.provider == .s3 {
            if let prepared,prepared.request.items.contains(where:{ $0.folder }) {
                let bytes = prepared.review.nodes.reduce(Int64(0)) { $0 + ($1.item.size ?? 0) }
                return "\(formattedBytes(bytes)) across all selected files and folders, including hidden files and folder markers. Shurongo can’t undo this deletion."
            }
            return rename ? "S3 copies the object, checks the copy, then deletes the original. Bucket settings apply to the copy. Both names may remain if interrupted." : "This deletes the selected S3 objects. Shurongo cannot undo it."
        }
        let nested = (prepared?.review.nodes.count ?? eligible) - eligible
        if nested > 0 {
            let contents = nested == 1 ? "1 nested item" : "\(nested) nested items"
            return "Also removes \(contents), including any hidden files. Deletion from the server is permanent."
        }
        return "Deletion from the server is permanent."
    }
    var body:some View {
        VStack(alignment:.leading,spacing:15) {
            HStack(spacing:12) {
                Image(systemName:action.symbol).font(.title2).foregroundStyle(rename ? Ink.mint : Ink.warning)
                    .frame(width:38,height:38).surface(10,color:Ink.field)
                VStack(alignment:.leading,spacing:3) {
                    Text(action.title).font(.title2.bold())
                    Text(action.location.label.safeDisplay).font(.callout).foregroundStyle(Ink.quiet)
                        .lineLimit(2).truncationMode(.middle).help(action.location.label.safeDisplay)
                }
            }
            if rename && kept == 0 {
                TextField("New name",text:$name).focused($editing).disabled(working)
                if let validation { Text(validation).foregroundStyle(Ink.warning) }
            } else {
                ScrollView {
                    LazyVStack(spacing:6) {
                        ForEach(action.items) { item in
                            HStack(spacing:8) {
                                Label(item.name.safeDisplay,systemImage:item.artwork.0)
                                    .frame(maxWidth:.infinity,alignment:.leading).lineLimit(1)
                                    .truncationMode(.middle).help(item.name.safeDisplay)
                                if let reason = prepared?.kept[item.id] {
                                    Label(reason,systemImage:"lock.fill")
                                        .font(.caption).foregroundStyle(Ink.warning).fixedSize()
                                }
                            }.frame(height:22)
                        }
                    }
                }.frame(height:CGFloat(min(action.items.count,5))*28).padding(12).surface(10)
            }
            if kept > 0 {
                Text(removable != nil ?
                    "Remove the unfinished download first. You’ll review what goes to Trash next." :
                    prepared?.kept.values.contains(TransferBoard.uploadCleanupReason) == true && eligible == 0 ?
                    "An SFTP upload is waiting for cleanup. In Transfers, retry cleanup or remove the upload from the list." :
                    eligible == 0 ? "This selection is in use. Finish or discard the related transfers first." :
                    "\(eligible) of \(action.items.count) selected for removal. Locked items will stay in place.")
                    .font(.callout.weight(.medium)).fixedSize(horizontal:false,vertical:true)
                if prepared?.foundPartial == true {
                    Text("If you renamed a folder during a transfer, restore its original name before resuming or discarding it.")
                        .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                }
            }
            if issue.isEmpty && eligible > 0 && (!rename || action.location.provider == .s3) {
                Text(explanation).foregroundStyle(Ink.quiet).font(.callout).fixedSize(horizontal:false,vertical:true)
            }
            if let s3Issue {
                VStack(alignment:.leading,spacing:8) {
                    Text(s3Issue.explanation.safeDisplay).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                    HStack {
                        Text(s3Issue.summary).font(.callout.weight(.medium)).foregroundStyle(Ink.warning)
                            .fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                        Spacer(minLength:4)
                        CopyValueButton(value:s3Issue.diagnostic,label:"Copy details")
                    }
                    if let id = s3Issue.requestID {
                        Text("Request ID \(id)").font(.system(.caption,design:.monospaced))
                            .foregroundStyle(Ink.quiet).textSelection(.enabled)
                    }
                }.padding(12).surface(10)
            } else if !issue.isEmpty {
                Text(issue.safeDisplay).foregroundStyle(Ink.warning).fixedSize(horizontal:false,vertical:true)
            }
            HStack(spacing:10) {
                if working || (prepared == nil && issue.isEmpty) {
                    ProgressView().controlSize(.small)
                    if working,!rename,action.location.provider == .s3,let count = prepared?.review.nodes.count,count > 1 {
                        Text(stopping ? "Stopping…" : removedCount == 0 ? "Checking objects…" : "\(removedCount) of \(count) deleted")
                            .foregroundStyle(Ink.quiet).monospacedDigit()
                        Button("Stop") { stopping = true; control.cancel() }.disabled(stopping)
                    } else {
                        Text(working ? "Applying changes…" : "Checking selection…").foregroundStyle(Ink.quiet)
                    }
                }
                if kept > 0 && !working {
                    Button("View Transfers") { openTransfers() }
                        .buttonStyle(.plain).foregroundStyle(Ink.mint).disabled(working)
                }
                Spacer()
                Button(issue.isEmpty && (kept == 0 || eligible > 0) ? "Cancel" : "Close") { dismiss() }
                    .buttonStyle(ActionStyle(primary:false)).keyboardShortcut(.cancelAction).disabled(working)
                if let removable,!working {
                    RemoveTransferButton(row:removable) {
                        self.removable = nil
                        prepared = nil
                        Task { await review(afterRemoval:true) }
                    }
                }
                if issue.isEmpty && (kept == 0 || eligible > 0) {
                    if rename {
                        Button("Rename",action:apply).buttonStyle(ActionStyle()).keyboardShortcut(.defaultAction)
                            .disabled(working || prepared == nil || validation != nil || name == action.items.first?.name)
                    } else {
                        Button(removeTitle,role:.destructive,action:apply).controlSize(.large)
                            .disabled(working || prepared == nil)
                    }
                }
            }
        }.padding(22).frame(width:488).formSurface().interactiveDismissDisabled(working)
        .task {
            name = action.items.first?.name ?? ""
            editing = rename
            await review()
        }.onDisappear { control.cancel() }
    }

    private func review(afterRemoval:Bool = false) async {
        do {
            let request = action,token = control,conflicts = try protectedItems(action)
            let result = try await Task.detached(priority:.userInitiated) {
                let current = afterRemoval ? try request.afterDownloadRemoval() : request
                return try current.preview(keeping:conflicts,control:token)
            }.value
            prepared = result
            if !result.kept.isEmpty && result.request.items.isEmpty {
                removable = TransferBoard.shared.downloadBlocking(request)
            }
        } catch { showFailure(error) }
    }

    private func showFailure(_ error:Error) {
        s3Issue = error as? S3RequestFailure
        issue = error.localizedDescription
    }

    private func protectedItems(_ request:FileAction) throws -> [Data:String] {
        guard pane.ready,pane.location == request.location else { throw Failure("The active folder changed. Select the items again.") }
        return try TransferBoard.shared.protectedItems(request)
    }
    private func apply() {
        guard !working,let prepared,!prepared.request.items.isEmpty else { return }
        let request = prepared.request,newName = name,location = request.location
        do {
            guard try protectedItems(request).isEmpty else {
                throw Failure("A new transfer is using these items. Close and review the selection again.")
            }
        } catch { issue = error.localizedDescription; return }
        working = true
        Task {
            defer { working = false }
            do {
                let token = control
                try await Task.detached(priority:.userInitiated) {
                    try request.apply(prepared.review,name:newName,control:token,progress:{ count in
                        DispatchQueue.main.async { removedCount = count }
                    })
                }.value
                ActivityLog.shared.record(.files,request.title,location.logTarget,.success)
                dismiss()
            } catch {
                ActivityLog.shared.record(.files,request.title+" failed",location.logTarget,.failed)
                showFailure(error)
            }
            let highlight = rename && issue.isEmpty ? Entry(newName,request.items[0].folder).id : nil
            for browser in [pane,other] where browser.location == location {
                browser.selection = browser === pane ? Set(prepared.kept.keys) : []
                browser.refreshAfterTransfer(location,highlight:highlight)
            }
        }
    }
}

extension FileAction {
    // Deleting a stage directly inside a folder updates its change time.
    // Refresh only the original folder, never a replacement or a wider selection.
    func afterDownloadRemoval() throws -> FileAction {
        guard trash,items.count == 1,var item = items.first,item.folder,let original = item.version else { return self }
        var info = stat()
        guard lstat(location.child(item.name),&info) == 0,info.st_mode & S_IFMT == S_IFDIR,
              info.st_dev == original.device,info.st_ino == original.inode else {
            throw Failure("The folder changed. Refresh and select it again.")
        }
        item.version = LocalVersion(info)
        return FileAction(kind:kind,location:location,items:[item])
    }
}

extension TransferBoard {
    static let uploadCleanupReason = "SFTP · Cleanup pending"
    func downloadBlocking(_ action:FileAction) -> Row? {
        guard action.trash,action.items.count == 1,let item = action.items.first,!discovering else { return nil }
        // Only offer inline removal for one entire job within this selection.
        let matches = rows.values.filter { row in
            guard row.idleDownload,let ticket = row.ticket,ticket.to.path == action.location.path else { return false }
            return ticket.items.allSatisfy { ($0.targetParents.first ?? $0.target).utf8.elementsEqual(item.name.utf8) }
        }
        return matches.count == 1 ? matches.first : nil
    }
    func protectedItems(_ action:FileAction) throws -> [Data:String] {
        guard !discovering else { throw Failure("Still loading saved transfers. Try again in a moment.") }
        let folder = action.location
        let prefix = folder.child("")
        var parents = Set<String>()
        for index in prefix.indices where prefix[index] == "/" { parents.insert(String(prefix[..<index])) }
        var reasons = [String:String]()
        for row in rows.values where row.state != .complete {
            guard let ticket = row.ticket else {
                if row.owner != nil { throw Failure("Saving a transfer. Try again in a moment.") }
                continue
            }
            for (source,endpoint) in [(true,ticket.from),(false,ticket.to)] where endpoint.provider == folder.provider {
                // A retry needs the original bytes to verify the remote partial.
                // Only waive the local lock while cleanup is idle.
                let cleanupSource = source && row.idleUploadCleanup
                if cleanupSource && row.sourceUnlocked { continue }
                if folder.provider != .local {
                    var base = folder
                    base.path = endpoint.path
                    if let identity = try? TransferEndpoint(base,link:nil),identity.binding != endpoint.binding { continue }
                }
                let reason = cleanupSource ? Self.uploadCleanupReason : row.verb + " · " + (source ? "Source" : "Destination")
                let base = endpoint.path + (endpoint.path.isEmpty || endpoint.path.hasSuffix("/") ? "" : "/")
                for item in ticket.items {
                    let parts = source ? item.sourceParents + [item.entry.name] : item.path
                    let path = base + parts.joined(separator:"/")
                    // The entire pane can also be inside a transferred directory.
                    if parents.contains(path) {
                        return Dictionary(uniqueKeysWithValues:action.items.map { ($0.id,reason) })
                    }
                    guard path.hasPrefix(prefix) else { continue }
                    let rest = path.dropFirst(prefix.count)
                    let root = rest.prefix { $0 != "/" }
                    reasons[String(root)] = reason
                }
            }
        }
        var kept = [Data:String]()
        for item in action.items { kept[item.id] = reasons[item.name] }
        return kept
    }
}
