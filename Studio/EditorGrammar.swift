import Foundation
import JavaScriptCore

/// Tokenize only on the editor worker. The main thread never invokes a grammar.
actor EditorGrammar{
    static let shared=EditorGrammar()
    private lazy var parser:JSContext? = {
        guard let context=JSContext(),let url=Bundle.main.url(forResource:"StudioGrammar",withExtension:"js"),
              let js=try? String(contentsOf:url,encoding:.utf8) else{return nil}
        context.evaluateScript(js)
        return context.exception==nil ? context:nil
    }()
    private let aliases=["htm":"markup","html":"markup","xml":"markup","svg":"markup","phtml":"php","js":"javascript","mjs":"javascript","cjs":"javascript","ts":"typescript","py":"python","sh":"bash","zsh":"bash","yml":"yaml","rb":"ruby","rs":"rust","md":"markdown","h":"c"]
    private struct Entry:Decodable{
        let token:SourceSyntax.Token
        init(from decoder:Decoder)throws{
            var parts=try decoder.unkeyedContainer()
            let offset=try parts.decode(Int.self),size=try parts.decode(Int.self)
            let name=try parts.decode(String.self)
            token=SourceSyntax.Token(range:NSRange(location:offset,length:size),tone:SourceSyntax.Tone(rawValue:name) ?? .punctuation)
        }
    }
    func paint(_ source:String,_ language:String)->[SourceSyntax.Token]{
        guard !Task.isCancelled,!source.isEmpty else{return []}
        let lang=aliases[language] ?? language
        guard let js=parser,let result=js.objectForKeyedSubscript("studioTokens")?.call(withArguments:[source,lang]),
              result.isString,let json=result.toString(),let spans=try? JSONDecoder().decode([Entry].self,from:Data(json.utf8)) else{
            return SourceSyntax.tokens(source,language)
        }
        let length=source.utf16.count
        return spans.map(\.token).filter{NSMaxRange($0.range)<=length}
    }
}
