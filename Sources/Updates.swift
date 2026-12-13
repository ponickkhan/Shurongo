import Foundation
import Combine

struct ReleaseVersion: Comparable {
    let tag:String
    private let numbers:[Int]
    let beta:Int?

    init?(_ tag:String) {
        guard tag.utf8.count <= 64,tag.range(of:#"^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(-beta\.[1-9][0-9]*)?\z"#,options:.regularExpression) != nil else { return nil }
        let parts = tag.dropFirst().split(separator:"-")
        let core = parts[0].split(separator:".").compactMap { Int($0) }
        guard core.count == 3 else { return nil }
        if parts.count == 2 {
            guard let n = Int(parts[1].dropFirst(5)) else { return nil }
            beta = n
        } else { beta = nil }
        self.numbers = core
        self.tag = tag
    }
    static func < (lhs:Self,rhs:Self) -> Bool {
        if lhs.numbers != rhs.numbers { return lhs.numbers.lexicographicallyPrecedes(rhs.numbers) }
        guard let a = lhs.beta else { return false }
        guard let b = rhs.beta else { return true }
        return a < b
    }
    var label:String { String(tag.dropFirst()).replacingOccurrences(of:"-beta.",with:" Beta ") }
    var page:URL { URL(string:"https://github.com/ponickkhan/Shurongo/releases/tag/"+tag)! }
    static var installed:Self? {
        guard let version = Bundle.main.object(forInfoDictionaryKey:"ShurongoReleaseTag") as? String else { return nil }
        return Self(version)
    }

    static func newest(in data:Data,after current:Self) throws -> Self? {
        struct Release:Decodable {
            let tag_name:String
            let draft:Bool
            let prerelease:Bool
            let assets:[Asset]
            struct Asset:Decodable { let name:String; let state:String }
        }
        let entries = try JSONDecoder().decode([Release].self,from:data)
        return entries.compactMap { release -> Self? in
            guard !release.draft, let version = Self(release.tag_name),version > current,
                  release.prerelease == (version.beta != nil),
                  current.beta != nil || version.beta == nil else { return nil }
            let package = "Shurongo-"+version.tag.dropFirst()+"-macOS-universal.zip"
            guard release.assets.contains(where:{ $0.name == package && $0.state == "uploaded" }) else { return nil }
            return version
        }.max()
    }
}

private final class ReleaseRequest:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }

    static func fetch() async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 20
        let session = URLSession(configuration:config,delegate:ReleaseRequest(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:URL(string:"https://api.github.com/repos/ponickkhan/Shurongo/releases?per_page=100")!)
        request.setValue("application/vnd.github+json",forHTTPHeaderField:"Accept")
        request.setValue("Shurongo-macOS",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await session.data(for:request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

@MainActor final class UpdateCenter:ObservableObject {
    static let shared = UpdateCenter()
    private let defaults:UserDefaults
    private let fetch:() async throws -> Data
    let installed:ReleaseVersion?
    @Published private(set) var checking = false
    @Published private(set) var latest:ReleaseVersion?
    @Published private(set) var failed = false
    @Published private(set) var checked:Date?
    @Published private var skipped:String?
    @Published var automatic:Bool {
        didSet { defaults.set(automatic,forKey:"updates.automatic") }
    }

    init(defaults:UserDefaults = .standard,installed:ReleaseVersion? = .installed,
         fetch:@escaping () async throws -> Data = ReleaseRequest.fetch) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        automatic = defaults.object(forKey:"updates.automatic") as? Bool ?? true
        skipped = defaults.string(forKey:"updates.skip")
        if let installed,defaults.string(forKey:"updates.build") == installed.tag {
            checked = defaults.object(forKey:"updates.checked") as? Date
            if let tag = defaults.string(forKey:"updates.available"),let candidate = ReleaseVersion(tag),
               candidate > installed,installed.beta != nil || candidate.beta == nil { latest = candidate }
        }
    }
    var notice:ReleaseVersion? { latest?.tag == skipped ? nil : latest }
    func skip() {
        skipped = latest?.tag
        defaults.set(skipped,forKey:"updates.skip")
    }

    func check(manual:Bool = false,now:Date = Date()) async {
        guard !checking,let installed else { return }
        if !manual {
            guard automatic else { return }
            if defaults.string(forKey:"updates.attemptBuild") == installed.tag,
               let then = defaults.object(forKey:"updates.attempt") as? Date,
               (0..<86400).contains(now.timeIntervalSince(then)) { return }
        }
        checking = true
        failed = false
        defaults.set(now,forKey:"updates.attempt")
        defaults.set(installed.tag,forKey:"updates.attemptBuild")
        defer { checking = false }
        do {
            let data = try await fetch()
            latest = try ReleaseVersion.newest(in:data,after:installed)
            checked = now
            defaults.set(installed.tag,forKey:"updates.build")
            defaults.set(now,forKey:"updates.checked")
            defaults.set(latest?.tag,forKey:"updates.available")
        } catch { failed = true }
    }
}

// Only offer the handoff for this exact app bundle in the installed cask version.
enum BrewUpdate {
    static func linked(app:URL,version:ReleaseVersion,root:URL) -> Bool {
        let fm = FileManager.default
        let link = root.appendingPathComponent("Caskroom/shurongo/"+version.tag.dropFirst()+"/Shurongo.app")
        guard fm.isExecutableFile(atPath:root.appendingPathComponent("bin/brew").path),
              (try? fm.destinationOfSymbolicLink(atPath:link.path)) != nil else { return false }
        return link.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path
    }
    static var prefix:String? {
        guard let version = ReleaseVersion.installed else { return nil }
        return ["/opt/homebrew","/usr/local"].first {
            linked(app:Bundle.main.bundleURL,version:version,root:URL(fileURLWithPath:$0))
        }
    }
    static func command() throws -> URL {
        guard let prefix else { throw CocoaError(.fileNoSuchFile) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Shurongo-Update-"+UUID().uuidString+".command")
        // No release response, app path or user input is interpolated into this script.
        let script = """
        #!/bin/bash
        set -eu
        /bin/rm -f "$0"
        echo "Waiting for Shurongo to quit…"
        for ((i=0;i<60;i++)); do
          if ! kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; then
            cd "$HOME"
            \(prefix)/bin/brew update
            \(prefix)/bin/brew upgrade --cask ponickkhan/tap/shurongo
            echo "Homebrew finished. Reopen Shurongo from Applications."
            exit 0
          fi
          sleep 1
        done
        echo "Shurongo is still open. No upgrade was started."
        exit 1
        """
        try Data(script.utf8).write(to:file,options:.withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:file.path)
        return file
    }
}
