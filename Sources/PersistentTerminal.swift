import SwiftUI

enum LocalTerminals {
    static let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/shurongo")

    static func call(_ request:TerminalRequest) async throws -> TerminalResult {
        try await Task.detached(priority:.userInitiated) {
            let path = TerminalWire.path
            if request.method == "new" { try TerminalWire.start(path:path,executable:helper) }
            return try TerminalWire(path:path).request(request)
        }.value
    }
    static func list() async throws -> [TerminalBlock] {
        guard FileManager.default.fileExists(atPath:TerminalWire.path) else { return [] }
        return try await call(TerminalRequest(method:"ls")).blocks ?? []
    }
}

// The view owns just one subscription. Dropping it never sends an end request.
@MainActor final class TerminalAttachment {
    private var wire:TerminalWire?
    private var stopped = false
    private let writes = DispatchQueue(label:"shurongo.terminal.input")
    func connect(_ id:UUID,ready:@escaping (TerminalBlock)->Void,
                 display:@escaping (Data,Bool,@escaping ()->Void)->Void,
                 ended:@escaping (Int32)->Void) {
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            do {
                let socket = try TerminalWire(path:TerminalWire.path)
                let result = try socket.request(TerminalRequest(method:"attach",block:id))
                guard let block = result.blocks?.first,block.id == id else { throw TerminalFault("Invalid terminal.") }
                socket.streaming(true)
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.stopped else { socket.stop(); return }
                    self.wire = socket
                    ready(block)
                }
                let capacity = DispatchSemaphore(value:8)
                while true {
                    let (kind,bytes) = try socket.next()
                    switch kind {
                    case .output,.history:
                        if bytes.isEmpty { continue }
                        guard capacity.wait(timeout:.now()+10) == .success else { throw TerminalFault("Viewer stalled.") }
                        DispatchQueue.main.async { [weak self] in
                            guard self?.stopped == false else { capacity.signal(); return }
                            display(bytes,kind == .history) { capacity.signal() }
                        }
                    case .json:
                        let result = try JSONDecoder().decode(TerminalResult.self,from:bytes)
                        if let status=result.status {
                            DispatchQueue.main.async { [weak self] in
                                if self?.stopped == false { ended(Int32(status)<<8) }
                            }
                            return
                        }
                        if let info=result.blocks?.first,info.id == id {
                            DispatchQueue.main.async { [weak self] in
                                if self?.stopped == false { ready(info) }
                            }
                        }
                    default: throw TerminalFault("Unexpected stream data.")
                    }
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.stopped == false { ended(-1) }
                }
            }
        }
    }
    func write(_ kind:TerminalFrame,_ bytes:Data) {
        guard let wire else { return }
        writes.async {
            do {
                for i in stride(from:0,to:bytes.count,by:65536) {
                    try wire.write(kind,bytes.subdata(in:i..<min(i+65536,bytes.count)))
                }
            } catch { wire.stop() }
        }
    }
    func resize(_ cols:Int32,_ rows:Int32,focus:Bool) {
        write(focus ? .focus : .size,Data([UInt8(cols>>8),UInt8(truncatingIfNeeded:cols),
                                          UInt8(rows>>8),UInt8(truncatingIfNeeded:rows)]))
    }
    func detach() {
        stopped = true
        wire?.stop()
        wire = nil
    }
    deinit { wire?.stop() }
}

@MainActor extension Tabs {
    private static let remembered = "terminal.attached.v1"
    static func remember(_ id:UUID,attached:Bool) {
        var ids = UserDefaults.standard.stringArray(forKey:remembered) ?? []
        ids.removeAll { $0 == id.uuidString }
        if attached { ids.append(id.uuidString) }
        UserDefaults.standard.set(Array(ids.suffix(16)),forKey:remembered)
    }
    func restoreShells() {
        // Reopen after the last window closed, but don't mirror a private
        // terminal into every additional window created with Command-N.
        guard AppDelegate.workspaces.keyEnumerator().allObjects.count == 1 else { return }
        let ids = UserDefaults.standard.stringArray(forKey:Self.remembered) ?? []
        guard !ids.isEmpty else { return }
        Task { [weak self] in
            guard let live=try? await LocalTerminals.list(),let self,self.isForeground,self.sessions.isEmpty else { return }
            let known = live.filter { ids.contains($0.id.uuidString) }
            for pane in known { attachShell(pane) }
        }
    }
    func attachShell(_ info:TerminalBlock) {
        if let existing=sessions.first(where:{ $0.block?.id == info.id && !$0.closed }) {
            selectTerminal(existing)
            return
        }
        do {
            let pane = try Session(host:nil,path:info.directory,studio:info.studio == true,block:info)
            pane.owner = self
            let other = sessions.first { $0.block?.window == info.window && !$0.closed && partner($0) == nil }
            sessions.append(pane)
            if let other,let axis=info.axis ?? other.block?.axis {
                stacked = axis == "down"
                selected = other.id.uuidString
                pair(other,pane)
            }
            Self.remember(info.id,attached:true)
            showProjectTab(pane)
        } catch { issue = error.localizedDescription }
    }
    func confirmPersistentStudio() {
        guard let window,window.attachedSheet == nil else { return }
        let dialog=NSAlert()
        dialog.messageText="Keep this shell running after you quit?"
        dialog.informativeText="Other processes running as your Mac user can read and control persistent terminals. Use a local test folder without secrets. Closing a tab detaches it. Choose End to stop the shell."
        dialog.addButton(withTitle:"Cancel")
        dialog.addButton(withTitle:"Start Studio")
        dialog.beginSheetModal(for:window) { [weak self] reply in
            if reply == .alertSecondButtonReturn { self?.persistentShell(studio:true) }
        }
    }
    func persistentShell(beside session:Session? = nil,stack:Bool = false,studio:Bool = false) {
        let request = TerminalRequest(method:session == nil ? "new" : "split",block:session?.block?.id,
                                      directory:session?.shellFolder ?? (session == nil ? newTabDirectory : nil),
                                      axis:stack ? "down" : "right",studio:session?.block?.studio ?? studio,
                                      compact:UserDefaults.standard.object(forKey:"compactPrompt") as? Bool != false,
                                      hints:UserDefaults.standard.object(forKey:"terminalSuggestions") as? Bool,
                                      recentHints:UserDefaults.standard.bool(forKey:"studioRecentHints"),
                                      personalProfile:UserDefaults.standard.bool(forKey:"studioPersonalProfile"))
        Task { [weak self] in
            do {
                guard let pane=try await LocalTerminals.call(request).blocks?.first,let self,self.isForeground else { return }
                self.attachShell(pane)
            } catch { self?.issue = error.localizedDescription }
        }
    }
    func changePersistentSplit(_ pane:Session,axis:String) {
        guard let block=pane.block,partner(pane)?.block?.window == block.window else { return }
        Task { [weak self] in
            do { _ = try await LocalTerminals.call(TerminalRequest(method:"layout",block:block.id,axis:axis)) }
            catch { self?.issue = error.localizedDescription }
        }
    }
    func endShell(_ session:Session) {
        guard let block=session.block else { return }
        Task { [weak self] in
            do {
                _ = try await LocalTerminals.call(TerminalRequest(method:"end",block:block.id))
                if self?.sessions.contains(where:{ $0 === session }) == true { self?.close(session) }
            } catch { self?.issue = error.localizedDescription }
        }
    }
}

struct PersistentPicker:View {
    let open:(TerminalBlock?)->Void
    @State private var running:[TerminalBlock] = []
    @State private var problem = false
    private func group(_ title:String,_ states:[String]) -> some View {
        let panes = running.filter { states.contains($0.state) }
        return Group {
            if !panes.isEmpty {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Ink.quiet)
                ForEach(panes) { pane in
                    Button { open(pane) } label: {
                        HStack(spacing:8) {
                            Image(systemName:pane.state == "blocked" ? "hand.raised" : "terminal")
                                .foregroundStyle(pane.state == "blocked" ? Ink.warning : Ink.mint)
                            Text(pane.name).font(.system(size:13,weight:.medium))
                            Text(verbatim:(pane.directory as NSString).lastPathComponent.safeDisplay)
                                .foregroundStyle(Ink.quiet).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(pane.activity).font(.caption).foregroundStyle(Ink.quiet)
                        }.frame(height:28).contentShape(Rectangle())
                    }.buttonStyle(SidebarStyle())
                }
            }
        }
    }
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            Button { open(nil) } label: {
                HStack(spacing:9) {
                    Image(systemName:"terminal").foregroundStyle(Ink.mint)
                    Text("New persistent terminal").font(.system(size:13,weight:.medium))
                    Spacer()
                    Text("Local").foregroundStyle(Ink.quiet).font(.caption)
                }.frame(height:28).contentShape(Rectangle())
            }.buttonStyle(SidebarStyle())
            Text("Keeps running after you quit. Other programs under your Mac account can read and control these shells.")
                .font(.caption).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            if problem { Text("Couldn’t reach the local helper.").font(.caption).foregroundStyle(Ink.warning) }
            if !running.isEmpty {
                ScrollView {
                    VStack(alignment:.leading,spacing:4) {
                        group("Waiting on you",["blocked"])
                        group("Working",["working"])
                        group("Done",["done","errored"])
                        group("Idle",["idle"])
                    }
                }.frame(height:min(155,CGFloat(49*running.count))).scrollBounceBehavior(.basedOnSize)
            }
        }.task {
            do { running = try await LocalTerminals.list() }
            catch { problem = true }
        }
    }
}
