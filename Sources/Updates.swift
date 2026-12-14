import Foundation
import Combine

struct ReleaseVersion: Comparable {
    let tag:String
    private let numbers:[Int]
    let beta:Int?
    // Display metadata never participates in version identity or package selection.
    var notes:[String] = []
    var archiveBytes:Int64?
    static func == (lhs:Self,rhs:Self) -> Bool { lhs.tag == rhs.tag }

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
    var label:String {
        // Beta 9 understands only a single integer after "-beta.".
        if tag == "v0.1.1-beta.9" { return "0.1.1 Beta 9.1" }
        return String(tag.dropFirst()).replacingOccurrences(of:"-beta.",with:" Beta ")
    }
    var page:URL { URL(string:"https://github.com/ponickkhan/Shurongo/releases/tag/"+tag)! }
    static var installed:Self? {
        guard let version = Bundle.main.object(forInfoDictionaryKey:"ShurongoReleaseTag") as? String else { return nil }
        return Self(version)
    }

    static func highlights(_ body:String?) -> [String] {
        guard let body else { return [] }
        let lines = body.prefix(32000).split(whereSeparator:\.isNewline).map {
            $0.trimmingCharacters(in:.whitespaces)
        }
        let heading = lines.firstIndex {
            let title = $0.trimmingCharacters(in:CharacterSet(charactersIn:"# ")).lowercased()
            return ["what’s new","what's new","changes","changelog"].contains(title)
        }
        var items:[String] = []
        for line in lines.dropFirst(heading.map { $0+1 } ?? 0) {
            if line.hasPrefix("#") {
                if heading != nil || !items.isEmpty { break }
                continue
            }
            if line.hasPrefix("~~~") { break }
            if line.hasPrefix("```") { break }
            let text = ["- ","* ","• "].contains(String(line.prefix(2))) ? String(line.dropFirst(2)) : line
            // Render plain text, with no remote images or interactive links from GitHub.
            let clean = text.replacingOccurrences(of:#"!?\[([^\]]*)\]\([^)]*\)"#,with:"$1",options:.regularExpression)
                .replacingOccurrences(of:"**",with:"").replacingOccurrences(of:"`",with:"")
                .trimmingCharacters(in:.whitespaces)
            if clean.isEmpty { continue }
            items.append(clean.count > 380 ? String(clean.prefix(379))+"…" : clean)
            if items.count == 10 { break }
        }
        return items
    }

    static func newest(in data:Data,after current:Self) throws -> Self? {
        struct Release:Decodable {
            let tag_name:String
            let draft:Bool
            let prerelease:Bool
            let body:String?
            let assets:[Asset]
            struct Asset:Decodable { let name:String; let state:String; let size:Int64? }
        }
        let entries = try JSONDecoder().decode([Release].self,from:data)
        return entries.compactMap { release -> Self? in
            guard !release.draft, var version = Self(release.tag_name),version > current,
                  release.prerelease == (version.beta != nil),
                  current.beta != nil || version.beta == nil else { return nil }
            let package = "Shurongo-"+version.tag.dropFirst()+"-macOS-universal.zip"
            guard let zip = release.assets.first(where:{ $0.name == package && $0.state == "uploaded" }) else { return nil }
            version.notes = highlights(release.body)
            if let size = zip.size,size > 0 { version.archiveBytes = size }
            return version
        }.max()
    }
}

enum UpdateCheckError:Error {
    case rateLimited(Date?)
    case status(Int)
    case invalidFeed

    static func message(_ error:Error) -> String {
        if let issue = error as? Self {
            switch issue {
            case .rateLimited(let until):
                if let until,until > Date() {
                    return "GitHub has limited update checks. Try again after "+until.formatted(date:.omitted,time:.shortened)+"."
                }
                return "GitHub has temporarily limited update checks. Try again later."
            case .status(let code): return "GitHub returned HTTP \(code) for the release list. Try again later."
            case .invalidFeed: return "Shurongo couldn’t read GitHub’s release list. Check the releases page for new versions."
            }
        }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet: return "macOS reports that the network is offline. Reconnect and try again."
        case .cannotFindHost,.dnsLookupFailed: return "Couldn’t resolve api.github.com. Check whether your DNS or VPN allows GitHub."
        case .timedOut: return "GitHub took too long to respond. Try again in a moment."
        case .secureConnectionFailed,.serverCertificateHasBadDate,.serverCertificateUntrusted,
             .serverCertificateHasUnknownRoot,.serverCertificateNotYetValid:
            return "Couldn’t verify the secure connection to GitHub. Check your Mac’s date and network settings."
        default: return "Shurongo couldn’t reach GitHub’s release list. Try again or open the releases page."
        }
    }
}

final class ReleaseRequest:NSObject,URLSessionTaskDelegate {
    static let releases = URL(string:"https://github.com/ponickkhan/Shurongo/releases")!
    static let api = URL(string:"https://api.github.com/repos/ponickkhan/Shurongo/releases?per_page=100")!
    static let tap = URL(string:"https://raw.githubusercontent.com/ponickkhan/homebrew-tap/main/Casks/shurongo.rb")!
    typealias Fetch = (URL) async throws -> Data

    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) { completionHandler(nil) }

    static func validate(_ response:HTTPURLResponse,now:Date = Date()) throws {
        if response.statusCode == 200 { return }
        let delay = response.value(forHTTPHeaderField:"Retry-After").flatMap(TimeInterval.init)
        if response.statusCode == 429 || (response.statusCode == 403 &&
            (response.value(forHTTPHeaderField:"X-RateLimit-Remaining") == "0" || delay != nil)) {
            let reset = response.value(forHTTPHeaderField:"X-RateLimit-Reset").flatMap(TimeInterval.init)
            throw UpdateCheckError.rateLimited(delay.map { now.addingTimeInterval($0) } ?? reset.map { Date(timeIntervalSince1970:$0) })
        }
        throw UpdateCheckError.status(response.statusCode)
    }

    static func fetch(_ url:URL) async throws -> Data {
        guard url == api || url == tap else { throw URLError(.unsupportedURL) }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        config.timeoutIntervalForResource = 12
        let session = URLSession(configuration:config,delegate:ReleaseRequest(),delegateQueue:nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:url)
        request.setValue(url == api ? "application/vnd.github+json" : "text/plain",forHTTPHeaderField:"Accept")
        request.setValue("Shurongo-macOS",forHTTPHeaderField:"User-Agent")
        let (data,response) = try await session.data(for:request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        try validate(http)
        return data
    }

    // Read only a version from the published cask. Never execute Ruby or follow URLs from it.
    // A stale tap cannot establish that the app is up to date.
    static func newerCask(_ data:Data,after current:ReleaseVersion) -> ReleaseVersion? {
        guard data.count <= 32768,let source = String(data:data,encoding:.utf8) else { return nil }
        let lines = source.split(whereSeparator:\.isNewline).map { $0.trimmingCharacters(in:.whitespaces) }
        let versions = lines.filter { $0.hasPrefix("version ") }
        guard lines.first == "cask \"shurongo\" do",versions.count == 1,let line = versions.first,
              line.hasPrefix("version \""),line.hasSuffix("\""),
              let version = ReleaseVersion("v"+line.dropFirst(9).dropLast()),version > current,
              current.beta != nil || version.beta == nil else { return nil }
        return version
    }

    static func latest(after current:ReleaseVersion,fetch:Fetch) async throws -> ReleaseVersion? {
        do {
            let data = try await fetch(api)
            do { return try ReleaseVersion.newest(in:data,after:current) }
            catch { throw UpdateCheckError.invalidFeed }
        } catch {
            let code = (error as? URLError)?.code
            if error is CancellationError || code == .cancelled || code == .notConnectedToInternet { throw error }
            try Task.checkCancellation()
            if let data = try? await fetch(tap),let version = newerCask(data,after:current) { return version }
            throw error
        }
    }
}

@MainActor final class UpdateCenter:ObservableObject {
    static let shared = UpdateCenter()
    private let defaults:UserDefaults
    private let fetch:ReleaseRequest.Fetch
    let installed:ReleaseVersion?
    @Published private(set) var checking = false
    @Published private(set) var latest:ReleaseVersion?
    @Published private(set) var failure:String?
    var failed:Bool { failure != nil }
    @Published private(set) var checked:Date?
    @Published private(set) var retryAt:Date?
    private var failures = 0
    static let day:TimeInterval = 24*60*60
    @Published private var skipped:String?
    @Published var automatic:Bool {
        didSet { defaults.set(automatic,forKey:"updates.automatic") }
    }

    init(defaults:UserDefaults = .standard,installed:ReleaseVersion? = .installed,
         fetch:@escaping ReleaseRequest.Fetch = ReleaseRequest.fetch) {
        self.defaults = defaults
        self.installed = installed
        self.fetch = fetch
        automatic = defaults.object(forKey:"updates.automatic") as? Bool ?? true
        skipped = defaults.string(forKey:"updates.skip")
        if let installed,defaults.string(forKey:"updates.retryBuild") == installed.tag {
            retryAt = defaults.object(forKey:"updates.retryAt") as? Date
            failures = defaults.integer(forKey:"updates.failures")
            if retryAt != nil { failure = "The last check didn’t finish. Try again to check for a new release." }
        }
        if let installed,defaults.string(forKey:"updates.build") == installed.tag {
            checked = defaults.object(forKey:"updates.checked") as? Date
            if let tag = defaults.string(forKey:"updates.available"),var candidate = ReleaseVersion(tag),
               candidate > installed,installed.beta != nil || candidate.beta == nil {
                candidate.notes = defaults.stringArray(forKey:"updates.notes") ?? []
                candidate.archiveBytes = (defaults.object(forKey:"updates.bytes") as? NSNumber)?.int64Value
                latest = candidate
            }
        }
    }
    var notice:ReleaseVersion? { latest?.tag == skipped ? nil : latest }
    // All workspace windows share one prompt, including after a relaunch.
    func claimPrompt(now:Date = Date()) -> Bool {
        guard automatic,!checking,!failed,retryAt == nil,let version = notice else { return false }
        if defaults.string(forKey:"updates.presented") == version.tag {
            guard let due = defaults.object(forKey:"updates.reminder") as? Date,now >= due else { return false }
        }
        presented(version)
        return true
    }
    func presented(_ version:ReleaseVersion) {
        defaults.set(version.tag,forKey:"updates.presented")
        defaults.removeObject(forKey:"updates.reminder")
    }
    func remind(now:Date = Date()) {
        guard let version = latest else { return }
        presented(version)
        defaults.set(now.addingTimeInterval(Self.day),forKey:"updates.reminder")
    }
    func skip() {
        defaults.removeObject(forKey:"updates.reminder")
        skipped = latest?.tag
        defaults.set(skipped,forKey:"updates.skip")
    }

    func check(manual:Bool = false,now:Date = Date()) async {
        guard !checking,let installed else { return }
        if !manual {
            guard automatic else { return }
            if let retryAt {
                if now < retryAt { return }
            } else if let checked,(0..<Self.day).contains(now.timeIntervalSince(checked)) { return }
        }
        checking = true
        failure = nil
        defer { checking = false }
        do {
            var found = try await ReleaseRequest.latest(after:installed,fetch:fetch)
            if let cached = latest,found == cached,found?.notes.isEmpty == true {
                found?.notes = cached.notes
                if found?.archiveBytes == nil { found?.archiveBytes = cached.archiveBytes }
            }
            latest = found
            failures = 0
            retryAt = nil
            for key in ["updates.retryBuild","updates.retryAt","updates.failures"] { defaults.removeObject(forKey:key) }
            defaults.set(latest?.notes,forKey:"updates.notes")
            defaults.set(latest?.archiveBytes,forKey:"updates.bytes")
            checked = now
            defaults.set(installed.tag,forKey:"updates.build")
            defaults.set(now,forKey:"updates.checked")
            defaults.set(latest?.tag,forKey:"updates.available")
        } catch {
            failure = UpdateCheckError.message(error)
            let delays: [TimeInterval] = [300,900,3600]
            let index = max(0,min(failures,delays.count-1))
            failures = index+1
            var next = now.addingTimeInterval(delays[index])
            if case UpdateCheckError.rateLimited(let reset) = error,let reset,reset > next {
                next = reset
            }
            retryAt = next
            defaults.set(installed.tag,forKey:"updates.retryBuild")
            defaults.set(failures,forKey:"updates.failures")
            defaults.set(next,forKey:"updates.retryAt")
        }
    }
}

// Only offer a cask upgrade for this exact app bundle in the installed cask version.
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
}
