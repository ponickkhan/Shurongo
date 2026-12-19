import SwiftUI
import AppKit

private let transferType = NSPasteboard.PasteboardType("local.shurongo.file-transfer")

final class FileListTable:NSTableView {
    var openItem:(()->Void)?
    var showInfo:(()->Void)?
    var manage:((FileAction.Kind)->Void)?
    var allFiles:(()->Void)?
    var paneID = ""
    override func selectAll(_ sender:Any?) { allFiles?() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers {
            if event.keyCode == 51,numberOfSelectedRows > 0 { manage?(.remove); return true }
            if key == "a" { allFiles?(); return true }
            if key == "i",numberOfSelectedRows == 1 { showInfo?(); return true }
        }
        return super.performKeyEquivalent(with:event)
    }
    var context:((Int)->NSMenu?)?
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 120,numberOfSelectedRows == 1 { manage?(.rename); return }
        if event.keyCode == 36 || event.keyCode == 76 { openItem?() }
        else { super.keyDown(with:event) }
    }
    override func menu(for event:NSEvent) -> NSMenu? {
        let index = row(at:convert(event.locationInWindow,from:nil))
        if index >= 0 && !selectedRowIndexes.contains(index) {
            selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)
        }
        return context?(index)
    }
}

private final class FileRow:NSTableRowView {
    override var interiorBackgroundStyle:NSView.BackgroundStyle { .normal }
    override func drawSelection(in dirtyRect:NSRect) {
        NSColor(Ink.highlight).setFill()
        NSBezierPath(roundedRect:bounds.insetBy(dx:1,dy:1),xRadius:7,yRadius:7).fill()
    }
}

private final class FileCell:NSTableCellView {
    let check = NSButton(checkboxWithTitle:"",target:nil,action:nil)
    let icon = NSImageView()
    let title = NSTextField(labelWithString:"")
    let timestamp = NSTextField(labelWithString:"")
    lazy var titleCenter = title.centerYAnchor.constraint(equalTo:centerYAnchor)
    let size = NSTextField(labelWithString:"")
    let action = NSButton()
    override init(frame:NSRect) {
        super.init(frame:frame)
        for view in [check,icon,title,timestamp,size,action] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        title.font = .systemFont(ofSize:14)
        title.lineBreakMode = .byTruncatingMiddle
        title.maximumNumberOfLines = 1
        title.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        timestamp.font = .monospacedDigitSystemFont(ofSize:11.5,weight:.regular)
        timestamp.lineBreakMode = .byTruncatingTail
        timestamp.maximumNumberOfLines = 1
        timestamp.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        size.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        size.textColor = NSColor(Ink.quiet)
        size.setContentCompressionResistancePriority(.required,for:.horizontal)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize:15,weight:.regular)
        icon.imageScaling = .scaleProportionallyDown
        action.isBordered = false
        action.imagePosition = .imageOnly
        action.bezelStyle = .inline
        action.setButtonType(.momentaryChange)
        NSLayoutConstraint.activate([
            check.centerYAnchor.constraint(equalTo:centerYAnchor),check.leadingAnchor.constraint(equalTo:leadingAnchor,constant:4),
            check.widthAnchor.constraint(equalToConstant:18),
            icon.centerYAnchor.constraint(equalTo:centerYAnchor),icon.leadingAnchor.constraint(equalTo:check.trailingAnchor,constant:7),
            icon.widthAnchor.constraint(equalToConstant:18),icon.heightAnchor.constraint(equalToConstant:18),
            title.leadingAnchor.constraint(equalTo:icon.trailingAnchor,constant:10),titleCenter,
            timestamp.leadingAnchor.constraint(equalTo:title.leadingAnchor),
            timestamp.centerYAnchor.constraint(equalTo:centerYAnchor,constant:10),
            timestamp.trailingAnchor.constraint(lessThanOrEqualTo:action.leadingAnchor,constant:-4),
            title.trailingAnchor.constraint(lessThanOrEqualTo:size.leadingAnchor,constant:-7),
            size.centerYAnchor.constraint(equalTo:centerYAnchor),size.trailingAnchor.constraint(equalTo:action.leadingAnchor,constant:-6),
            action.centerYAnchor.constraint(equalTo:centerYAnchor),action.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-5),
            action.widthAnchor.constraint(equalToConstant:25),action.heightAnchor.constraint(equalToConstant:25)
        ])
    }
    required init?(coder:NSCoder) { fatalError() }
}

private final class FileGrid:NSCollectionView {
    weak var controller:FileTable.Controller?
    var paneID = ""
    override func selectAll(_ sender:Any?) { controller?.owner.pane.selectItems() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self,event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
            if event.keyCode == 51,!selectionIndexes.isEmpty { controller?.owner.manage(.remove); return true }
            if event.charactersIgnoringModifiers == "a" { selectAll(nil); return true }
            if event.charactersIgnoringModifiers == "i",selectionIndexes.count == 1 { controller?.properties(); return true }
        }
        return super.performKeyEquivalent(with:event)
    }
    override func keyDown(with event:NSEvent) {
        if event.keyCode == 120,selectionIndexes.count == 1 { controller?.owner.manage(.rename); return }
        if event.keyCode == 36 || event.keyCode == 76 { controller?.openEntry() }
        else { super.keyDown(with:event) }
    }
    override func mouseDown(with event:NSEvent) {
        let index = indexPathForItem(at:convert(event.locationInWindow,from:nil))
        super.mouseDown(with:event)
        if event.clickCount == 2,let index,selectionIndexPaths.contains(index) { controller?.openEntry() }
    }
    override func menu(for event:NSEvent) -> NSMenu? {
        let index = indexPathForItem(at:convert(event.locationInWindow,from:nil))?.item ?? -1
        if index >= 0 && !selectionIndexes.contains(index) {
            selectionIndexes = IndexSet(integer:index)
            controller?.syncGridSelection()
        }
        return controller?.menu(index)
    }
}

private final class FileTile:NSCollectionViewItem {
    let icon = NSImageView()
    let filename = NSTextField(labelWithString:"")
    let info = NSTextField(labelWithString:"")
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        icon.symbolConfiguration = .init(pointSize:30,weight:.regular)
        icon.imageScaling = .scaleProportionallyDown
        filename.font = .systemFont(ofSize:13,weight:.medium)
        info.font = .systemFont(ofSize:11)
        let stack = NSStackView(views:[icon,filename,info])
        stack.orientation = .vertical
        stack.spacing = 5
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        for field in [filename,info] {
            field.lineBreakMode = .byTruncatingMiddle
            field.maximumNumberOfLines = 1
            field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
            field.widthAnchor.constraint(lessThanOrEqualTo:view.widthAnchor,constant:-10).isActive = true
        }
        NSLayoutConstraint.activate([stack.centerXAnchor.constraint(equalTo:view.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo:view.centerYAnchor),icon.heightAnchor.constraint(equalToConstant:38)])
    }
    override var isSelected:Bool { didSet { highlight() } }
    func highlight() { view.layer?.backgroundColor = isSelected ? NSColor(Ink.highlight).cgColor : nil }
}

struct FileTable:NSViewRepresentable {
    let cards:Bool
    let pane:Browser
    let other:Browser
    let entries:[Entry]
    let selected:Set<Data>
    let reveal:Data?
    let left:Bool
    let canTransfer:Bool
    let canDrop:Bool
    let canCreate:Bool
    let review:([Entry])->Void
    let drop:()->Void
    let finderDrop:([URL])->Void
    let showDates:Bool
    let inspect:(Entry)->Void
    let manage:(FileAction.Kind)->Void
    let shareFiles:([URL])->Void

    func makeCoordinator() -> Controller { Controller(self) }
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSScrollView(), table = FileListTable()
        let controller = context.coordinator
        if cards {
            let grid = FileGrid()
            let layout = NSCollectionViewFlowLayout()
            layout.itemSize = NSSize(width:142,height:106)
            layout.sectionInset = NSEdgeInsets(top:8,left:8,bottom:8,right:8)
            layout.minimumInteritemSpacing = 6
            layout.minimumLineSpacing = 6
            grid.collectionViewLayout = layout
            grid.backgroundColors = [.clear]
            grid.isSelectable = true
            grid.allowsMultipleSelection = true
            grid.register(FileTile.self,forItemWithIdentifier:.init("file-tile"))
            grid.paneID = pane.dragID
            grid.controller = controller
            controller.grid = grid
            grid.dataSource = controller
            grid.delegate = controller
            grid.registerForDraggedTypes([transferType,.fileURL])
            grid.setDraggingSourceOperationMask(.copy,forLocal:true)
            grid.setDraggingSourceOperationMask([],forLocal:false)
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = grid
            return scroll
        }
        table.addTableColumn(NSTableColumn(identifier:.init("files")))
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.headerView = nil
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.style = .inset
        table.rowHeight = showDates ? 46 : 36
        table.backgroundColor = .clear
        table.focusRingType = .none
        table.dataSource = controller
        table.delegate = controller
        table.target = controller
        table.doubleAction = #selector(Controller.openEntry)
        table.paneID = pane.dragID
        table.allFiles = { [weak controller] in controller?.owner.pane.selectItems() }
        table.openItem = { [weak controller] in controller?.openEntry() }
        table.manage = { [weak controller] kind in controller?.owner.manage(kind) }
        table.showInfo = { [weak controller] in controller?.properties() }
        table.context = { [weak controller] index in controller?.menu(index) }
        table.registerForDraggedTypes([transferType,.fileURL])
        table.setDraggingSourceOperationMask(.copy,forLocal:true)
        table.setDraggingSourceOperationMask([],forLocal:false)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        controller.table = table
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context) {
        context.coordinator.update(self)
    }

    @MainActor final class Controller:NSObject,NSTableViewDataSource,NSTableViewDelegate,NSCollectionViewDataSource,NSCollectionViewDelegate {
        fileprivate weak var grid:FileGrid?
        var owner:FileTable
        weak var table:FileListTable?
        var syncing = false
        var lastReveal:Data?
        var loaded = false
        var previousPath = ""
        var previousTheme:WorkspaceTheme?
        init(_ owner:FileTable) { self.owner = owner }
        func update(_ next:FileTable) {
            let path = next.pane.location.label
            let theme = Appearance.shared.theme
            let datesChanged = owner.showDates != next.showDates
            let reload = datesChanged || owner.canCreate != next.canCreate || theme != previousTheme || !loaded || previousPath != path || owner.entries != next.entries || lastReveal != next.reveal || owner.canTransfer != next.canTransfer
            owner = next
            syncing = true
            defer { syncing = false }
            if datesChanged { table?.rowHeight = next.showDates ? 46 : 36 }
            if reload {
                previousTheme = theme
                loaded = true
                table?.reloadData()
                grid?.reloadData()
                if previousPath != path { table?.scroll(.zero); grid?.scroll(.zero) }
                previousPath = path
            }
            let indexes = IndexSet(owner.entries.indices.filter { owner.selected.contains(owner.entries[$0].id) })
            if let grid {
                if indexes != grid.selectionIndexes { grid.selectionIndexes = indexes }
                if let item = next.reveal,lastReveal != item,let i = owner.entries.firstIndex(where:{ $0.id == item }) {
                    grid.scrollToItems(at:[IndexPath(item:i,section:0)],scrollPosition:.nearestVerticalEdge)
                }
                lastReveal = next.reveal
                return
            }
            guard let table else { return }
            if indexes != table.selectedRowIndexes { table.selectRowIndexes(indexes,byExtendingSelection:false) }
            table.enumerateAvailableRowViews { row,index in
                if let cell = row.view(atColumn:0) as? FileCell { cell.check.state = indexes.contains(index) ? .on : .off }
            }
            if let item = next.reveal, lastReveal != item, let i = owner.entries.firstIndex(where:{$0.id == item}) {
                table.scrollRowToVisible(i)
            }
            lastReveal = next.reveal
        }
        func tableView(_ tableView:NSTableView,rowViewForRow row:Int) -> NSTableRowView? {
            let id = NSUserInterfaceItemIdentifier("file-row")
            let view = tableView.makeView(withIdentifier:id,owner:self) as? FileRow ?? FileRow()
            view.identifier = id
            return view
        }
        func numberOfRows(in tableView:NSTableView) -> Int { owner.entries.count }
        func tableView(_ tableView:NSTableView,viewFor tableColumn:NSTableColumn?,row:Int) -> NSView? {
            let ident = NSUserInterfaceItemIdentifier("entry")
            let cell = tableView.makeView(withIdentifier:ident,owner:self) as? FileCell ?? FileCell(frame:.zero)
            cell.identifier = ident
            let entry = owner.entries[row]
            cell.check.isHidden = !owner.pane.location.acceptsFiles
            cell.check.state = owner.selected.contains(entry.id) ? .on : .off
            cell.check.tag = row
            cell.check.target = self
            cell.check.action = #selector(toggle(_:))
            cell.check.toolTip = "Select " + entry.name
            cell.title.stringValue = entry.name.isEmpty ? "(empty prefix)" : entry.name
            let date = entry.metadata.modified ?? entry.metadata.created
            let dateLabel = entry.metadata.modified != nil ? "Modified" : "Created"
            cell.timestamp.isHidden = !owner.showDates || date == nil
            cell.titleCenter.constant = cell.timestamp.isHidden ? 0 : -8
            cell.timestamp.textColor = NSColor(Ink.quiet)
            cell.timestamp.stringValue = date.map { dateLabel+" "+$0.formatted(date:.abbreviated,time:.shortened) } ?? ""
            cell.toolTip = entry.name + (date.map { "\n"+dateLabel+" "+$0.formatted(date:.long,time:.standard) } ?? "")
            cell.title.textColor = entry.id == owner.reveal ? NSColor(Ink.mint) : NSColor(Ink.white)
            cell.size.textColor = NSColor(Ink.quiet)
            cell.size.stringValue = entry.size.map(formattedBytes) ?? ""
            cell.icon.image = NSImage(systemSymbolName:entry.artwork.0,accessibilityDescription:entry.folder ? "Folder" : "File")
            cell.icon.contentTintColor = NSColor(entry.artwork.1)
            let symbol = entry.folder ? "chevron.right" : owner.left ? "arrow.right.circle" : "arrow.left.circle"
            cell.action.image = NSImage(systemSymbolName:symbol,accessibilityDescription:entry.folder ? "Open folder" : actionTitle)
            cell.action.contentTintColor = entry.folder ? .tertiaryLabelColor : NSColor(Ink.mint)
            cell.action.target = self
            cell.action.action = #selector(performRow(_:))
            cell.action.tag = row
            cell.action.isEnabled = entry.folder ? owner.pane.canBrowse : owner.canTransfer
            cell.action.toolTip = entry.folder ? "Open folder" : owner.pane.ready ? actionTitle : "Refresh to use this item"
            return cell
        }
        var actionTitle:String {
            transferVerb(owner.pane.location,owner.other.location)+" to "+owner.other.location.caption
        }
        func tableViewSelectionDidChange(_ notification:Notification) {
            guard !syncing, let table else { return }
            let ids = Set(table.selectedRowIndexes.compactMap { owner.entries.indices.contains($0) ? owner.entries[$0].id : nil })
            if owner.pane.selection != ids { owner.pane.selection = ids }
        }
        @objc func toggle(_ sender:NSButton) {
            guard owner.entries.indices.contains(sender.tag) else { return }
            let id = owner.entries[sender.tag].id
            if sender.state == .on { owner.pane.selection.insert(id) }
            else { owner.pane.selection.remove(id) }
        }
        @objc func performRow(_ sender:NSButton) {
            guard let table,owner.entries.indices.contains(sender.tag) else { return }
            if !table.selectedRowIndexes.contains(sender.tag) || owner.entries[sender.tag].folder {
                table.selectRowIndexes(IndexSet(integer:sender.tag),byExtendingSelection:false)
            }
            activate()
        }
        @objc func openEntry() {
            guard owner.pane.canBrowse else { return }
            let files = owner.pane.chosen
            if files.count == 1,let file = files.first,!file.folder,owner.pane.location.provider != .s3 {
                DraftEditor.open(owner.pane,file)
            } else { activate() }
        }
        @objc func properties() {
            if owner.pane.chosen.count == 1,let entry = owner.pane.chosen.first { owner.inspect(entry) }
        }
        @objc func external() {
            if let file = owner.pane.chosen.first { DraftEditor.open(owner.pane,file,external:true) }
        }
        @objc func renameSelection() { owner.manage(.rename) }
        @objc func removeSelection() { owner.manage(.remove) }
        @objc func newFile() { DraftEditor.open(owner.pane) }
        @objc func transferSelection() { if owner.canTransfer { owner.review(owner.pane.chosen) } }
        @objc func activate() {
            guard owner.pane.canBrowse else { return }
            let entries = owner.pane.chosen
            if entries.count == 1, let item = entries.first, item.folder {
                owner.pane.openFolder(item)
            } else if owner.canTransfer { owner.review(entries) }
        }
        func menu(_ index:Int) -> NSMenu {
            let menu = NSMenu()
            func option(_ title:String,_ action:Selector) {
                menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = self
            }
            if !owner.pane.ready {
                if owner.pane.showingSnapshot,owner.entries.indices.contains(index) {
                    if owner.pane.chosen.count == 1 {
                        if owner.entries[index].folder && owner.pane.canBrowse { option("Open folder",#selector(activate)) }
                        option("Last known properties…",#selector(properties))
                    }
                    option("Copy path",#selector(copyPath))
                }
                return menu
            }
            if owner.entries.indices.contains(index) {
                if owner.entries[index].folder {
                    if owner.pane.chosen.count == 1 { option("Open folder",#selector(activate)) }
                    if owner.canTransfer { option(actionTitle+"…",#selector(transferSelection)) }
                }
                else {
                    if owner.pane.chosen.count == 1, owner.pane.location.provider != .s3 {
                        option("Edit as text",#selector(openEntry))
                        option("Open With…",#selector(external))
                        menu.addItem(.separator())
                    }
                    if owner.pane.location.provider == .local,owner.pane.chosen.allSatisfy({ !$0.folder }) {
                        option("Share with code…",#selector(shareSelection))
                    }
                    if owner.canTransfer { option(actionTitle+"…",#selector(activate)) }
                }
                if owner.pane.selection.count == 1 {
                    menu.addItem(.separator())
                    let info = menu.addItem(withTitle:"Properties…",action:#selector(properties),keyEquivalent:"i")
                    info.target = self
                }
                option("Copy path",#selector(copyPath))
                let selected = owner.pane.chosen
                if owner.canCreate,owner.pane.location.allowsChange(.remove,items:selected) {
                    menu.addItem(.separator())
                    if owner.pane.location.allowsChange(.rename,items:selected) { option("Rename…",#selector(renameSelection)) }
                    option(owner.pane.location.provider == .local ? "Move to Trash…" : "Delete…",#selector(removeSelection))
                }
            }
            if owner.canCreate {
                if index >= 0 { menu.addItem(.separator()) }
                option("New file…",#selector(newFile))
                option("New folder…",#selector(create))
            }
            return menu
        }
        @objc func shareSelection() {
            owner.shareFiles(owner.pane.chosen.map { URL(fileURLWithPath:owner.pane.location.child($0.name)) })
        }
        @objc func create() { if owner.pane.ready { owner.pane.newFolder = true } }
        @objc func copyPath() {
            let location = owner.pane.location
            let paths = owner.pane.chosen.map { item -> String in
                if item.folder { return location.entering(item.name).label }
                let path = location.child(item.name)
                return location.provider == .s3 ? "s3://"+location.bucket+"/"+path : path
            }
            NSPasteboard.general.clearContents()
            guard paths.allSatisfy({ $0 == $0.safeDisplay }) else {
                let alert = NSAlert()
                alert.messageText = "Path not copied"
                alert.informativeText = "The selection contains hidden controls or line breaks. Rename the item or select another path."
                alert.runModal()
                return
            }
            NSPasteboard.general.setString(paths.joined(separator:"\n"),forType:.string)
        }
        func collectionView(_ collectionView:NSCollectionView,numberOfItemsInSection section:Int) -> Int { owner.entries.count }
        func collectionView(_ collectionView:NSCollectionView,itemForRepresentedObjectAt indexPath:IndexPath) -> NSCollectionViewItem {
            let tile = collectionView.makeItem(withIdentifier:.init("file-tile"),for:indexPath) as! FileTile
            let entry = owner.entries[indexPath.item]
            let date = entry.metadata.modified ?? entry.metadata.created
            tile.icon.image = NSImage(systemSymbolName:entry.artwork.0,accessibilityDescription:entry.folder ? "Folder" : "File")
            tile.icon.contentTintColor = NSColor(entry.artwork.1)
            tile.filename.stringValue = entry.name.isEmpty ? "(empty prefix)" : entry.name
            tile.filename.textColor = NSColor(entry.id == owner.reveal ? Ink.mint : Ink.white)
            let size = entry.size.map(formattedBytes) ?? (entry.folder ? "Folder" : "")
            let stamp = owner.showDates ? date?.formatted(date:.numeric,time:.omitted) : nil
            tile.info.stringValue = [size,stamp].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator:" · ")
            tile.info.textColor = NSColor(Ink.quiet)
            tile.view.toolTip = entry.name + (date.map { "\n"+$0.formatted(date:.long,time:.standard) } ?? "")
            tile.highlight()
            return tile
        }
        func syncGridSelection() {
            guard !syncing,let grid else { return }
            let ids = Set(grid.selectionIndexes.compactMap { owner.entries.indices.contains($0) ? owner.entries[$0].id : nil })
            if owner.pane.selection != ids { owner.pane.selection = ids }
        }
        func collectionView(_ collectionView:NSCollectionView,didSelectItemsAt indexPaths:Set<IndexPath>) { syncGridSelection() }
        func collectionView(_ collectionView:NSCollectionView,didDeselectItemsAt indexPaths:Set<IndexPath>) { syncGridSelection() }
        func collectionView(_ collectionView:NSCollectionView,pasteboardWriterForItemAt indexPath:IndexPath) -> NSPasteboardWriting? {
            writer(indexPath.item)
        }
        func tableView(_ tableView:NSTableView,pasteboardWriterForRow row:Int) -> NSPasteboardWriting? { writer(row) }
        private func writer(_ row:Int) -> NSPasteboardWriting? {
            guard owner.pane.ready,owner.canTransfer,owner.entries.indices.contains(row) else { return nil }
            let item = NSPasteboardItem()
            item.setString(owner.pane.dragID,forType:transferType)
            return item
        }
        func tableView(_ tableView:NSTableView,validateDrop info:NSDraggingInfo,proposedRow row:Int,proposedDropOperation operation:NSTableView.DropOperation) -> NSDragOperation {
            guard accepts(info) else { return [] }
            tableView.setDropRow(-1,dropOperation:.on)
            return .copy
        }
        private func sourcePane(_ info:NSDraggingInfo) -> String? {
            (info.draggingSource as? FileListTable)?.paneID ?? (info.draggingSource as? FileGrid)?.paneID
        }
        private func accepts(_ info:NSDraggingInfo) -> Bool {
            guard owner.pane.ready,owner.canDrop,info.draggingSourceOperationMask.contains(.copy) else { return false }
            if let source = sourcePane(info) { return owner.other.ready && source == owner.other.dragID }
            return info.draggingPasteboard.types?.contains(.fileURL) == true
        }
        func collectionView(_ collectionView:NSCollectionView,validateDrop info:NSDraggingInfo,
                            proposedIndexPath indexPath:AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation operation:UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            guard accepts(info) else { return [] }
            operation.pointee = .before
            return .copy
        }
        func collectionView(_ collectionView:NSCollectionView,acceptDrop info:NSDraggingInfo,
                            indexPath:IndexPath,dropOperation:NSCollectionView.DropOperation) -> Bool {
            accept(info)
        }
        func tableView(_ tableView:NSTableView,acceptDrop info:NSDraggingInfo,row:Int,dropOperation:NSTableView.DropOperation) -> Bool {
            accept(info)
        }
        private func accept(_ info:NSDraggingInfo) -> Bool {
            guard accepts(info) else { return false }
            if sourcePane(info) != nil {
                owner.drop()
            } else {
                let board = info.draggingPasteboard
                guard let urls = board.readObjects(forClasses:[NSURL.self],
                    options:[.urlReadingFileURLsOnly:true]) as? [URL],
                    !urls.isEmpty, urls.count == board.pasteboardItems?.count else { return false }
                owner.finderDrop(urls)
            }
            return true
        }
    }
}
