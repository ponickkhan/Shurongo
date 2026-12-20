import Foundation
import CryptoKit
import Combine

struct UpgradeError:LocalizedError {
    let errorDescription:String?
    init(_ message:String) { errorDescription = message }
}

// Lock the outgoing bundle itself, not a pathname that can survive a crash.
// The helper inherits this descriptor before the parent exits. After RENAME_SWAP
// the lock follows the old directory and the replacement can start immediately.
enum UpdateHandoff {
    static func hold(_ app:URL) throws -> FileHandle {
        let fd = open(app.path,O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw UpgradeError("Couldn’t open the app for updating.") }
        let handle = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        guard flock(fd,LOCK_EX | LOCK_NB) == 0 else {
            try? handle.close()
            throw UpgradeError("Couldn’t reserve this copy of Shurongo for updating. Try again.")
        }
        return handle
    }

    static func replacing(_ app:URL) -> Bool {
        let fd = open(app.path,O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return flock(fd,LOCK_SH | LOCK_NB) != 0 && errno == EWOULDBLOCK
    }
}

enum ReleaseProof {
    static func verify(_ archive:Data,signature:Data,key:Data,version:ReleaseVersion) throws {
        let proof = Data((version.tag+"\n").utf8) + Data(SHA256.hash(data:archive))
        guard let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation:key),
              publicKey.isValidSignature(signature,for:proof) else {
            throw UpgradeError("The publisher signature didn’t match. Your installed app is unchanged.")
        }
    }
    static func archiveURL(_ version:ReleaseVersion) -> URL {
        let package = "Shurongo-"+version.tag.dropFirst()+"-macOS-universal.zip"
        return URL(string:"https://github.com/ponickkhan/Shurongo/releases/download/"+version.tag+"/"+package)!
    }
    // Read a private snapshot. A file-backed mapping could change after verification.
    static func verifiedArchive(_ url:URL,signature:Data,key:Data,version:ReleaseVersion) throws -> Data {
        let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard values.isRegularFile == true,let size = values.fileSize,size <= 512 * 1024 * 1024 else {
            throw UpgradeError("The downloaded update is not a supported ZIP.")
        }
        let bytes = try Data(contentsOf:url)
        try verify(bytes,signature:signature,key:key,version:version)
        return bytes
    }
    static func validate(_ app:URL,version:ReleaseVersion,key:String) throws {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOf:plist),
              info["CFBundleIdentifier"] as? String == "local.shurongo.workspace",
              info["ShurongoReleaseTag"] as? String == version.tag,
              info["ShurongoUpdateKey"] as? String == key,
              info["CFBundleExecutable"] as? String == "Shurongo" else {
            throw UpgradeError("The package doesn’t match this version of Shurongo.")
        }
    }
}

final class UpgradeProcess:@unchecked Sendable {
    private let lock = NSLock()
    private var current:Process?
    private var cancelled = false
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        cancelled = true
        if let current,current.isRunning { current.terminate() }
    }
    @discardableResult func run(_ path:String,_ args:[String],input:Data? = nil,failure:String) throws -> Data {
        let process = Process(),pipe = Pipe()
        let source = input == nil ? nil : Pipe()
        process.executableURL = URL(fileURLWithPath:path)
        process.arguments = args
        process.standardInput = source?.fileHandleForReading ?? FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH":"/usr/bin:/bin:/usr/sbin:/sbin","LANG":"en_US.UTF-8"]
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try process.run()
            current = process
        }
        if let source,let input {
            // ditto receives exactly the verified bytes, never a mutable archive path.
            let writer = source.fileHandleForWriting
            _ = fcntl(writer.fileDescriptor,F_SETNOSIGPIPE,1)
            do { try writer.write(contentsOf:input); try writer.close() }
            catch { try? writer.close(); process.waitUntilExit(); throw UpgradeError(failure) }
        }
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        try lock.withLock {
            current = nil
            if cancelled { throw CancellationError() }
        }
        guard process.terminationStatus == 0 else { throw UpgradeError(failure) }
        return output
    }
}

// The app and updater use the same pinned key. Only the updater swaps bundles,
// after its parent exits. Keep the old copy until the new one opens.
enum SignedAppUpdate {
    @MainActor static func install(app:URL,folder:URL,current:ReleaseVersion,target:ReleaseVersion,
                                   key:String,signature:Data,reopen:() async throws -> Void) async throws {
        let fm = FileManager.default
        let parent = app.deletingLastPathComponent()
        guard let raw = Data(base64Encoded:key),raw.count == 32,
              target > current, current.beta != nil || target.beta == nil,
              folder.deletingLastPathComponent().path == parent.path,
              folder.lastPathComponent.hasPrefix(".shurongo-update-"),
              UUID(uuidString:String(folder.lastPathComponent.dropFirst(".shurongo-update-".count))) != nil,
              try folder.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false,
              try app.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink == false else {
            throw UpgradeError("Couldn’t locate a compatible update for this copy of Shurongo.")
        }
        let fresh = parent.appendingPathComponent(".shurongo-install-"+UUID().uuidString)
        let staged = fresh.appendingPathComponent("Shurongo.app")
        let archive = folder.appendingPathComponent("update.zip")
        try fm.createDirectory(at:fresh,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        var safeToRemove = true
        defer {
            if safeToRemove { try? fm.removeItem(at:fresh) }
            try? fm.removeItem(at:archive)
            _ = rmdir(folder.path)
        }
        try await Task.detached {
            let bytes = try ReleaseProof.verifiedArchive(archive,signature:signature,key:raw,version:target)
            let runner = UpgradeProcess()
            try runner.run("/usr/bin/ditto",["-x","-k","-",fresh.path],input:bytes,failure:"Couldn’t extract the verified update.")
            try ReleaseProof.validate(staged,version:target,key:key)
            try runner.run("/usr/bin/codesign",["--verify","--strict","--deep",staged.path],failure:"The staged app failed verification.")
        }.value
        // An external upgrade during the download must never be overwritten.
        try ReleaseProof.validate(app,version:current,key:key)
        guard renamex_np(staged.path,app.path,UInt32(RENAME_SWAP)) == 0 else {
            throw UpgradeError("Couldn’t replace the app. Check permissions in Applications.")
        }
        do {
            try ReleaseProof.validate(app,version:target,key:key)
            try await reopen()
        } catch {
            if renamex_np(staged.path,app.path,UInt32(RENAME_SWAP)) != 0 {
                safeToRemove = false
                throw UpgradeError("Couldn’t restore the previous app. It was kept at "+staged.path)
            }
            throw error
        }
    }
}

@MainActor final class UpdateInstaller:ObservableObject {
    static let shared = UpdateInstaller()
    enum Stage:String {
        case idle = ""
        case preparing = "Preparing update…"
        case signature = "Getting the publisher signature…"
        case downloading = "Downloading Shurongo…"
        case verifying = "Verifying the signed package…"
    }
    @Published private(set) var stage = Stage.idle
    var step:String { stage.rawValue }
    @Published private(set) var failure:String?
    @Published private(set) var ready:ReleaseVersion?
    @Published private(set) var target:ReleaseVersion?
    @Published private(set) var received:Int64 = 0
    @Published private(set) var expected:Int64?
    @Published private(set) var progress:Double?
    private var work:Task<Void,Never>?
    private var executor:UpgradeProcess?
    private var folder:URL?
    private var preparedSignature:Data?
    var running:Bool { stage != .idle }
    var publicKey:String? {
        guard let key = Bundle.main.object(forInfoDictionaryKey:"ShurongoUpdateKey") as? String,
              Data(base64Encoded:key)?.count == 32 else { return nil }
        return key
    }
    func cancel() { executor?.cancel(); work?.cancel() }
    func discard() {
        if let folder { try? FileManager.default.removeItem(at:folder) }
        folder = nil
        preparedSignature = nil
        ready = nil
        target = nil
        received = 0
        expected = nil
        failure = nil
    }
    func prepare(_ version:ReleaseVersion) {
        guard !running,let installed = ReleaseVersion.installed,version > installed,
              installed.beta != nil || version.beta == nil else { return }
        discard()
        let runner = UpgradeProcess()
        executor = runner
        target = version
        stage = .preparing
        work = Task {
            defer { stage = .idle; progress = nil; work = nil; executor = nil }
            do {
                guard let key = publicKey,let raw = Data(base64Encoded:key) else {
                    throw UpgradeError("This build has no publisher key. Install the official package first.")
                }
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForResource = 600
                config.httpCookieStorage = nil
                config.urlCredentialStorage = nil
                let session = URLSession(configuration:config)
                defer { session.invalidateAndCancel() }
                stage = .signature
                let url = ReleaseProof.archiveURL(version)
                let (signature,response) = try await session.data(from:url.appendingPathExtension("sig"))
                guard (response as? HTTPURLResponse)?.statusCode == 200,signature.count == 64 else {
                    throw UpgradeError("The publisher signature is unavailable. Try again later.")
                }
                try await prepareArchive(version,runner,session:session,signature:signature,key:raw)
                try Task.checkCancellation()
                preparedSignature = signature
                ready = version
            } catch {
                discard()
                if !Task.isCancelled {
                    target = version
                    failure = (error as? UpgradeError)?.localizedDescription ?? "Couldn’t download the update from GitHub. Check your connection and available disk space."
                }
            }
        }
    }
    private func prepareArchive(_ version:ReleaseVersion,_ runner:UpgradeProcess,session:URLSession,signature:Data,key:Data) async throws {
        let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath:parent.path) else { throw UpgradeError("Move Shurongo to a writable Applications folder or use the manual download.") }
        let directory = parent.appendingPathComponent(".shurongo-update-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        folder = directory
        stage = .downloading
        expected = version.archiveBytes
        let delegate = DownloadMeter { [weak self] bytes,total in
            Task { @MainActor in
                guard let self,self.executor === runner,self.stage == .downloading,bytes >= self.received else { return }
                self.received = bytes
                if total > 0 { self.expected = total }
                if let size = self.expected,size > 0 { self.progress = min(1,Double(bytes)/Double(size)) }
            }
        }
        let (url,result) = try await session.download(from:ReleaseProof.archiveURL(version),delegate:delegate)
        guard (result as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        progress = nil
        stage = .verifying
        try await Task.detached {
            defer { try? FileManager.default.removeItem(at:url) }
            let bytes = try ReleaseProof.verifiedArchive(url,signature:signature,key:key,version:version)
            try bytes.write(to:directory.appendingPathComponent("update.zip"),options:.atomic)
        }.value
    }
    func startHelper() throws {
        guard let ready, let preparedSignature,let folder else { throw UpgradeError("The installation changed. Check for updates again.") }
        let helper = Process()
        helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ShurongoUpdater")
        helper.arguments = [String(ProcessInfo.processInfo.processIdentifier),ready.tag,folder.path,preparedSignature.base64EncodedString()]
        let outgoing = try UpdateHandoff.hold(Bundle.main.bundleURL)
        defer { try? outgoing.close() }
        helper.standardInput = outgoing
        try helper.run()
        self.folder = nil
    }
}

private final class DownloadMeter:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    let changed:(Int64,Int64)->Void
    init(_ changed:@escaping (Int64,Int64)->Void) { self.changed = changed }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,
                    totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        changed(totalBytesWritten,totalBytesExpectedToWrite)
    }
}
