import SwiftUI

// Local only. Never reconstruct commands by listening to PTY input or output.
// The lifetime is a single session, including in a split with the same host.
struct CommandRecall {
    private(set) var recent:[String] = []
    static let examples = [
        "ls -la","pwd","df -h","du -sh ","free -h","uptime","whoami","uname -a",
        "ps aux","ps -eo pid,comm,%cpu,%mem --sort=-%cpu","top","tail -f ","tail -n 100 ",
        "cat ","less ","cd ","find . -name ","grep -n ","git status","git diff","git log --oneline",
        "docker ps","docker compose ps","docker logs --tail 100 ","docker stats --no-stream",
        "systemctl status ","systemctl list-units --failed","journalctl -u ","journalctl -n 100",
        "kubectl get pods","kubectl get services","kubectl logs ","ss -lnt","ip addr","history"
    ]
    static func valid(_ line:String) -> Bool {
        line.utf8.count <= 4096 && Snippet.allowed(line) && line.safeDisplay == line &&
        !line.hasPrefix("~") && !line.unicodeScalars.contains { $0.properties.generalCategory == .format }
    }
    mutating func remember(_ line:String) {
        guard Self.valid(line), !line.hasPrefix(" ") else { return }
        recent.removeAll { $0 == line }
        recent.insert(line,at:0)
        if recent.count > 40 { recent.removeLast() }
    }
    func matches(_ query:String) -> [String] {
        let pool = recent + Self.examples.filter { !recent.contains($0) }
        guard !query.isEmpty else { return pool }
        let prefix = pool.filter { $0.hasPrefix(query) }
        let other = pool.filter { !$0.hasPrefix(query) && $0.localizedCaseInsensitiveContains(query) }
        return prefix + other
    }
}

// Let the field editor handle text selection, Option-arrow navigation and IME.
// Intercept only the completion/navigation keys while this field owns focus.
private struct DraftField:NSViewRepresentable {
    @Binding var text:String
    let move:(Int)->Void
    let complete:()->Void
    let insert:()->Void
    let cancel:()->Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    final class Coordinator:NSObject,NSTextFieldDelegate {
        var parent:DraftField
        init(_ field:DraftField) { parent = field }
        func controlTextDidChange(_ note:Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }
        func control(_ control:NSControl,textView:NSTextView,doCommandBy selector:Selector) -> Bool {
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.move(-1)
            case #selector(NSResponder.moveDown(_:)): parent.move(1)
            case #selector(NSResponder.insertTab(_:)): parent.complete()
            case #selector(NSResponder.insertNewline(_:)): parent.insert()
            case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
            default: return false
            }
            return true
        }
    }
    func makeNSView(context:Context) -> NSTextField {
        let field = NSTextField()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = .monospacedSystemFont(ofSize:15,weight:.regular)
        field.placeholderString = "Type or find a command"
        field.setAccessibilityLabel("Local command draft")
        field.setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        field.delegate = context.coordinator
        DispatchQueue.main.async { [weak field] in
            guard let field,let window = field.window,window.isKeyWindow,window.attachedSheet == nil else { return }
            window.makeFirstResponder(field)
            if let editor = field.currentEditor() as? NSTextView {
                editor.isAutomaticQuoteSubstitutionEnabled = false
                editor.isAutomaticDashSubstitutionEnabled = false
                editor.isAutomaticTextReplacementEnabled = false
                editor.isAutomaticSpellingCorrectionEnabled = false
            }
        }
        return field
    }
    func updateNSView(_ field:NSTextField,context:Context) {
        context.coordinator.parent = self
        if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() { return }
        if field.stringValue != text {
            field.stringValue = text
            field.currentEditor()?.selectedRange = NSRange(location:text.utf16.count,length:0)
        }
    }
}

struct CommandDraft:View {
    @ObservedObject var session:Session
    @EnvironmentObject private var tabs:Tabs
    @State private var line = ""
    @State private var index = 0
    @State private var remember = false
    @State private var failed = false

    private var matches:[String] { session.recall.matches(line) }
    private var valid:Bool { CommandRecall.valid(line) }
    private func move(_ step:Int) {
        guard !matches.isEmpty else { return }
        index = (index + step + matches.count) % matches.count
    }
    private func complete() {
        if matches.indices.contains(index) { line = matches[index] }
    }
    private func cancel() {
        tabs.draftTarget = nil
        if tabs.search.selectedPane === session { tabs.search.focus(session) }
    }
    private func insert() {
        guard valid, tabs.draftTarget == session.id,
              tabs.search.selectedPane === session, session.insert(line) else { failed = true; return }
        if remember { session.recall.remember(line) }
        tabs.draftTarget = nil
    }

    private var suggestions:some View {
        let candidates = matches
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing:2) {
                    ForEach(candidates.indices,id:\.self) { i in
                        let command = candidates[i]
                        let recent = session.recall.recent.contains(command)
                        Button { line = command } label: {
                            HStack(spacing:10) {
                                Image(systemName:recent ? "clock" : "terminal").frame(width:18)
                                    .foregroundStyle(i == index ? Ink.mint : Ink.quiet)
                                Text(command).font(.system(size:13,design:.monospaced))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                if i == index { Text("Tab").font(.caption).foregroundStyle(Ink.quiet) }
                            }.padding(.horizontal,10).frame(height:30)
                                .background(i == index ? Ink.highlight : .clear,in:RoundedRectangle(cornerRadius:7))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).id(i)
                    }
                }
            }.frame(height:CGFloat(min(candidates.count,4))*32)
                .onChange(of:index) { _,i in proxy.scrollTo(i) }
                .onChange(of:line) { _,_ in if !candidates.isEmpty { proxy.scrollTo(0) } }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack {
                Text("Compose").font(.headline)
                Text(session.host?.projectAddress ?? session.title).foregroundStyle(Ink.quiet)
                    .lineLimit(1).truncationMode(.middle)
                if session.host?.environment == .production { EnvironmentMark(value:.production) }
                Spacer()
                Button(action:cancel) { Image(systemName:"xmark").frame(width:24,height:24) }
                    .buttonStyle(.plain).help("Close · Esc").accessibilityLabel("Close composer")
            }
            HStack(spacing:9) {
                Image(systemName:"chevron.right").foregroundStyle(Ink.mint)
                DraftField(text:$line,move:move,complete:complete,insert:insert,cancel:cancel)
                    .frame(height:21)
                Button("Insert ↩",action:insert).disabled(!valid)
            }.padding(10).surface(9,color:Ink.field)
            if !line.isEmpty && !valid {
                Text("Use one line up to 4,096 bytes without control characters or a leading ~.").foregroundStyle(Ink.warning)
            } else if failed {
                Text("Check that this terminal is connected and selected.").foregroundStyle(Ink.warning)
            } else if !matches.isEmpty { suggestions }
            HStack {
                Toggle("Remember in this tab",isOn:$remember).toggleStyle(.checkbox)
                    .disabled(line.hasPrefix(" ")).help("Only keep this draft in memory until disconnect. Never save secrets.")
                Spacer()
                if !session.recall.recent.isEmpty {
                    Button("Clear recent") { session.recall = CommandRecall(); index = 0 }.buttonStyle(.link)
                }
            }.font(.callout)
            Text("Tab completes. Return inserts at the cursor. Review the line before running it.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            if session.host != nil {
                Text("Server prompt   ·   Tab  Files      ↑  Previous command      ⌃R  Search history")
                    .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(16).frame(maxWidth:560).surface(15).foregroundStyle(Ink.white)
            .shadow(color:.black.opacity(0.28),radius:16,y:6)
            .onChange(of:line) { _,value in
                index = 0; failed = false
                if value.hasPrefix(" ") { remember = false }
            }
    }
}
