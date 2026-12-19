import AppKit
import UniformTypeIdentifiers

@MainActor final class DraftEditor:NSObject,NSWindowDelegate,NSTextViewDelegate,NSTextFieldDelegate {
    private static var editors:[ObjectIdentifier:DraftEditor] = [:]
    private let window = NSWindow(contentRect:NSRect(x:0,y:0,width:780,height:540),
        styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
    private let name = NSTextField()
    private let scroll = NSTextView.scrollableTextView()
    private var text:NSTextView { scroll.documentView as! NSTextView }
    private let status = NSTextField(wrappingLabelWithString:"")
    private let cursor = NSTextField(labelWithString:"Ln 1   Col 1")
    private lazy var gutter = DraftRuler(scrollView:scroll,orientation:.verticalRuler)
    private let save = NSButton()
    private let external = NSButton()
    private let spinner = NSProgressIndicator()
    private weak var pane:Browser?
    private let folder:Location
    private var original:TextFile?
    private var draft:URL?
    private var busy = false
    private var dirty = false { didSet { window.isDocumentEdited = dirty } }
    private var crlf = false
    private var bom = false
    private var ready = false

    static func open(_ pane:Browser,_ entry:Entry? = nil,external:Bool = false) {
        guard pane.ready else { return }
        let editor = DraftEditor(pane,entry)
        editors[ObjectIdentifier(editor)] = editor
        editor.window.makeKeyAndOrderFront(nil)
        if let entry { editor.load(entry,external:external) }
        else {
            editor.ready = true
            editor.update(pane.location.provider == .s3
                ? "New S3 object  ·  Bucket access rules apply. This window closes after creation."
                : "New UTF-8 file  ·  Save to create it in this folder.")
            editor.window.makeFirstResponder(editor.name)
        }
    }
    static var pendingForUpdate:Bool {
        editors.values.contains { $0.busy || $0.dirty || $0.draft != nil }
    }
    static func allowQuit() -> Bool {
        for editor in Array(editors.values) where editor.busy || editor.dirty || editor.draft != nil {
            editor.window.makeKeyAndOrderFront(nil)
            guard editor.windowShouldClose(editor.window) else { return false }
            editor.window.close()
        }
        return true
    }
    private init(_ source:Browser,_ entry:Entry?) {
        pane = source
        folder = source.location
        super.init()
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.minSize = NSSize(width:580,height:340)
        window.title = entry?.name ?? "New file"
        window.subtitle = folder.label
        window.center()
        window.setFrameAutosaveName("ShurongoTextEditor")
        name.placeholderString = "File name, e.g. .env or deploy.sh"
        name.stringValue = entry?.name ?? ""
        name.isEditable = entry == nil
        name.isBezeled = entry == nil
        name.drawsBackground = entry == nil
        name.font = .systemFont(ofSize:14,weight:.medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        name.delegate = self
        name.setContentHuggingPriority(.defaultLow,for:.horizontal)
        status.setContentHuggingPriority(.defaultLow,for:.horizontal)
        save.target = self
        save.action = #selector(commit)
        save.keyEquivalent = "s"
        save.keyEquivalentModifierMask = .command
        save.bezelStyle = .rounded
        save.bezelColor = .controlAccentColor
        external.target = self
        external.action = #selector(openWith)
        external.bezelStyle = .rounded
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        status.font = .systemFont(ofSize:12)
        status.maximumNumberOfLines = 3
        let find = NSButton(image:NSImage(systemSymbolName:"magnifyingglass",accessibilityDescription:"Find")!,target:self,action:#selector(showFind(_:)))
        find.toolTip = "Find (⌘F)"
        find.keyEquivalent = "f"
        find.keyEquivalentModifierMask = .command
        find.bezelStyle = .rounded
        cursor.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        cursor.textColor = .secondaryLabelColor
        cursor.setContentCompressionResistancePriority(.required,for:.horizontal)
        let header = NSStackView(views:[name,NSView(),find,external,save])
        let footer = NSStackView(views:[spinner,status,NSView(),cursor])
        for row in [header,footer] {
            row.orientation = .horizontal
            row.spacing = 10
        }
        let view = window.contentView!
        for part in [header,scroll,footer] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            let margin:CGFloat = part === scroll ? 0 : 16
            part.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:margin).isActive = true
            part.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-margin).isActive = true
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo:view.topAnchor,constant:12),
            scroll.topAnchor.constraint(equalTo:header.bottomAnchor,constant:12),
            footer.topAnchor.constraint(equalTo:scroll.bottomAnchor,constant:10),
            footer.bottomAnchor.constraint(equalTo:view.bottomAnchor,constant:-10)
        ])
        scroll.borderType = .lineBorder
        name.widthAnchor.constraint(greaterThanOrEqualToConstant:180).isActive = true
        text.isRichText = false
        if #available(macOS 15.0, *) { text.writingToolsBehavior = .none }
        text.importsGraphics = false
        text.allowsUndo = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isAutomaticTextCompletionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isGrammarCheckingEnabled = false
        text.isAutomaticLinkDetectionEnabled = false
        text.isAutomaticDataDetectionEnabled = false
        text.smartInsertDeleteEnabled = false
        text.textContainerInset = NSSize(width:16,height:15)
        text.font = .monospacedSystemFont(ofSize:14,weight:.regular)
        text.delegate = self
        gutter.clientView = text
        applyTheme()
        NotificationCenter.default.addObserver(self,selector:#selector(applyTheme),name:Appearance.didChange,object:nil)
        gutter.clipsToBounds = true
        gutter.ruleThickness = 62
        scroll.hasVerticalRuler = true
        scroll.verticalRulerView = gutter
        scroll.rulersVisible = true
        text.textStorage?.delegate = gutter
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self,selector:#selector(redrawGutter),name:NSView.boundsDidChangeNotification,object:scroll.contentView)
    }
    @objc private func applyTheme() {
        window.appearance = NSAppearance(named:Appearance.shared.theme.isLight ? .aqua : .darkAqua)
        window.backgroundColor = NSColor(Ink.bar)
        text.backgroundColor = NSColor(Ink.canvas)
        text.textColor = NSColor(Ink.white)
        text.insertionPointColor = NSColor(Ink.white)
        gutter.fill = NSColor(Ink.bar)
        redrawGutter()
    }
    @objc private func redrawGutter() { gutter.needsDisplay = true }
    @objc private func showFind(_ sender:NSButton) {
        window.makeFirstResponder(text)
        sender.tag = NSTextFinder.Action.showFindInterface.rawValue
        text.performTextFinderAction(sender)
    }
    private func updateCursor() {
        cursor.stringValue = gutter.position(text)
        redrawGutter()
    }
    func textViewDidChangeSelection(_ notification:Notification) {
        updateCursor()
    }
    private func update(_ message:String,error:Bool = false) {
        status.stringValue = message
        status.textColor = error ? .systemRed : .secondaryLabelColor
        if busy { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        name.isEnabled = !busy && draft == nil
        text.isEditable = ready && !busy && draft == nil
        save.isEnabled = ready && !busy && draft == nil
        save.title = original == nil ? "Create file" : "Save"
        external.title = draft == nil ? "Open With…" : "Review changes"
        external.isEnabled = ready && !busy
    }
    private func display(_ file:TextFile) {
        bom = file.bom
        let raw = file.text
        let normalized = raw.replacingOccurrences(of:"\r\n",with:"\n")
        crlf = raw.contains("\r\n") && !raw.replacingOccurrences(of:"\r\n",with:"").contains("\n")
        text.string = crlf ? normalized : raw
        updateCursor()
        text.undoManager?.removeAllActions()
        window.makeFirstResponder(text)
    }
    private func data() throws -> Data {
        let raw = text.string
        let value = crlf ? raw.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\n",with:"\r\n") : raw
        let bytes = (bom ? Data([239,187,191]) : Data()) + Data(value.utf8)
        try TextFile.check(bytes)
        return bytes
    }
    private func load(_ entry:Entry,external:Bool) {
        busy = true
        update("Opening file…")
        let location = folder
        Task {
            let result = await Task.detached { try location.readText(entry.name) }.result
            busy = false
            do {
                let file = try result.get()
                original = file
                ready = true
                update("UTF-8  ·  ⌘F to find  ·  ⌘S to save")
                display(file)
                if external { openWith() }
            } catch { update(error.localizedDescription,error:true) }
        }
    }
    func textDidChange(_ notification:Notification) { updateCursor(); changed() }
    func controlTextDidChange(_ obj:Notification) { changed() }
    private func changed() {
        dirty = true
        update("Unsaved changes  ·  ⌘S to save")
    }
    @objc private func commit() {
        guard ready,!busy,draft == nil else { return }
        let file = name.stringValue, location = folder, previous = original
        do {
            try folder.checkFileName(file)
            let bytes = try data()
            if previous?.bytes == bytes { dirty = false; update("No changes to save."); return }
            busy = true
            update("Saving…")
            Task {
                let result = await Task.detached { try location.saveText(file,bytes:bytes,original:previous) }.result
                busy = false
                do {
                    original = try result.get()
                    dirty = false
                    name.isEditable = false
                    window.title = file
                    update("Saved  ·  UTF-8  ·  " + formattedBytes(Int64(bytes.count)))
                    window.makeFirstResponder(text)
                    if let pane,pane.location == location {
                        if file.hasPrefix("."),location.provider == .local,!pane.showHidden { pane.showHidden = true }
                        pane.refreshAfterTransfer(location,highlight:Entry(file,false).id)
                    }
                    ActivityLog.shared.record(.files,previous == nil ? "Created file" : "Saved text file",location.logTarget,.success)
                    if location.provider == .s3 { window.close() }
                } catch { update(error.localizedDescription,error:true) }
            }
        } catch { update(error.localizedDescription,error:true) }
    }
    private func removeDraft() {
        if let draft { try? fm.removeItem(at:draft.deletingLastPathComponent()) }
        draft = nil
    }
    @objc private func openWith() {
        guard ready,!busy else { return }
        if let draft {
            do {
                let file = try TextFile.local(draft.path)
                removeDraft()
                dirty = true
                update("Imported for review. Press ⌘S to update the original.")
                display(file)
            } catch { update("Can’t read the temporary copy. Save it as UTF-8 text in the same location and retry.",error:true) }
            return
        }
        do { try folder.checkFileName(name.stringValue); _ = try data() }
        catch { update(error.localizedDescription,error:true); return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath:"/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Open copy"
        panel.message = "Choose a trusted text editor. It will receive a temporary copy and may keep its own history or sync it. For secrets, use Shurongo’s built-in editor."
        panel.beginSheetModal(for:window) { [weak self] result in
            guard let self,result == .OK,let app = panel.url else { return }
            self.launch(app)
        }
    }
    private func launch(_ app:URL) {
        do {
            try folder.checkFileName(name.stringValue)
            let dir = fm.temporaryDirectory.appendingPathComponent("shurongo-"+UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:dir,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            let copy = dir.appendingPathComponent(name.stringValue)
            draft = copy
            guard fm.createFile(atPath:copy.path,contents:try data(),attributes:[.posixPermissions:0o600]) else {
                throw Failure("Couldn’t create a private working copy.")
            }
            busy = true
            update("Opening a private copy…")
            let config = NSWorkspace.OpenConfiguration()
            config.addsToRecentItems = false
            NSWorkspace.shared.open([copy],withApplicationAt:app,configuration:config) { [weak self] _,error in
                Task { @MainActor in
                    guard let self else { return }
                    self.busy = false
                    if error != nil {
                        self.removeDraft()
                        self.update("Couldn’t open this app. Choose a text editor.",error:true)
                    } else {
                        self.update("Save and close the copy in the other app, then click Review changes. The original stays untouched until you save here.")
                    }
                }
            }
        } catch { removeDraft(); update(error.localizedDescription,error:true) }
    }
    func windowShouldClose(_ sender:NSWindow) -> Bool {
        guard !busy else { NSSound.beep(); return false }
        guard dirty || draft != nil else { return true }
        let alert = NSAlert()
        alert.messageText = "Discard unsaved changes?"
        alert.informativeText = draft == nil ? "Changes in this window will be lost." : "The external working copy will be deleted. Review changes first to keep them."
        alert.addButton(withTitle:"Keep editing")
        alert.addButton(withTitle:"Discard").hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }
    func windowWillClose(_ notification:Notification) {
        removeDraft()
        Self.editors.removeValue(forKey:ObjectIdentifier(self))
    }
}

// Only draw the first visual fragment of each logical line, including the empty
// line after a final newline. Ruler coordinates track both scrolling and Find.
@MainActor private final class DraftRuler:NSRulerView,@preconcurrency NSTextStorageDelegate {
    var fill = NSColor.textBackgroundColor
    private var lines = DraftLines()
    override var isFlipped:Bool { true }

    func textStorage(_ textStorage:NSTextStorage,didProcessEditing mask:NSTextStorageEditActions,
                     range editedRange:NSRange,changeInLength delta:Int) {
        if mask.contains(.editedCharacters) {
            lines.invalidate(from:editedRange.location)
            needsDisplay = true
        }
    }
    func position(_ text:NSTextView) -> String {
        guard let source = text.textStorage?.mutableString else { return "" }
        let offset = min(source.length,text.selectedRange().location)
        let line = lines.line(at:offset,in:source)
        let column = source.substring(with:NSRange(location:line.start,length:offset-line.start)).count + 1
        return "Ln \(line.number)   Col \(column)"
    }
    override func drawHashMarksAndLabels(in rect:NSRect) {
        guard let text = clientView as? NSTextView,let layout = text.layoutManager,
              let container = text.textContainer,let source = text.textStorage?.mutableString else { return }
        fill.setFill()
        bounds.fill()
        NSColor.separatorColor.setFill()
        NSRect(x:bounds.maxX-1,y:bounds.minY,width:1,height:bounds.height).fill()
        let origin = text.textContainerOrigin
        let visible = text.visibleRect.offsetBy(dx:-origin.x,dy:-origin.y)
        let glyphs = layout.glyphRange(forBoundingRect:visible,in:container)
        let current = lines.line(at:text.selectedRange().location,in:source).number
        let font = NSFont.monospacedDigitSystemFont(ofSize:12,weight:.regular)
        func mark(_ offset:Int,_ fragment:NSRect) {
            let line = lines.line(at:offset,in:source)
            guard offset == line.start else { return }
            let label = String(line.number) as NSString
            let attributes:[NSAttributedString.Key:Any] = [.font:font,.foregroundColor:line.number == current ? NSColor.labelColor : NSColor.secondaryLabelColor]
            let size = label.size(withAttributes:attributes)
            let y = convert(NSPoint(x:0,y:origin.y+fragment.midY),from:text).y
            label.draw(at:NSPoint(x:bounds.width-size.width-10,y:round(y-size.height/2)),withAttributes:attributes)
        }
        if glyphs.length > 0 {
            layout.enumerateLineFragments(forGlyphRange:glyphs) { _,used,_,range,_ in
                mark(layout.characterIndexForGlyph(at:range.location),used)
            }
        }
        if layout.extraLineFragmentTextContainer === container {
            mark(source.length,layout.extraLineFragmentRect)
        }
    }
}
