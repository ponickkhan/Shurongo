import Foundation
import CryptoKit
import Combine

struct UpgradeError:LocalizedError {
    let errorDescription:String?
    init(_ message:String) { errorDescription = message }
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
    static func verifiedArchive(_ url:URL,signature:Data,key:Data,version:ReleaseVersion,cask:Data? = nil) throws -> Data {
        let values = try url.resourceValues(forKeys:[.fileSizeKey,.isRegularFileKey])
        guard values.isRegularFile == true,let size = values.fileSize,size <= 512 * 1024 * 1024 else {
            throw UpgradeError("The downloaded update is not a supported ZIP.")
        }
        let bytes = try Data(contentsOf:url)
        try verify(bytes,signature:signature,key:key,version:version)
        if let cask {
            let digest = SHA256.hash(data:bytes).map { String(format:"%02x",$0) }.joined()
            guard caskMatches(cask,version:version),
                  let json = try JSONSerialization.jsonObject(with:cask) as? [String:Any],
                  let item = (json["casks"] as? [[String:Any]])?.first,
                  item["sha256"] as? String == digest,
                  item["url"] as? String == archiveURL(version).absoluteString else {
                throw UpgradeError("The Homebrew cask does not match the signed release.")
            }
        }
        return bytes
    }
    static func verifyBrew(_ tool:String,runner:UpgradeProcess,version:ReleaseVersion,signature:Data,key:Data) throws {
        let name = "ponickkhan/tap/shurongo"
        let info = try runner.run(tool,["info","--json=v2","--cask",name],failure:"Couldn’t check the Homebrew tap.")
        let cache = try runner.run(tool,["--cache","--cask",name],failure:"Couldn’t find the cached Homebrew ZIP.")
        guard let path = String(data:cache,encoding:.utf8)?.trimmingCharacters(in:.newlines),
              path.hasPrefix("/"), !path.contains("\n"),path.hasSuffix(archiveURL(version).lastPathComponent) else {
            throw UpgradeError("Unexpected Homebrew cache location.")
        }
        _ = try verifiedArchive(URL(fileURLWithPath:path),signature:signature,key:key,version:version,cask:info)
    }
    static func caskMatches(_ data:Data,version:ReleaseVersion) -> Bool {
        struct Info:Decodable {
            struct Item:Decodable { let version:String; let tap:String; let token:String }
            let casks:[Item]
        }
        guard let info = try? JSONDecoder().decode(Info.self,from:data),info.casks.count == 1,
              let item = info.casks.first else { return false }
        return item.tap == "ponickkhan/tap" && item.token == "shurongo" && "v"+item.version == version.tag
    }
    // A refresh can fail on an unrelated tap. Only the selected cask decides eligibility.
    static func requireCask(_ version:ReleaseVersion,info:() throws -> Data,refresh:() throws -> Void) throws {
        if caskMatches(try info(),version:version) { return }
        do { try refresh() }
        catch is CancellationError { throw CancellationError() }
        catch { /* Recheck the cask even after a partial refresh. */ }
        guard caskMatches(try info(),version:version) else {
            throw UpgradeError("Homebrew doesn’t have this release yet. Try again later.")
        }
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
            "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG":"en_US.UTF-8","HOMEBREW_NO_AUTO_UPDATE":"1","HOMEBREW_NO_ENV_HINTS":"1",
            "HOMEBREW_NO_ANALYTICS":"1","HOMEBREW_NO_INSTALL_CLEANUP":"1","GIT_TERMINAL_PROMPT":"0"]
        // Only an explicitly requested, stale cask lookup may refresh Homebrew metadata.
        if args == ["outdated","--cask","ponickkhan/tap/shurongo"] {
            process.environment?.removeValue(forKey:"HOMEBREW_NO_AUTO_UPDATE")
        }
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

@MainActor final class UpdateInstaller:ObservableObject {
    static let shared = UpdateInstaller()
    enum Stage:String {
        case idle = ""
        case preparing = "Preparing update…"
        case cask = "Checking the Homebrew cask…"
        case fetch = "Downloading and verifying with Homebrew…"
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
    private var preparedPrefix:String?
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
        preparedPrefix = BrewUpdate.prefix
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
                if let prefix = preparedPrefix {
                    let path = prefix+"/bin/brew"
                    stage = .cask
                    try await Task.detached {
                        try ReleaseProof.requireCask(version,info:{
                            try runner.run(path,["info","--json=v2","--cask","ponickkhan/tap/shurongo"],failure:"Homebrew couldn’t read the Shurongo cask.")
                        },refresh:{
                            try runner.run(path,["outdated","--cask","ponickkhan/tap/shurongo"],failure:"Homebrew couldn’t refresh the Shurongo cask.")
                        })
                    }.value
                    try Task.checkCancellation()
                    stage = .fetch
                    try await Task.detached {
                        try runner.run(path,["fetch","--cask","ponickkhan/tap/shurongo"],failure:"Homebrew couldn’t download or verify the package. Try again.")
                        try ReleaseProof.verifyBrew(path,runner:runner,version:version,signature:signature,key:raw)
                    }.value
                } else {
                    try await prepareArchive(version,runner,session:session,signature:signature,key:raw)
                }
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
        guard let ready, let preparedSignature, BrewUpdate.prefix == preparedPrefix else { throw UpgradeError("The installation changed. Check for updates again.") }
        let helper = Process()
        helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ShurongoUpdater")
        helper.arguments = [String(ProcessInfo.processInfo.processIdentifier),ready.tag,preparedPrefix ?? "",folder?.path ?? "",preparedSignature.base64EncodedString()]
        helper.standardInput = FileHandle.nullDevice
        try helper.run()
        folder = nil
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
