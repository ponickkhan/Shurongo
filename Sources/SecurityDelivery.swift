#if OLONGHON_WORKSPACE
import Foundation

enum SecurityChannel:String,CaseIterable,Codable {
    case telegram="Telegram", ntfy="ntfy", webhook="Webhook"
    var symbol:String {
        switch self {
        case .telegram: "paperplane"
        case .ntfy: "bell"
        case .webhook: "link"
        }
    }
}

enum AlertFilter:String,CaseIterable,Codable {
    case failedSSH, rootSSH, privilegedAccount, passwordFile, accounts, keys, coverage, cpu, memory, disk, network

    init(_ event:SecurityEvent) {
        switch event {
        case .finding(.failures): self = .failedSSH
        case .finding(.root): self = .rootSSH
        case .finding(.extra): self = .privilegedAccount
        case .finding(.shadow): self = .passwordFile
        case .finding(.accounts): self = .accounts
        case .finding(.keys): self = .keys
        case .unavailable,.failed,.connectionChanged,.metricsMissing: self = .coverage
        case .threshold(let kind,_,_),.recovered(let kind):
            switch kind {
            case .cpu: self = .cpu
            case .memory: self = .memory
            case .disk: self = .disk
            case .network: self = .network
            }
        }
    }
    var title:String {
        switch self {
        case .failedSSH: "Repeated SSH failures"
        case .rootSSH: "Root SSH sign-ins"
        case .privilegedAccount: "Extra root accounts"
        case .passwordFile: "Password file permissions"
        case .accounts: "Local account changes"
        case .keys: "SSH key changes"
        case .coverage: "Lost coverage or failed checks"
        case .cpu: "CPU alerts and recovery"
        case .memory: "RAM alerts and recovery"
        case .disk: "Root disk alerts and recovery"
        case .network: "Network alerts and recovery"
        }
    }
}

struct ChannelKey:Hashable,Codable {
    let project:UUID
    let channel:SecurityChannel
    var account:String { project.uuidString+"."+channel.rawValue }
}

struct SecurityDestination:Codable,Equatable {
    let key:ChannelKey
    var endpoint=""
    var recipient=""
    var token=""
    var label=""
    var filters=Set(AlertFilter.allCases)
    init(_ key:ChannelKey) {
        self.key=key
        if key.channel == .ntfy { endpoint="https://ntfy.sh" }
    }
    var validation:String? {
        if label.count>48 || label.rangeOfCharacter(from:.controlCharacters) != nil {
            return "Use a single line of up to 48 characters for the alert label."
        }
        if filters.isEmpty { return "Choose at least one alert." }
        if token.utf8.count>2048 || !token.utf8.allSatisfy({ (33...126).contains($0) }) {
            return "Check the token for spaces or invalid characters."
        }
        switch key.channel {
        case .telegram:
            guard token.wholeMatch(of:#/[0-9]+:[A-Za-z0-9_-]+/#) != nil else { return "Enter the bot token from BotFather." }
            guard recipient.wholeMatch(of:#/-?[0-9]+|@[A-Za-z0-9_]+/#) != nil,recipient.count<=64 else {
                return "Enter a numeric chat ID or a channel name starting with @."
            }
        case .ntfy,.webhook:
            guard endpoint.utf8.count<=4096,let url=URL(string:endpoint,encodingInvalidCharacters:false),
                  url.scheme?.lowercased()=="https",let host=url.host,!host.isEmpty,
                  url.user==nil,url.password==nil,url.fragment==nil,
                  url.port.map({(1...65535).contains($0)}) ?? true else {
                return "Enter a complete HTTPS address without a login or fragment."
            }
            if key.channel == .ntfy {
                guard (url.path.isEmpty || url.path=="/"),url.query==nil else { return "Enter only the server address. Put the topic in its own field." }
                guard recipient.wholeMatch(of:#/[A-Za-z0-9_-]{1,64}/#) != nil else {
                    return "Use 1–64 letters, numbers, hyphens or underscores for the topic."
                }
            }
        }
        return nil
    }

    // Only fixed rule names and the user's optional alert label leave the Mac.
    // An empty input is reserved for the explicit Send test button.
    func request(events:[SecurityEvent],test:Bool=false,deliveryID:UUID?=nil,occurred:Date = .now)throws ->URLRequest? {
        guard validation==nil else { throw DeliveryFailure.invalid }
        let selected=events.filter { filters.contains(AlertFilter($0)) }
        guard test || !selected.isEmpty else { return nil }
        let title=label.isEmpty ? "Shurongo Security" : "Shurongo Security · "+label
        let message=test ? "Test notification. No server action was taken." : selected.map(\.label).joined(separator:"\n")
        let fields:[String:Any]
        let address:String
        switch key.channel {
        case .telegram:
            address="https://api.telegram.org/bot"+token+"/sendMessage"
            fields=["chat_id":recipient,"text":title+"\n"+message,"link_preview_options":["is_disabled":true]]
        case .ntfy:
            address=endpoint
            fields=["topic":recipient,"title":title,"message":message]
        case .webhook:
            address=endpoint
            fields=["type":test ? "security.test":"security.alert","title":title,"message":message,
                    "alerts":selected.map { AlertFilter($0).rawValue },"time":ISO8601DateFormatter().string(from:occurred)]
        }
        guard let url=URL(string:address,encodingInvalidCharacters:false) else { throw DeliveryFailure.invalid }
        var request=URLRequest(url:url,cachePolicy:.reloadIgnoringLocalCacheData,timeoutInterval:10)
        request.httpMethod="POST"
        if key.channel == .webhook,let deliveryID { request.setValue(deliveryID.uuidString,forHTTPHeaderField:"Idempotency-Key") }
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if key.channel != .telegram && !token.isEmpty {
            request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization")
        }
        request.httpBody=try JSONSerialization.data(withJSONObject:fields)
        return request
    }
}

enum DeliveryFailure:Error {
    case invalid, credentials, connection, rejected(Int), rateLimited(Int), unexpected
    var message:String {
        switch self {
        case .invalid: "Check the destination and alert selection."
        case .credentials: "Couldn’t access this destination in Keychain. Unlock your Mac and try again."
        case .connection: "Couldn’t confirm delivery. Check the connection and destination."
        case .rejected(503): "The destination is temporarily unavailable (HTTP 503)."
        case .rejected(let code): "Destination returned HTTP \(code). Check its address and access."
        case .rateLimited: "Destination rate limited the request."
        case .unexpected: "The provider did not confirm delivery. Check the destination."
        }
    }
}

private final class DirectPost:NSObject,URLSessionTaskDelegate {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,
                    newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void) {
        completionHandler(nil)
    }
}

enum SecurityDelivery {
    static func send(_ request:URLRequest,to channel:SecurityChannel) async throws {
        let config=URLSessionConfiguration.ephemeral
        config.httpCookieStorage=nil
        config.urlCredentialStorage=nil
        config.urlCache=nil
        config.timeoutIntervalForResource=15
        let client=URLSession(configuration:config,delegate:DirectPost(),delegateQueue:nil)
        defer { client.invalidateAndCancel() }
        let (bytes,response)=try await client.bytes(for:request)
        guard let http=response as? HTTPURLResponse else { throw DeliveryFailure.unexpected }
        if [429,503].contains(http.statusCode),let value=http.value(forHTTPHeaderField:"Retry-After"),let seconds=Int(value),seconds>=0 {
            throw DeliveryFailure.rateLimited(seconds)
        }
        guard (200...299).contains(http.statusCode) else { throw DeliveryFailure.rejected(http.statusCode) }
        if channel == .webhook { return }
        var data=Data()
        for try await byte in bytes {
            guard data.count<65536 else { throw DeliveryFailure.unexpected }
            data.append(byte)
        }
        guard let object=try? JSONSerialization.jsonObject(with:data) as? [String:Any] else { throw DeliveryFailure.unexpected }
        if channel == .telegram {
            guard object["ok"] as? Bool == true,let result=object["result"] as? [String:Any],
                  result["message_id"] as? Int != nil else { throw DeliveryFailure.unexpected }
        } else {
            guard object["event"] as? String=="message",let id=object["id"] as? String,!id.isEmpty,
                  let body=request.httpBody,let sent=try? JSONSerialization.jsonObject(with:body) as? [String:Any],
                  let topic=sent["topic"] as? String,object["topic"] as? String==topic else { throw DeliveryFailure.unexpected }
        }
    }
}
#endif
