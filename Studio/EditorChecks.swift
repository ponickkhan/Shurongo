import AppKit
import Foundation

@MainActor func checkEditor(_ session:Session,_ window:NSWindow,_ capture:(NSWindow,String)async throws->Void)async throws{
    func expect(_ ok:Bool,_ label:String)throws{
        guard ok else{throw Issue.message("FAIL "+label)}
        print("PASS "+label);fflush(stdout)
    }
    func find(_ view:NSView)->NSTextView?{
        if view.identifier?.rawValue=="studio.source.editor"{return view as? NSTextView}
        for child in view.subviews{if let editor=find(child){return editor}}
        return nil
    }
    let demo=URL(fileURLWithPath:args.last!).appendingPathComponent("screen_modes_test.py")
    let useDemo=files.fileExists(atPath:demo.path)
    let name=useDemo ? "colorama/tests/screen_modes_test.py":"colorama/tests/ansi_test.py"
    let dest=session.dir.appendingPathComponent(name)
    if useDemo{
        try Data(contentsOf:demo).write(to:dest,options:.withoutOverwriting)
        session.refreshFiles()
    }
    defer{
        if useDemo{try? files.removeItem(at:dest);session.refreshFiles()}
    }
    let original=try Data(contentsOf:dest)
    let source=String(decoding:original,as:UTF8.self)
    session.select(name,edit:true);session.reveal(name)
    try await Task.sleep(for:.milliseconds(680))
    guard let root=window.contentView,let view=find(root),let manager=view.layoutManager else{throw Issue.message("No native editor")}
    func tint(_ literal:String)->NSColor?{
        let index=(view.string as NSString).range(of:literal).location
        guard index != NSNotFound else{return nil}
        return manager.temporaryAttribute(.foregroundColor,atCharacterIndex:index,effectiveRange:nil) as? NSColor
    }
    try expect(view.string==source && !session.dirty && !view.isRichText,"editor starts with original plain text")
    let values=["# Copyright","from ","TestCase","assertEqual"].compactMap(tint)
    try expect(Set(values).count==4,"editor renders distinct comment, keyword, type and call colors")
    if useDemo{try expect(tint("'\\033") != nil && tint("0)") != nil && tint("'\\033") != tint("0)"),"escape strings and numeric arguments have distinct colors")}
    window.makeFirstResponder(view)
    try await capture(window,"Editing")
    let appended="\n# বাংলা 🧪\nvalue = 'draft'\n"
    view.breakUndoCoalescing()
    view.insertText(appended,replacementRange:NSRange(location:source.utf16.count,length:0))
    let selection=view.selectedRange()
    try await Task.sleep(for:.milliseconds(300))
    try expect(session.dirty && view.string==source+appended && view.selectedRange()==selection && tint("'draft'") != nil,"typing updates syntax after Unicode text without moving caret")
    view.breakUndoCoalescing()
    view.undoManager?.undo()
    try await Task.sleep(for:.milliseconds(350))
    try expect(!session.dirty && session.draft==source && tint("from ") != nil,"undo restores clean text and highlighting")
    if useDemo{
        view.insertText(appended,replacementRange:NSRange(location:source.utf16.count,length:0))
        try await Task.sleep(for:.milliseconds(180))
        try session.save()
        let saved=try Data(contentsOf:dest)
        try expect(saved==Data((source+appended).utf8),"saved file has exactly the expected UTF-8 bytes")
        try original.write(to:dest,options:.atomic);session.refreshFiles()
    }
    session.select(name)
    try await Task.sleep(for:.milliseconds(450))
    try await capture(window,"Preview")
    let long=String(repeating:"let text = 123\n",count:3400)+"return text"
    let tokens=SourceSyntax.tokens(long,"swift")
    try expect(tokens.last?.range.location==long.utf16.count-11,"highlighting reaches the end of a 51 KB document")
    try expect(SourceSyntax.tokens("echo '#1' # end","sh").map(\.tone)==[.keyword,.string,.comment],"quoted hash and shell comment")
    try expect(SourceSyntax.tokens("/* one\ntwo */ const x = 3","ts").map(\.tone)==[.comment,.keyword,.number],"multiline block comment")
    try expect(SourceSyntax.tokens("return 42","txt").isEmpty,"plain text stays neutral")
}
