import AppKit
import SwiftUI

/// All ranges use UTF-16 so AppKit can paint them without editing the document.
enum SourceSyntax {
    enum Tone:String,CaseIterable {
        case comment, keyword, string, number, type, function, property, variable, constant, operation, punctuation, delimiter
        var color:Color { tint(SyntaxPreferences.shared.style, palette:.current) }
        func tint(_ style: SyntaxStyle, palette: StudioPalette) -> Color {
            let rgb: Int
            switch self {
            case .comment: rgb = palette.light ? 0x5A6779 : 0x90A1B7
            case .punctuation: rgb = palette.light ? 0x48596D : 0xADBED3
            default: rgb = style.theme.rgb(self, light:palette.light)
            }
            // Blend toward the foreground so low emphasis stays readable.
            let amount = style.emphasis
            func component(_ shift: Int) -> Double {
                let a = Double((palette.text >> shift) & 255)
                let b = Double((rgb >> shift) & 255)
                return (a + (b - a) * amount) / 255
            }
            return Color(.sRGB,red:component(16),green:component(8),blue:component(0))
        }
    }
    struct Token:Equatable { let range:NSRange; let tone:Tone }
    static func language(_ path:String)->String {
        let name=(path as NSString).lastPathComponent.lowercased()
        if name=="makefile" || name=="dockerfile"{return "sh"}
        return (name as NSString).pathExtension
    }
    static let keywords=Set("import from in if elif else for of def class lambda async await var let is as try catch except throw throws while break continue return guard with public private struct static const function export default interface type case switch enum package new this self go fn mut use match do then fi done echo git npm pip print select where order by count join into values update insert create table limit and or not end begin func pass yield finally assert global nonlocal del raise extends implements protected internal final override protocol extension init defer get set weak unowned guard some any struct typedef namespace using template sizeof void auto const static synchronized abstract record include module pub trait impl mod require echo readonly typealias guard foreach echo super unless rescue elsif require_relative delete alter drop group distinct having union left right outer inner on asc desc returning primary key foreign references int bool float double char string boolean".split(separator:" ").map(String.init))
    static let literals:Set<String>=["true","false","none","null","nil","undefined","nan"]
    // Token alternatives are ordered. Strings consume their own comment delimiters.
    private static let patterns:[String:NSRegularExpression]={
        let hash = #"#.*"#
        let slash = #"//.*|/\*[\s\S]*?(?:\*/|\z)"#
        let triple = #"\"\"\"[\s\S]*?(?:\"\"\"|\z)|'''[\s\S]*?(?:'''|\z)"#
        let backtick = #"`(?:\\[\s\S]|[^`\\])*(?:`|\z)"#
        let base = #""(?:\\.|[^"\\\r\n])*(?:"|$)|'(?:\\.|[^'\\\r\n])*(?:'|$)|\b(?:0[xX][0-9a-fA-F_]+|\d[\d_]*(?:\.\d+)?(?:[eE][+-]?\d+)?)\b|[a-zA-Z_][a-zA-Z_0-9]*"#
        let rules:[(String,[String])] = [
            ("py python",[triple,hash]),
            ("swift kt kotlin java dart",[triple,slash]),
            ("js jsx javascript mjs cjs ts tsx typescript go vue svelte",[backtick,slash]),
            ("php phtml",[slash,hash]),("sql",[#"--.*|/\*[\s\S]*?(?:\*/|\z)"#,backtick]),
            ("json",[]),("ini conf",[";.*",hash]),
            ("shell console bash sh zsh rb ruby yaml yml toml ex exs graphql",[hash]),
            ("lua",["--.*"]),("html htm xml",["<!--[\\s\\S]*?(?:-->|\\z)"]),
            ("c h cpp cs csharp rs rust css scss less proto",[slash])
        ]
        var result=[String:NSRegularExpression]()
        for (names,prefix) in rules {
            let regex=try! NSRegularExpression(pattern:(prefix+[base]).joined(separator:"|"),options:[.anchorsMatchLines])
            for name in names.split(separator:" "){result[String(name)]=regex}
        }
        return result
    }()
    static func tokens(_ source:String,_ language:String)->[Token]{
        let language=language.lowercased()
        guard let regex=patterns[language],!source.isEmpty else{return []}
        let text=source as NSString
        var output=[Token]()
        regex.enumerateMatches(in:source,range:NSRange(location:0,length:text.length)){ match,_,stop in
            guard let r=match?.range else{return}
            if Task.isCancelled{stop.pointee=true;return}
            let first=text.character(at:r.location)
            let tone:Tone
            switch first {
            case 35,47,45,59,60:tone = .comment
            case 34,39,96:
                var end=NSMaxRange(r)
                if language=="json"{while end<text.length && [9,32].contains(text.character(at:end)){end+=1}}
                tone = language=="json" && end<text.length && text.character(at:end)==58 ? .property:.string
            case 48...57:tone = .number
            default:
                let word=text.substring(with:r)
                let key=language=="sql" ? word.lowercased():word
                if literals.contains(key.lowercased()){tone = .number}
                else if keywords.contains(key){tone = .keyword}
                else if (65...90).contains(first){tone = .type}
                else if NSMaxRange(r)<text.length && text.character(at:NSMaxRange(r))==40{tone = .function}
                else{return}
            }
            output.append(Token(range:r,tone:tone))
        }
        return output
    }
    static func formatted(_ source:String,_ language:String)->AttributedString{
        var body=AttributedString(source)
        for token in tokens(source,language){
            guard let r=Range(token.range,in:source),
                  let start=AttributedString.Index(r.lowerBound,within:body),
                  let end=AttributedString.Index(r.upperBound,within:body) else{continue}
            body[start..<end].foregroundColor=token.tone.color
        }
        return body
    }
}
