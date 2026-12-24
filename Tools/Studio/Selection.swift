// Compiled inside the pinned SwiftTerm module. A substring search is ambiguous
// when several terminal lines contain the same selected word.
import AppKit
extension TerminalView {
    public var studioSelectionStart:Position? {
        withTerminal { _ in
            guard selection.active else { return nil }
            let a=selection.start,b=selection.end
            return a.row < b.row || (a.row == b.row && a.col < b.col) ? a : b
        }
    }
}
