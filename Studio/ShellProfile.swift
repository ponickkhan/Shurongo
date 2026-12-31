import Foundation

// Local user preferences only. A repository cannot provide a launch command.
enum ShellProfile: String, CaseIterable, Identifiable {
    case zsh, bash, sh, brewZsh, brewBash, fish, personal
    static let key="studio.defaultShell"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .personal,.brewZsh: return "zsh"
        case .brewBash: return "bash"
        default: return rawValue
        }
    }
    var badge:String {
        switch self {
        case .bash,.brewBash:return "dollarsign"
        case .fish:return "fish.fill"
        case .sh:return "chevron.right"
        default:return "terminal"
        }
    }
    var label: String {
        switch self {
        case .personal: return "My Zsh (login)"
        case .brewZsh,.brewBash: return name+" (Homebrew)"
        default: return name
        }
    }
    var executable: String? {
        let paths: [String]
        switch self {
        case .brewZsh,.brewBash,.fish:
            paths=["/opt/homebrew/bin/","/usr/local/bin/"].map{$0+name}
        default: paths=["/bin/"+name]
        }
        return paths.first { FileManager.default.isExecutableFile(atPath:$0) }
    }
    var arguments:[String] {
        switch self {
        case .personal: return ["-l","-i"]
        case .zsh,.brewZsh: return ["-f","-i"]
        case .bash,.brewBash: return ["--noprofile","--norc","-i"]
        case .fish: return ["--no-config","--private","--interactive"]
        case .sh: return ["-i"]
        }
    }
    static var available:[Self] {allCases.filter{$0.executable != nil}}
    static func resolve(_ value:String?) -> Self {
        guard let value,let profile=Self(rawValue:value),profile.executable != nil else{return .zsh}
        return profile
    }
    static var preferred:Self {
        // Never enable personal startup scripts across unrelated repositories.
        let profile=resolve(UserDefaults.standard.string(forKey:key))
        return profile == .personal ? .zsh : profile
    }
    static func projectKey(_ root:URL)->String {
        key+"."+root.lastPathComponent
    }
    static func preferred(in root:URL)->Self {
        guard let value=UserDefaults.standard.string(forKey:projectKey(root)) else{return preferred}
        return resolve(value)
    }
}
