import SwiftUI
import AppKit

private let transferType = NSPasteboard.PasteboardType("local.shurongo.file-transfer")

final class FileListTable:NSTableView {
    var openItem:(()->Void)?
    var showInfo:(()->Void)?
    var allFiles:(()->Void)?
    var paneID = ""
    override func selectAll(_ sender:Any?) { allFiles?() }
    override func performKeyEquivalent(with event:NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           let key = event.charactersIgnoringModifiers {
            if key == "a" { allFiles?(); return true }
            if key == "i",numberOfSelectedRows == 1 { showInfo?(); return true }
        }
        return super.performKeyEquivalent(with:event)
    }
    var context:((Int)->NSMenu?)?
    override func keyDown(with event:NSEvent) {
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

struct FileTable:NSViewRepresentable {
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
    let shareFiles:([URL])->Void

    func makeCoordinator() -> Controller { Controller(self) }
    func makeNSView(context:Context) -> NSScrollView {
        let scroll = NSScrollView(), table = FileListTable()
        let controller = context.coordinator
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
        table.allFiles = { [weak controller] in controller?.owner.pane.selectFiles() }
        table.openItem = { [weak controller] in controller?.openEntry() }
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

    @MainActor final class Controller:NSObject,NSTableViewDataSource,NSTableViewDelegate {
        var owner:FileTable
        weak var table:FileListTable?
        var syncing = false
        var lastReveal:Data?
        var loaded = false
        var previousPath = ""
        var previousTheme:WorkspaceTheme?
        init(_ owner:FileTable) { self.owner = owner }
        func update(_ next:FileTable) {
            guard let table else { return }
            let path = next.pane.location.label
            let theme = Appearance.shared.theme
            let datesChanged = owner.showDates != next.showDates
            let reload = datesChanged || theme != previousTheme || !loaded || previousPath != path || owner.entries != next.entries || owner.canTransfer != next.canTransfer
            owner = next
            syncing = true
            defer { syncing = false }
            if datesChanged { table.rowHeight = next.showDates ? 46 : 36 }
            if reload {
                previousTheme = theme
                loaded = true
                table.reloadData()
                if previousPath != path { table.scroll(.zero) }
                previousPath = path
            }
            let indexes = IndexSet(owner.entries.indices.filter { owner.selected.contains(owner.entries[$0].id) })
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
            cell.check.isHidden = entry.folder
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
            cell.action.isEnabled = entry.folder || owner.canTransfer
            cell.action.toolTip = entry.folder ? "Open folder" : actionTitle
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
            let files = owner.pane.chosen
            if files.count == 1,let file = files.first,!file.folder,owner.pane.location.provider != .s3 {
                DraftEditor.open(owner.pane,file)
            } else { activate() }
        }
        @objc func properties() {
            guard let table,table.numberOfSelectedRows == 1,owner.entries.indices.contains(table.selectedRow) else { return }
            owner.inspect(owner.entries[table.selectedRow])
        }
        @objc func external() {
            if let file = owner.pane.chosen.first { DraftEditor.open(owner.pane,file,external:true) }
        }
        @objc func newFile() { DraftEditor.open(owner.pane) }
        @objc func activate() {
            let entries = owner.pane.chosen
            if entries.count == 1, let item = entries.first, item.folder {
                owner.pane.navigate(owner.pane.location.entering(item.name))
            } else if owner.canTransfer { owner.review(entries) }
        }
        func menu(_ index:Int) -> NSMenu {
            let menu = NSMenu()
            func option(_ title:String,_ action:Selector) {
                menu.addItem(withTitle:title,action:action,keyEquivalent:"").target = self
            }
            if index >= 0 {
                if owner.entries[index].folder { option("Open folder",#selector(activate)) }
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
                if table?.numberOfSelectedRows == 1 {
                    menu.addItem(.separator())
                    let info = menu.addItem(withTitle:"Properties…",action:#selector(properties),keyEquivalent:"i")
                    info.target = self
                }
                option("Copy path",#selector(copyPath))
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
        @objc func create() { owner.pane.newFolder = true }
        @objc func copyPath() {
            let location = owner.pane.location
            let paths = owner.pane.chosen.map { item -> String in
                if item.folder { return location.entering(item.name).label }
                let path = location.child(item.name)
                return location.provider == .s3 ? "s3://"+location.bucket+"/"+path : path
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(paths.joined(separator:"\n"),forType:.string)
        }
        func tableView(_ tableView:NSTableView,pasteboardWriterForRow row:Int) -> NSPasteboardWriting? {
            guard owner.canTransfer,!owner.entries[row].folder else { return nil }
            let item = NSPasteboardItem()
            item.setString(owner.pane.dragID,forType:transferType)
            return item
        }
        func tableView(_ tableView:NSTableView,validateDrop info:NSDraggingInfo,proposedRow row:Int,proposedDropOperation operation:NSTableView.DropOperation) -> NSDragOperation {
            guard owner.canDrop, info.draggingSourceOperationMask.contains(.copy) else { return [] }
            if let source = info.draggingSource as? FileListTable {
                guard source.paneID == owner.other.dragID else { return [] }
            } else if info.draggingPasteboard.types?.contains(.fileURL) != true { return [] }
            tableView.setDropRow(-1,dropOperation:.on)
            return .copy
        }
        func tableView(_ tableView:NSTableView,acceptDrop info:NSDraggingInfo,row:Int,dropOperation:NSTableView.DropOperation) -> Bool {
            guard owner.canDrop, info.draggingSourceOperationMask.contains(.copy) else { return false }
            if let source = info.draggingSource as? FileListTable {
                guard source.paneID == owner.other.dragID else { return false }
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
