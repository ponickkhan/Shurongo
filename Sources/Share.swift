import Foundation
import Combine
import Darwin
import CryptoKit

// A live croc process belongs to the workspace, not the visible page.
@MainActor final class FileShare:ObservableObject, Identifiable {
    let id = UUID()
    var number = 0
    var finished:((FileShare)->Void)?
    // Only one sender may use croc’s default LAN relay ports at a time.
    private static weak var localSender:FileShare?
    enum Mode:String,CaseIterable { case send = "Send", receive = "Receive" }
    enum Phase:Equatable { case ready,waiting,transferring,stopping,stopped,done,failed }
    @Published var mode = Mode.send
    @Published private(set) var phase = Phase.ready
    @Published private(set) var files:[URL] = []
    @Published var destination = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    @Published var input = ""
    @Published private(set) var code = ""
    @Published private(set) var message = ""
    @Published private(set) var percent:Int?
    @Published private(set) var received:URL?
    private(set) var receivedLabel = ""
    @Published private(set) var executable:URL?
    private var process:Process?
    private var staging:URL?
    private var sources:[LocalVersion] = []
    var total:Int64 { sources.reduce(0) { $0 + $1.size } }
    var active:Bool { process != nil }
    var phrase:String { input.trimmingCharacters(in:.whitespacesAndNewlines) }
    var valid:Bool {
        phrase.range(of:#"^[A-Za-z0-9][A-Za-z0-9._-]{5,127}\z"#,options:.regularExpression) != nil
    }
    init() { detect() }
    func detect() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/croc")
        executable = fm.isExecutableFile(atPath:helper.path) ? helper : nil
    }
    #if TESTING
    func useFixture(_ url:URL) { executable = url }
    #endif
    static func makeCode() -> String {
        let alphabet = Array("abcdefghjkmnpqrstuvwxyz23456789")
        let parts = (0..<3).map { _ in String((0..<5).map { _ in alphabet.randomElement()! }) }
        return ([String(Int.random(in:1000...9999))] + parts).joined(separator:"-")
    }
    func reset() {
        guard !active else { return }
        files = []
        sources = []
        received = nil
        input = ""
        code = ""
        message = ""
        percent = nil
        phase = .ready
    }
    func choose(_ urls:[URL]) {
        guard !active,!urls.isEmpty else { return }
        reset()
        mode = .send
        do {
            let batch = try FinderBatch(urls)
            guard batch.files.count <= 100,
                  batch.files.allSatisfy({ $0.name.rangeOfCharacter(from:.controlCharacters) == nil &&
                      $0.name.rangeOfCharacter(from:CharacterSet(charactersIn:"*?[]\\")) == nil }) else {
                throw Failure("Choose up to 100 files without wildcard or control characters in their names.")
            }
            files = batch.files.map { URL(fileURLWithPath:batch.source.child($0.name)) }
            sources = batch.files.compactMap(\.version)
        } catch { message = error.localizedDescription }
    }
    func remove(_ index:Int) {
        guard !active,files.indices.contains(index) else { return }
        files.remove(at:index)
        sources.remove(at:index)
    }
    func start() {
        guard !active,let executable else { return }
        received = nil
        let sending = mode == .send
        guard sending ? !files.isEmpty : valid else { return }
        let secret = sending ? Self.makeCode() : phrase
        let child = Process()
        let pipe = Pipe()
        message = ""
        percent = nil
        let home = fm.temporaryDirectory.appendingPathComponent("shurongo-share-"+UUID().uuidString,isDirectory:true)
        do {
            var args = ["--disable-clipboard","--ignore-stdin","--yes"]
            if sending {
                guard sources.count == files.count,zip(files,sources).allSatisfy({ LocalVersion($0.0.path) == $0.1 }) else {
                    throw Failure("A file changed since selection. Choose your files again.")
                }
                child.currentDirectoryURL = files[0].deletingLastPathComponent()
                args.append("send")
                if Self.localSender != nil { args.append("--no-local") }
                args += ["--"] + files.map { "./"+$0.lastPathComponent }
            } else {
                let temp = destination.appendingPathComponent(".shurongo-receive-"+UUID().uuidString,isDirectory:true)
                try fm.createDirectory(at:temp,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                staging = temp
                child.currentDirectoryURL = temp
                args.append("--rename")
            }
            try fm.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            child.environment = ["CROC_SECRET":secret,"HOME":home.path,"XDG_CONFIG_HOME":home.path,
                                 "PATH":"/usr/bin:/bin","LANG":"en_US.UTF-8"]
            child.executableURL = executable
            child.arguments = args
            child.standardInput = FileHandle.nullDevice
            child.standardOutput = pipe
            child.standardError = pipe
            do { try child.run() }
            catch { try? fm.removeItem(at:home); throw error }
        } catch {
            discardPartial()
            message = (error as? Failure)?.localizedDescription ?? "Couldn’t start sharing. Check folder access and try again."
            phase = .failed
            return
        }
        if sending && Self.localSender == nil { Self.localSender = self }
        process = child
        code = sending ? secret : ""
        input = ""
        phase = .waiting
        // Pipe reads and waitUntilExit block. Keep them off Swift's cooperative pool
        // so a waiting transfer can't starve another transfer's progress or stop.
        // Never display or log raw output, which contains the code.
        let incoming = staging
        DispatchQueue.global(qos: .utility).async { [self] in
            var tail = ""
            var relayError = false
            var progress:Int?
            while true {
                let chunk = pipe.fileHandleForReading.availableData
                if chunk.isEmpty { break }
                let output = tail + String(decoding:chunk,as:UTF8.self)
                if output.contains("could not connect") || output.contains("relay connection failed") { relayError = true }
                if let range = output.range(of:#"\b(?:100|[0-9]{1,2})%"#,options:[.regularExpression,.backwards]),
                   let value = Int(output[range].dropLast()),value != progress {
                    progress = value
                    DispatchQueue.main.async { self.update(child,value) }
                }
                tail = String(output.suffix(96))
            }
            child.waitUntilExit()
            try? fm.removeItem(at:home)
            var protected = true
            if let incoming,child.terminationStatus == 0 {
                do { try RemoteFile.quarantineTree(incoming) }
                catch { protected = false }
            }
            // Enqueue completion after the last progress update for this process.
            DispatchQueue.main.async { [relayError,protected] in self.finish(child,relayError:relayError,protected:protected) }
        }
    }
    private func update(_ child:Process,_ value:Int) {
        guard child === process,phase != .stopping else { return }
        percent = value
        phase = .transferring
    }
    private func discardPartial() {
        if let staging { try? fm.removeItem(at:staging) }
        staging = nil
    }
    private func finish(_ child:Process,relayError:Bool,protected:Bool) {
        guard process === child else { return }
        if Self.localSender === self { Self.localSender = nil }
        process = nil
        code = ""
        percent = nil
        defer { discardPartial(); finished?(self); finished = nil }
        if phase == .stopping { phase = .stopped; message = "Transfer stopped."; return }
        guard child.terminationReason == .exit,child.terminationStatus == 0 else {
            message = relayError ? "Couldn’t reach the croc relay. Check your connection and try again." :
                "Transfer didn’t finish. Check the code, available space and that the other device is still connected."
            phase = .failed
            return
        }
        guard protected else {
            phase = .failed
            message = "Couldn’t apply macOS quarantine. Choose a supported folder and receive only regular files and folders."
            return
        }
        if let staging {
            let destination = staging.deletingLastPathComponent().appendingPathComponent("Shurongo "+UUID().uuidString.prefix(8))
            guard let items = try? fm.contentsOfDirectory(atPath:staging.path), !items.isEmpty,
                  renamex_np(staging.path,destination.path,UInt32(RENAME_EXCL)) == 0 else {
                phase = .failed
                message = "Couldn’t save the received files. Check the destination and try again."
                return
            }
            self.staging = nil
            receivedLabel = items.count == 1 ? items[0] : "\(items.count) items"
            received = destination
        }
        phase = .done
    }
    func stop() {
        guard let process,phase != .stopping else { return }
        code = ""
        phase = .stopping
        if process.isRunning { process.terminate() }
        Task {
            try? await Task.sleep(for:.seconds(1))
            if self.process === process,process.isRunning { kill(process.processIdentifier,SIGKILL) }
        }
    }
    deinit { if let process,process.isRunning { process.terminate() } }
}

// Keep both drafts available while each running job owns its own pipes and staging folder.
@MainActor final class ShareCenter:ObservableObject {
    @Published private(set) var sender = FileShare()
    @Published private(set) var receiver = FileShare()
    @Published private(set) var running:[FileShare] = []
    @Published private(set) var recent:[FileShare] = []
    @Published var warning = ""
    private var nextNumber = 1
    private var receiving:[UUID:SHA256.Digest] = [:]
    var active:Bool { !running.isEmpty }
    init() { receiver.mode = .receive }
    func choose(_ urls:[URL]) { sender.choose(urls) }
    func launch(_ job:FileShare) {
        guard job === sender || job === receiver else { return }
        warning = ""
        let digest = SHA256.hash(data:Data(job.phrase.utf8))
        if job === receiver {
            guard job.valid else { return }
            guard !receiving.values.contains(digest) else {
                warning = "A download is already running for this code."
                return
            }
            guard !running.contains(where:{ $0.code == job.phrase }) else {
                warning = "Enter this code on the other computer."
                return
            }
        }
        job.start()
        guard job.active else { return }
        job.number = nextNumber
        nextNumber += 1
        job.finished = { [weak self] done in
            guard let self else { return }
            self.running.removeAll { $0 === done }
            self.receiving.removeValue(forKey:done.id)
            self.recent = [done] + self.recent.prefix(19)
        }
        if job === sender {
            sender = FileShare()
        } else {
            receiving[job.id] = digest
            let next = FileShare()
            next.mode = .receive
            next.destination = job.destination
            receiver = next
        }
        running.insert(job,at:0)
    }
    func clear() { recent.removeAll() }
    func stop() { for job in running { job.stop() } }
}
