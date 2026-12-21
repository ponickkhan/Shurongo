import Foundation
import Combine

// Local export and optional standalone receiver format. Keep the app's models and free-form values out.
struct UsageReport: Codable, Equatable {
    var version = 1
    var receipt = UUID()
    var joined: Int
    var connected = false
    var triedAgents = false
    var agentResult = false
    var day7 = false
    var day30 = false
    var week7 = false
    var week30 = false

    enum Event { case foreground, sshAuthenticated, agentSubmitted, agentCompleted }

    static func utcDay(_ date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / 86400))
    }

    mutating func observe(_ event: Event, on date: Date) {
        let age = Self.utcDay(date) - joined
        guard age >= 0 else { return }
        switch event {
        case .sshAuthenticated: connected = true
        case .agentSubmitted: triedAgents = true
        case .agentCompleted: if triedAgents { agentResult = true }
        case .foreground:
            if age == 7 { day7 = true }
            if age == 30 { day30 = true }
            if (7...13).contains(age) { week7 = true }
            if (30...36).contains(age) { week30 = true }
        }
    }

    func data() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }
}

private final class NoUsageRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor final class Usage: ObservableObject {
    static let shared = Usage(defaults: .standard, endpoint: Bundle.main.object(forInfoDictionaryKey: "ShurongoUsageURL") as? String, firebase: FirebaseUsage.bundled)
    private static let key = "usage.consent.v1"
    private struct Consent: Codable {
        var report: UsageReport
        let destination: URL?
        var delivered = false
    }
    private let defaults: UserDefaults
    private let upload: (URL, Data) async throws -> Bool
    let endpoint: URL?
    private let firebase: FirebaseUsage?
    var usesFirebase: Bool { firebase != nil }
    var preview: String {
        guard let report else { return "" }
        if automatic && usesFirebase {
            let data = try? JSONSerialization.data(withJSONObject:FirebaseUsage.fields(report), options:[.prettyPrinted,.sortedKeys])
            return data.map { String(decoding:$0,as:UTF8.self) } ?? ""
        }
        return (try? String(decoding:report.data(),as:UTF8.self)) ?? ""
    }
    @Published private var consent: Consent?
    @Published private(set) var status = ""
    private var task: Task<Void,Never>?
    private var generation = UUID()
    private var retryAfter = Date.distantPast
    var report: UsageReport? { consent?.report }
    var automatic: Bool { consent?.destination != nil && consent?.destination == endpoint }
    var delivered: Bool { consent?.delivered == true }

    init(defaults: UserDefaults, endpoint: String?, firebase: FirebaseUsage? = nil,
         upload: @escaping (URL, Data) async throws -> Bool = Usage.post) {
        self.defaults = defaults
        self.upload = upload
        self.firebase = firebase
        if let firebase {
            self.endpoint = firebase.destination
        } else if let endpoint, let url = URL(string:endpoint), url.scheme == "https",
           url.host?.isEmpty == false, url.user == nil, url.password == nil, url.query == nil,
           url.fragment == nil, url.path == "/v1/usage" {
            self.endpoint = url
        } else { self.endpoint = nil }
        if let data = defaults.data(forKey: Self.key),
           let stored = try? JSONDecoder().decode(Consent.self,from:data), stored.report.version == 1 {
            consent = stored
        }
    }

    func begin(share: Bool, now: Date = Date()) {
        guard consent == nil, !share || endpoint != nil else { return }
        persist(Consent(report: UsageReport(joined: UsageReport.utcDay(now)), destination: share ? endpoint : nil))
        flush()
    }

    func stop() {
        generation = UUID()
        task?.cancel()
        task = nil
        var cleanup = ""
        if let snapshot = report, automatic, let firebase {
            do { try firebase.forget(snapshot.receipt) }
            catch { cleanup = "Reporting stopped. Remove the anonymous pilot item from Keychain Access." }
        }
        consent = nil
        retryAfter = .distantPast
        defaults.removeObject(forKey: Self.key)
        status = cleanup
    }

    func observe(_ event: UsageReport.Event, now: Date = Date()) {
        guard var updated = consent else { return }
        updated.report.observe(event,on:now)
        if updated.report != report {
            updated.delivered = false
            persist(updated)
        }
        flush()
    }

    private func persist(_ updated: Consent) {
        guard let bytes = try? JSONEncoder().encode(updated) else { return }
        defaults.set(bytes,forKey:Self.key)
        consent = updated
    }

    func flush(manual: Bool = false) {
        guard automatic, let url = endpoint, let snapshot = report, !delivered, task == nil,
              manual || Date() >= retryAfter, let payload = try? snapshot.data() else { return }
        let current = generation
        status = "Sending…"
        task = Task { [weak self, upload, firebase] in
            guard !Task.isCancelled else { return }
            let ok: Bool
            if let firebase { ok = (try? await firebase.submit(snapshot)) == true }
            else { ok = (try? await upload(url,payload)) == true }
            guard let self, self.generation == current, !Task.isCancelled, var updated = self.consent else { return }
            self.task = nil
            guard ok else {
                self.status = "Offline or unavailable. Your report is saved on this Mac."
                self.retryAfter = Date().addingTimeInterval(300)
                return
            }
            self.status = ""
            self.retryAfter = .distantPast
            if updated.report == snapshot {
                updated.delivered = true
                self.persist(updated)
            } else { self.flush() }
        }
    }

    nonisolated static func privateSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration:config, delegate:NoUsageRedirects(), delegateQueue:nil)
    }

    nonisolated private static func post(_ url: URL, _ payload: Data) async throws -> Bool {
        let session = privateSession()
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url:url, timeoutInterval:12)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField:"Content-Type")
        request.setValue("Shurongo-Usage/1", forHTTPHeaderField:"User-Agent")
        let (_, response) = try await session.data(for:request)
        return (response as? HTTPURLResponse)?.statusCode == 204
    }
}
