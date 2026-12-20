import Foundation

extension Snippet {
    static let storageKey = "snippets.v1"
    static func library(_ data: Data) -> [Snippet]? {
        if data.isEmpty { return [] }
        guard let items = try? JSONDecoder().decode([Snippet].self,from:data),
              Set(items.map(\.id)).count == items.count else { return nil }
        return items
    }
}

// A placeholder represents one argument. No interpolation inside shell strings,
// evaluation, recursive substitution or environment lookup.
struct SnippetTemplate {
    struct Field: Equatable, Identifiable {
        var id: String { name }
        let name: String
        let number: Bool
        let automatic: Bool
    }
    private enum Piece {
        case literal(String), argument(Field)
    }
    private var pieces: [Piece] = []
    private(set) var fields: [Field] = []
    var inputs: [Field] { fields.filter { !$0.automatic } }

    init(_ snippet: Snippet) throws {
        let command = snippet.command
        guard Snippet.allowed(command), command.utf8.count <= 4096 else {
            throw Failure("Use one line of up to 4,096 bytes without control characters.")
        }
        guard snippet.usesVariables == true else { pieces = [.literal(command)]; return }
        // Keep original spacing. Static quoted arguments are okay, but never
        // interpolate inside a quoted expression or a command substitution.
        var first = true
        var quote: Unicode.Scalar?
        for word in command.components(separatedBy:" ") {
            if !pieces.isEmpty { pieces.append(.literal(" ")) }
            if word.contains("{{") || word.contains("}}") {
                guard quote == nil, !first, word.hasPrefix("{{"), word.hasSuffix("}}") else {
                    throw Failure("Put each variable after a command, separated by spaces and without quotes.")
                }
                let token = String(word.dropFirst(2).dropLast(2))
                let automatic = ["@host","@project","@environment"].contains(token)
                let number = token.hasSuffix(":number")
                let name = number ? String(token.dropLast(7)) : token
                guard automatic || name.range(of:"^[A-Za-z_][A-Za-z0-9_]{0,31}$",options:.regularExpression) != nil else {
                    throw Failure("Use {{name}}, {{count:number}}, {{@host}}, {{@project}} or {{@environment}}.")
                }
                let field = Field(name:name,number:number,automatic:automatic)
                if let old = fields.first(where:{ $0.name == name }) {
                    guard old == field else { throw Failure("Use the same type each time you reference \(name).") }
                } else {
                    guard fields.count < 16 else { throw Failure("Use up to 16 different variables.") }
                    fields.append(field)
                }
                pieces.append(.argument(field))
            } else {
                for c in word.unicodeScalars {
                    if c == quote { quote = nil; continue }
                    if quote == "'" { continue }
                    if c == "\\" || c == "\u{0060}" || c == "(" || c == ")" ||
                       (quote == nil && ";|&<>#".unicodeScalars.contains(c)) {
                        throw Failure("Use one simple command with variables. Save complex shell expressions as literal snippets.")
                    }
                    if quote == nil && (c == "'" || c == "\"") { quote = c }
                }
                if !word.isEmpty { first = false }
                pieces.append(.literal(word))
            }
        }
        guard quote == nil else { throw Failure("Close the quoted argument.") }
        guard !fields.isEmpty else { throw Failure("Add a variable such as {{service}} or turn off variables.") }
    }

    func render(_ values: [String:String], context: [String:String]) throws -> String {
        var result = ""
        for piece in pieces {
            switch piece {
            case .literal(let text): result += text
            case .argument(let field):
                let key = field.name
                guard let value = (field.automatic ? context : values)[key], Snippet.allowed(value) else {
                    throw Failure(field.automatic ? "This terminal has no value for \(key)." : "Enter a single-line value for \(key).")
                }
                guard value.utf8.count <= 1024 else { throw Failure("Shorten \(key) to 1,024 bytes.") }
                if field.number {
                    guard value.utf8.allSatisfy({ (48...57).contains($0) }) else { throw Failure("Use digits only for \(key).") }
                    result += value
                } else {
                    // Quote a POSIX shell word, including literal apostrophes.
                    result += "'"
                    for scalar in value.unicodeScalars {
                        if scalar == "'" { result += "'\\''" }
                        else { result.unicodeScalars.append(scalar) }
                    }
                    result += "'"
                }
            }
            guard result.utf8.count <= 4096 else { throw Failure("Shorten the command to 4,096 bytes.") }
        }
        return result
    }
}

struct PaletteSearch {
    private let query: String
    private let words: [String]

    init(_ input:String) {
        words = input.split(whereSeparator:\.isWhitespace).map { $0.lowercased() }
        query = words.joined(separator:" ")
    }

    // Lower scores come first. Keep the existing order for empty searches and ties.
    func rank(_ title:String, detail:String, keywords:String, project:Bool) -> Int? {
        guard !words.isEmpty else { return 0 }
        let name = title.lowercased()
        let text = name + " " + detail.lowercased() + " " + keywords.lowercased()
        guard words.allSatisfy({ text.contains($0) }) else { return nil }
        let score = name == query ? 0 : name.hasPrefix(query) ? 2 : words.allSatisfy({ name.contains($0) }) ? 4 : 6
        return score + (project ? 0 : 1)
    }
}

// An SSH reconnect creates a new Session, even when the display name, host
// and project slot stay the same. Never resolve an insertion by name or slot.
struct SnippetTarget: Equatable, Identifiable {
    let id: UUID
    let workspace: UUID
    let project: UUID?
    let projectName: String
    let label: String
    let endpoint: String
    let environment: SessionEnvironment?
    let host: String?
    var context: [String:String] {
        var values = [String:String]()
        if project != nil { values["@project"] = projectName }
        values["@host"] = host
        values["@environment"] = environment?.rawValue
        return values
    }

    @MainActor static func live(_ session:Session, in tabs:Tabs) -> Self? {
        guard tabs.isForeground, session.owner === tabs, session.dormant == nil,
              session.started, session.phase == .connected,
              tabs.sessions.contains(where:{ $0 === session }) else { return nil }
        return Self(id:session.id,workspace:tabs.workspaceID,project:tabs.projectID,
                    projectName:tabs.workspaceTitle,label:tabs.search.label(session.id),
                    endpoint:session.host?.projectAddress ?? session.directory,
                    environment:session.host == nil ? .local : session.host?.environment,
                    host:session.host?.hostname)
    }

    @MainActor func resolve(in tabs:Tabs) -> Session? {
        guard let session = tabs.sessions.first(where:{ $0.id == id }),
              Self.live(session,in:tabs) == self else { return nil }
        return session
    }
}
