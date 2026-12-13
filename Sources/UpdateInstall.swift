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
    static func caskMatches(_ data:Data,version:ReleaseVersion) -> Bool {
        struct Info:Decodable {
            struct Item:Decodable { let version:String; let tap:String; let token:String }
            let casks:[Item]
        }
        guard let info = try? JSONDecoder().decode(Info.self,from:data),info.casks.count == 1,
              let item = info.casks.first else { return false }
        return item.tap == "ponickkhan/tap" && item.token == "shurongo" && "v"+item.version == version.tag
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
    @discardableResult func run(_ path:String,_ args:[String],failure:String) throws -> Data {
        let process = Process(),pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:path)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        process.environment = ["HOME":FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH":"/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "LANG":"en_US.UTF-8","HOMEBREW_NO_AUTO_UPDATE":"1","HOMEBREW_NO_ENV_HINTS":"1",
            "HOMEBREW_NO_ANALYTICS":"1","HOMEBREW_NO_INSTALL_CLEANUP":"1","GIT_TERMINAL_PROMPT":"0"]
        try lock.withLock {
            guard !cancelled else { throw CancellationError() }
            try process.run()
            current = process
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
    @Published private(set) var step = ""
    @Published private(set) var failure:String?
    @Published private(set) var ready:ReleaseVersion?
    @Published private(set) var progress:Double?
    private var work:Task<Void,Never>?
    private var executor:UpgradeProcess?
    private var folder:URL?
    private var preparedPrefix:String?
    var running:Bool { !step.isEmpty }
    var publicKey:String? {
        guard let key = Bundle.main.object(forInfoDictionaryKey:"ShurongoUpdateKey") as? String,
              Data(base64Encoded:key)?.count == 32 else { return nil }
        return key
    }
    func cancel() { executor?.cancel(); work?.cancel() }
    func discard() {
        if let folder { try? FileManager.default.removeItem(at:folder) }
        folder = nil
        ready = nil
        failure = nil
    }
    func prepare(_ version:ReleaseVersion) {
        guard !running,let installed = ReleaseVersion.installed,version > installed,
              installed.beta != nil || version.beta == nil else { return }
        discard()
        let runner = UpgradeProcess()
        executor = runner
        step = "Preparing update…"
        preparedPrefix = BrewUpdate.prefix
        work = Task {
            defer { step = ""; progress = nil; work = nil; executor = nil }
            do {
                if let prefix = preparedPrefix {
                    let path = prefix+"/bin/brew"
                    step = "Refreshing the Homebrew tap…"
                    try await Task.detached {
                        try runner.run(path,["update","--quiet"],failure:"Homebrew couldn’t refresh the tap. Check your connection and try again.")
                        let data = try runner.run(path,["info","--json=v2","--cask","ponickkhan/tap/shurongo"],failure:"The Shurongo tap is unavailable. Try again later.")
                        guard ReleaseProof.caskMatches(data,version:version) else {
                            throw UpgradeError("This release isn’t in your Homebrew tap yet. Check again later.")
                        }
                    }.value
                    step = "Downloading and verifying with Homebrew…"
                    _ = try await Task.detached {
                        try runner.run(path,["fetch","--cask","ponickkhan/tap/shurongo"],failure:"Homebrew couldn’t download or verify the package. Try again.")
                    }.value
                } else {
                    try await prepareArchive(version,runner)
                }
                try Task.checkCancellation()
                ready = version
            } catch {
                discard()
                if !Task.isCancelled { failure = (error as? UpgradeError)?.localizedDescription ?? "The update couldn’t be prepared. Check your network and disk space, then try again." }
            }
        }
    }
    private func prepareArchive(_ version:ReleaseVersion,_ runner:UpgradeProcess) async throws {
        guard let key = publicKey,let raw = Data(base64Encoded:key) else { throw UpgradeError("This build has no publisher key. Install the official package first.") }
        let parent = Bundle.main.bundleURL.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath:parent.path) else { throw UpgradeError("Move Shurongo to a writable Applications folder or use the manual download.") }
        let directory = parent.appendingPathComponent(".shurongo-update-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        folder = directory
        let package = "Shurongo-"+version.tag.dropFirst()+"-macOS-universal.zip"
        let base = "https://github.com/ponickkhan/Shurongo/releases/download/"+version.tag+"/"+package
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 600
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration:config)
        defer { session.invalidateAndCancel() }
        step = "Getting the publisher signature…"
        let (signature,response) = try await session.data(from:URL(string:base+".sig")!)
        guard (response as? HTTPURLResponse)?.statusCode == 200, signature.count == 64 else {
            throw UpgradeError("The publisher signature is unavailable. Try again later.")
        }
        step = "Downloading Shurongo…"
        let delegate = DownloadMeter { [weak self] value in
            Task { @MainActor in if self?.executor === runner { self?.progress = value } }
        }
        let (url,result) = try await session.download(from:URL(string:base)!,delegate:delegate)
        guard (result as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        progress = nil
        step = "Verifying the signed package…"
        try await Task.detached {
            defer { try? FileManager.default.removeItem(at:url) }
            let archive = try Data(contentsOf:url,options:.mappedIfSafe)
            try ReleaseProof.verify(archive,signature:signature,key:raw,version:version)
            let staged = directory.appendingPathComponent("Shurongo.app")
            try runner.run("/usr/bin/ditto",["-x","-k",url.path,directory.path],failure:"Couldn’t unpack the verified update.")
            try ReleaseProof.validate(staged,version:version,key:key)
            try runner.run("/usr/bin/codesign",["--verify","--strict","--deep",staged.path],failure:"The extracted app failed its integrity check.")
        }.value
    }
    func startHelper() throws {
        guard let ready, BrewUpdate.prefix == preparedPrefix else { throw UpgradeError("The installation changed. Check for updates again.") }
        let helper = Process()
        helper.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/ShurongoUpdater")
        helper.arguments = [String(ProcessInfo.processInfo.processIdentifier),ready.tag,preparedPrefix ?? "",folder?.path ?? ""]
        helper.standardInput = FileHandle.nullDevice
        try helper.run()
        folder = nil
    }
}

private final class DownloadMeter:NSObject,URLSessionDownloadDelegate,@unchecked Sendable {
    let changed:(Double)->Void
    init(_ changed:@escaping (Double)->Void) { self.changed = changed }
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didFinishDownloadingTo location:URL) {}
    func urlSession(_ session:URLSession,downloadTask:URLSessionDownloadTask,didWriteData bytesWritten:Int64,
                    totalBytesWritten:Int64,totalBytesExpectedToWrite:Int64) {
        if totalBytesExpectedToWrite > 0 { changed(Double(totalBytesWritten)/Double(totalBytesExpectedToWrite)) }
    }
}
