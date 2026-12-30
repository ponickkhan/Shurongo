#if canImport(SwiftTerm)
import AppKit
import SwiftTerm

// Shurongo retains PTY, paste and focus policy. SwiftTerm owns the grid,
// input method, selection and Metal drawable for one local Studio tab.
@MainActor final class NativeStudio:SwiftTerm.TerminalView,TerminalViewDelegate {
    weak var session:Session?
    var renderError:String?
    private var historyLimit = 5000
    private var searchTask:Task<Void,Never>?
    private var searchToken = ""
    private var query = ""
    private var sensitive = false
    private var live = false
    private var hits = [Int:String]()

    static func make(for session:Session) -> NativeStudio {
        let view = NativeStudio(frame:NSRect(x:0,y:0,width:900,height:600),font:.monospacedSystemFont(ofSize:CGFloat(session.fontSize),weight:.regular),options:TerminalOptions(scrollback:5000))
        view.session = session
        view.terminalDelegate = view
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.textArea)
        view.setAccessibilityLabel("Studio terminal")
        do { try view.setUseMetal(true) }
        catch { view.renderError = error.localizedDescription }
        return view
    }
    func start() {
        guard let state=terminalInputStateSnapshot() else { return }
        session?.terminalSize(Int32(state.dimensions.cols),Int32(state.dimensions.rows),ready:true)
    }
    func sizeChanged(source:SwiftTerm.TerminalView,newCols:Int,newRows:Int) {
        guard session?.started == true,window != nil,bounds.width > 0,bounds.height > 0 else { return }
        session?.terminalSize(Int32(newCols),Int32(newRows),ready:false)
    }
    func setTerminalTitle(source:SwiftTerm.TerminalView,title:String) {}
    func hostCurrentDirectoryUpdate(source:SwiftTerm.TerminalView,directory:String?) {}
    // Resolve visible filenames against the actual local shell, never a
    // terminal-supplied working directory or a hidden hyperlink destination.
    nonisolated static func localPath(_ text:String,in directory:String) -> URL? {
        let parts=text.split(separator:":",omittingEmptySubsequences:false)
        guard (1...3).contains(parts.count),let first=parts.first,!first.isEmpty,
              parts.dropFirst().allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              text.utf8.count <= 1024, text.safeDisplay == text,
              !first.hasPrefix("~"),!first.hasPrefix("//"),!first.split(separator:"/").contains(".."),
              !first.unicodeScalars.contains(where:{$0.properties.generalCategory == .format}) else { return nil }
        let root = URL(fileURLWithPath:directory,isDirectory:true)
        let url = URL(fileURLWithPath:String(first),isDirectory:false,relativeTo:root).absoluteURL
        guard url.path.hasPrefix(directory == "/" ? "/" : directory+"/") else { return nil }
        return url
    }
    nonisolated static func revealable(_ text:String,in folder:String) -> URL? {
        guard let candidate=localPath(text,in:folder) else { return nil }
        let root=URL(fileURLWithPath:folder).resolvingSymlinksInPath().path
        let resolved=candidate.resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(root == "/" ? "/" : root+"/"),
              let info=try? resolved.resourceValues(forKeys:[.isRegularFileKey,.volumeIsLocalKey]),
              info.isRegularFile == true, info.volumeIsLocal == true else { return nil }
        return resolved
    }
    override func resolveLocalLink(_ link:String,shellDirectory:URL?) -> TerminalLocalLinkResolution {
        guard let session, session.host == nil,session.block == nil,session.phase == .connected,
              let path=Self.localPath(link,in:session.shellFolder ?? session.directory) else { return .blocked }
        return .file(path)
    }
    func requestOpenLink(source:SwiftTerm.TerminalView,request:TerminalLinkRequest) {
        guard source === self,!request.isExplicit,let session,window?.isKeyWindow == true,
              session.owner?.search.acceptsKeys(session) == true else { return }
        let text = request.link
        Task { [weak self,weak session] in
            guard let session,let folder = await session.localLinkDirectory(),
                  let url = await Task.detached(priority:.userInitiated,operation:{
                      Self.revealable(text,in:folder)
                  }).value, self?.window?.isKeyWindow == true,
                  session.owner?.search.acceptsKeys(session) == true, session.phase == .connected else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
    func requestOpenLink(source:SwiftTerm.TerminalView,link:String,params:[String:String]) {}
    func rangeChanged(source:SwiftTerm.TerminalView,startY:Int,endY:Int) {}
    func scrolled(source:SwiftTerm.TerminalView,position:Double) {
        // SwiftTerm also reports zero on an empty screen and in full-screen apps.
        session?.nativeScrolled(position < 0.999999 && source.canScroll)
    }
    func selectionFinished(source:SwiftTerm.TerminalView) { session?.nativeSelection(getSelection()) }
    override func mouseDown(with event:NSEvent) {
        if let session { session.owner?.search.choosePane(session); session.claimViewport() }
        super.mouseDown(with:event)
    }
    override func insertText(_ string:Any,replacementRange:NSRange) {
        let value = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        if value.contains("\n") || value.contains("\r") || Session.cleanPaste(value) != value {
            unmarkText()
            pasteString(value)
        } else { super.insertText(value,replacementRange:replacementRange) }
    }
    override func paste(_ sender:Any) {
        if let value=NSPasteboard.general.string(forType:.string) { pasteString(value) }
    }
    var usesBracketedPaste:Bool { terminalInputStateSnapshot()?.bracketedPasteMode == true }
    func pasteString(_ text:String) {
        session?.receiveInput(text,paste:true,reply:false,bracketed:usesBracketedPaste,unsafe:false)
    }
    func send(source:SwiftTerm.TerminalView,data:ArraySlice<UInt8>) {
        guard let text=String(bytes:data,encoding:.utf8) else { return }
        session?.receiveInput(text,paste:false,reply:false,bracketed:false,unsafe:false)
    }
    // Protocol responses travel separately from user input. Never forward
    // arbitrary callback payloads or respond to queries replayed from history.
    nonisolated static func isStatusReply(_ data:ArraySlice<UInt8>) -> Bool {
        guard (3..<256).contains(data.count), data.starts(with:[27,91]),
              let last = data.last, last == 99 || last == 110 || last == 82 else { return false }
        return data.dropFirst(2).dropLast().allSatisfy {
            (48...57).contains($0) || $0 == 59 || $0 == 62 || $0 == 63
        }
    }
    nonisolated override func send(source:Terminal,data:ArraySlice<UInt8>) {
        guard Thread.current.threadDictionary["studio-replay"] == nil,Self.isStatusReply(data) else { return }
        let text=String(decoding:data,as:UTF8.self)
        // feed() on the main thread already owns this turn of the run loop.
        // The actual write remains off-thread on the ordered PTY queue.
        if Thread.isMainThread {
            MainActor.assumeIsolated { session?.receiveInput(text,paste:false,reply:true,bracketed:false,unsafe:false) }
        } else {
            Task { @MainActor [weak self] in
                self?.session?.receiveInput(text,paste:false,reply:true,bracketed:false,unsafe:false)
            }
        }
    }
    func render(_ data:Data,replay:Bool = false) {
        if replay { Thread.current.threadDictionary["studio-replay"] = true }
        feed(byteArray:Array(data)[...])
        if replay { Thread.current.threadDictionary.removeObject(forKey:"studio-replay") }
        if live && searchTask == nil {
            searchTask = Task { [weak self] in
                try? await Task.sleep(for:.milliseconds(140))
                guard !Task.isCancelled,let self else { return }
                self.searchTask = nil
                self.scan(snapshot:false)
            }
        }
    }
    func configure(_ theme:String,size:Int,defaults:UserDefaults) {
        let light = ["Porcelain","Clean","Paper"].contains(theme)
        let palette = ["Carbon":0x101216,"Porcelain":0xffffff,"Slate":0x10141a,"Midnight":0x10131b,
                       "Graphite":0x111313,"Lagoon":0x0b171c,"Forest":0x0d1c19,"Ember":0x1d1816,
                       "Ink":0x08090b,"Clean":0xffffff,"Paper":0xfaf8f2]
        func color(_ rgb:Int)->NSColor {
            NSColor(srgbRed:CGFloat(rgb>>16)/255,green:CGFloat((rgb>>8)&255)/255,blue:CGFloat(rgb&255)/255,alpha:1)
        }
        let name = defaults.string(forKey:"terminalFont") ?? ""
        let face = name == "Hack Nerd Font" ? "HackNerdFontMono-Regular" : name
        let pt = CGFloat(size)
        font = NSFont(name:face,size:pt) ?? NSFont(name:"Menlo",size:pt) ?? .monospacedSystemFont(ofSize:pt,weight:.regular)
        let spacing=CGFloat(min(2,max(1,defaults.object(forKey:"terminalHeight") as? Double ?? 1.25)))
        if lineSpacing != spacing { lineSpacing=spacing }
        let ansi = light
            ? [0x181e2a,0xb01e33,0x14634f,0x805123,0x354da0,0x872357,0x016377,0x585460,
               0x676371,0xb62d3d,0x126849,0x885011,0x244dae,0x933769,0x006c79,0x322e37]
            : [0x292b28,0xff8275,0xa6d499,0xedc278,0x94bded,0xe2a6ca,0x7fd1c5,0xe6e5da,
               0x999b90,0xff9e94,0xb8e3ae,0xffdb97,0xadcfff,0xefbbdc,0x9ae4d8,0xfffdf6]
        installColors(ansi.map { rgb in
            SwiftTerm.Color(red:UInt16(rgb>>16)*257,green:UInt16((rgb>>8)&255)*257,blue:UInt16(rgb&255)*257)
        })
        nativeBackgroundColor = color(palette[theme] ?? 0x10131b)
        superview?.layer?.backgroundColor=nativeBackgroundColor.cgColor
        nativeForegroundColor = color(light ? 0x181e2a : 0xf0f2f5)
        caretColor = color(light ? 0x3153ae : 0x8fbaff)
        selectedTextBackgroundColor = color(light ? 0xc8dbff : 0x375276)
        let blink = defaults.object(forKey:"terminalBlink") as? Bool ?? true
        switch defaults.string(forKey:"terminalCursor") {
        case "bar": setCursorStyle(blink ? .blinkBar : .steadyBar)
        case "underline": setCursorStyle(blink ? .blinkUnderline : .steadyUnderline)
        default: setCursorStyle(blink ? .blinkBlock : .steadyBlock)
        }
        let limit = min(100000,max(100,defaults.object(forKey:"terminalLines") as? Int ?? 5000))
        if historyLimit != limit { historyLimit = limit; changeScrollback(limit) }
    }

    // Expose visible text with UTF-16 offsets, including composed characters.
    private var accessibleText:String { terminalStateSnapshot().visibleRows.map(\.text).joined(separator:"\n") }
    override func accessibilityValue() -> Any? { accessibleText }
    override func accessibilityNumberOfCharacters() -> Int { accessibleText.utf16.count }
    override func accessibilitySelectedText() -> String? { getSelection() ?? "" }
    override func accessibilitySelectedTextRange() -> NSRange {
        guard let view=terminalContentSnapshot(region:.viewport) else { return NSRange(location:NSNotFound,length:0) }
        let selection=studioSelectionStart
        let absolute=selection.map { $0.row + view.capturedRange.lowerBound - terminalStateSnapshot().viewportRow } ?? view.cursorRow
        let column=selection?.col ?? view.cursorColumn
        guard let row=view.rows.first(where:{$0.absoluteRow==absolute}) else { return NSRange(location:NSNotFound,length:0) }
        let preceding=view.rows.prefix(while:{$0.absoluteRow < absolute}).reduce(0) { $0+$1.text.utf16.count+1 }
        let offset=row.cells.prefix(max(0,column)).reduce(0) { count,cell in
            count + (cell.width <= 0 ? 0 : max(1,cell.text.utf16.count))
        }
        let start=preceding+min(row.text.utf16.count,offset)
        let length=(getSelection() ?? "").utf16.count
        return NSRange(location:start,length:min(length,max(0,accessibleText.utf16.count-start)))
    }
    override func accessibilityLine(for index:Int) -> Int {
        let text=accessibleText as NSString
        guard index >= 0,index <= text.length else { return NSNotFound }
        return text.substring(to:index).utf16.filter { $0 == 10 }.count
    }
    override func accessibilityRange(forLine index:Int) -> NSRange {
        let lines=terminalStateSnapshot().visibleRows
        guard lines.indices.contains(index) else { return NSRange(location:NSNotFound,length:0) }
        return NSRange(location:lines.prefix(index).reduce(0){ $0 + $1.text.utf16.count+1 },
                       length:lines[index].text.utf16.count+(index+1 < lines.count ? 1 : 0))
    }
    override func accessibilityVisibleCharacterRange() -> NSRange { NSRange(location:0,length:accessibleText.utf16.count) }
    override func accessibilityString(for range:NSRange) -> String? {
        let text = accessibleText as NSString
        guard range.location >= 0,range.length >= 0,range.location <= text.length,range.length <= text.length-range.location else { return nil }
        return text.substring(with:range)
    }

    func find(_ needle:String,backward:Bool,sensitive:Bool) -> Bool {
        let options = SearchOptions(caseSensitive:sensitive)
        return backward ? findPrevious(needle,options:options) : findNext(needle,options:options)
    }
    func command(_ action:String,token:String,needle:String,sensitive:Bool,live:Bool,line:Int?) -> Bool {
        switch action {
        case "start":
            searchToken = token
            query = needle
            self.sensitive = sensitive
            self.live = live
            hits.removeAll()
            scan(snapshot:true)
        case "pause","clear":
            searchTask?.cancel()
            searchTask = nil
            self.live = false
            if action == "clear" { hits.removeAll();query = "";searchToken = "" }
        case "resume": self.live = true; scan(snapshot:false)
        case "deselect": selectNone()
        case "jump":
            guard let line,let expected=hits[line],
                  let current=terminalContentSnapshot(region:.rows(line..<(line+1)))?.rows.first,
                  current.text == expected else { return false }
            guard let view=terminalContentSnapshot(region:.viewport) else { return false }
            let row=line-view.capturedRange.lowerBound+terminalStateSnapshot().viewportRow
            guard row >= 0 else { return false }
            scrollTo(row:max(0,row-3))
            setSelectionRange(start:Position(col:0,row:row),end:Position(col:current.cells.count,row:row))
        default: return false
        }
        return true
    }
    private func scan(snapshot:Bool) {
        guard let session,let search=session.owner?.search,!query.isEmpty else { return }
        let token=searchToken
        guard let grid=terminalContentSnapshot(region:.history(maximumScrollbackRows:5000)),grid.bufferKind != .alt else {
            search.receive(["generation":token,"alternate":true,"done":true],from:session)
            return
        }
        var rows=[Int:String](),count=0
        for row in grid.rows.reversed() {
            let text=row.text
            guard text.range(of:query,options:sensitive ? [] : .caseInsensitive) != nil else { continue }
            count += 1
            if count > 500 { break }
            rows[row.absoluteRow] = text
        }
        let removed = hits.keys.filter { rows[$0] != hits[$0] }
        var added = rows.keys.sorted().filter { rows[$0] != hits[$0] }
        hits = rows
        var drops = Array(removed)
        repeat {
            let batch = added.prefix(32).map { ["id":$0,"excerpt":String(decoding:(rows[$0] ?? "").utf16.prefix(240),as:UTF16.self)] as [String:Any] }
            added.removeFirst(batch.count)
            search.receive(["generation":token,"adds":batch,"removes":drops,"snapshot":snapshot,
                            "done":added.isEmpty,"capped":count>500],from:session)
            drops = []
        } while !added.isEmpty
    }
}
#endif
