import Foundation

struct SessionKeys: Equatable {
    var access = ""
    var secret = ""
    var token = ""

    // Read only literal assignments. Never evaluate shell syntax or accept arbitrary environment names.
    static func parse(_ input:String) throws -> (SessionKeys,String) {
        var result = SessionKeys(), region = ""
        let invalid = Failure("Paste literal AWS export lines for the access key, secret, optional token and region.")
        for raw in input.split(whereSeparator: { $0.isNewline }) {
            var line = raw.trimmingCharacters(in:.whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.hasPrefix("export ") { line = String(line.dropFirst(7)).trimmingCharacters(in:.whitespaces) }
            let pair = line.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
            guard pair.count == 2 else { throw invalid }
            var value = String(pair[1])
            if let quote = value.first, quote == "'" || quote == "\"" {
                guard value.count >= 2, value.last == quote else { throw invalid }
                value = String(value.dropFirst().dropLast())
            }
            guard value.range(of:#"^[A-Za-z0-9+/=._-]+\z"#, options:.regularExpression) != nil else { throw invalid }
            switch pair[0] {
            case "AWS_ACCESS_KEY_ID": result.access = value
            case "AWS_SECRET_ACCESS_KEY": result.secret = value
            case "AWS_SESSION_TOKEN": result.token = value
            case "AWS_DEFAULT_REGION","AWS_REGION": region = value
            default: throw invalid
            }
        }
        try result.validate()
        return (result,region)
    }
    func validate() throws {
        guard !access.isEmpty, !secret.isEmpty else { throw Failure("Enter both the access key ID and secret access key.") }
        if access.hasPrefix("ASIA") && token.isEmpty { throw Failure("Temporary keys need a session token.") }
    }

}

extension Location {
    static func s3(_ raw:String, profile:String = "", region:String = "", credentials:SessionKeys? = nil) throws -> Location {
        var text = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        var profile = profile, region = region
        let invalid = Failure("Enter an S3 folder URL or aws s3 ls command with optional --profile and --region.")
        if text.hasPrefix("aws ") {
            var words = Array(text.split(whereSeparator: { $0.isWhitespace }).map(String.init).dropFirst())
            var positional = [String]()
            while !words.isEmpty {
                let word = words.removeFirst()
                if word == "--profile" || word == "--region" {
                    guard let next = words.first, !next.hasPrefix("-") else { throw invalid }
                    if word == "--profile" { profile = next } else { region = next }
                    words.removeFirst()
                } else { positional.append(word) }
            }
            guard positional.count == 3, positional.prefix(2).elementsEqual(["s3","ls"]) else { throw invalid }
            text = positional[2]
            if let q = text.first, (q == "'" || q == "\""), text.last == q { text = String(text.dropFirst().dropLast()) }
            guard text.hasPrefix("s3://") else { throw invalid }
        }
        if text.hasPrefix("s3://") { text = String(text.dropFirst(5)) }
        let parts = text.split(separator:"/",maxSplits:1,omittingEmptySubsequences:false)
        let bucket = String(parts.first ?? "")
        guard text.isEmpty || bucket.range(of:#"^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]\z"#,options:.regularExpression) != nil,
              !bucket.contains(".."), text.rangeOfCharacter(from:.controlCharacters) == nil,
              region.isEmpty || region.range(of:#"^[a-z][a-z0-9-]*-[0-9]+\z"#,options:.regularExpression) != nil,
              !profile.hasPrefix("-"), !profile.contains("://"), profile.rangeOfCharacter(from:.controlCharacters) == nil else { throw invalid }
        if let credentials {
            try credentials.validate()
            guard profile.isEmpty else { throw Failure("Choose a profile or session keys, not both.") }
        }
        var prefix = parts.count > 1 ? String(parts[1]) : ""
        if !prefix.isEmpty && !prefix.hasSuffix("/") { prefix += "/" }
        return Location(provider:.s3,account:profile,path:prefix,bucket:bucket,region:region,credentials:credentials)
    }

    static func profiles() -> [String] {
        AWSProfiles.local(ProcessInfo.processInfo.environment).values.keys.sorted()
    }
}
