import SwiftUI
import AppKit

struct EditorHooks {
    var position:FilePosition
    var activate:()->Void
    var remember:(FilePosition)->Void
    var navigate:(String,Bool)->Void
}

struct SymbolHit:Identifiable {
    let path:String,line:Int,range:NSRange,context:String
    var id:String{"\(range.location):"+path}
}
enum EditorSearch {
    static func number(_ symbol:String)->Int? {Int(symbol.prefix(while:{$0.isNumber}))}
    static func results(_ term:String,origin:String,refs:Bool,source:FileSet,index:CodeMap)->[SymbolHit]{
        guard !term.isEmpty,let word=try? NSRegularExpression(pattern:"(?<![\\p{L}\\p{N}_])"+NSRegularExpression.escapedPattern(for:term)+"(?![\\p{L}\\p{N}_])") else{return []}
        let deps=index.entries[origin]?.deps ?? []
        func rank(_ path:String)->Int {path==origin ? 0:deps.contains(path) ? 1:2}
        var out=[SymbolHit]()
        for path in source.keys.sorted(by:{(rank($0),$0)<(rank($1),$1)}) {
            guard let body=source[path] else{continue}
            let list=index.entries[path]?.symbols ?? []
            let definitions=Set(list.compactMap{entry -> Int? in
                let tail=String(entry.split(separator:" ",maxSplits:1).last ?? "")
                guard let hit=word.firstMatch(in:tail,range:NSRange(location:0,length:tail.utf16.count)) else{return nil}
                let prefix=(tail as NSString).substring(to:hit.range.location)
                guard !prefix.contains("("), !prefix.contains("=") else{return nil}
                return number(entry)
            })
            if !refs && definitions.isEmpty{continue}
            let lines=SourceLines(body)
            let text=body as NSString
            for match in word.matches(in:body,range:NSRange(location:0,length:text.length)){
                let line=lines.row(at:match.range.location)+1
                if !refs && !definitions.contains(line){continue}
                let context=text.substring(with:text.lineRange(for:match.range)).trimmingCharacters(in:.whitespacesAndNewlines)
                out.append(SymbolHit(path:path,line:line,range:match.range,context:String(context.prefix(180))))
                if out.count==500{return out}
            }
        }
        return out
    }
    static func related(to file:String,in index:CodeMap)->[String]{
        let imports=index.entries[file]?.deps ?? []
        let callers=index.entries.keys.filter{index.entries[$0]?.deps.contains(file)==true}
        let stem=(file.leaf as NSString).deletingPathExtension.lowercased()
        let tests=index.entries.keys.filter{$0.leaf.lowercased().contains(stem) && testPath($0)}
        return Array(Set(imports+callers+tests).subtracting([file]).sorted{(testPath($0) ? 0:1,$0)<(testPath($1) ? 0:1,$1)}.prefix(5))
    }
}
struct SymbolBrowser:View {
    @ObservedObject var s:Session
    let request:NavigationRequest
    @State private var results=[SymbolHit]()
    @State private var loading=true
    @State private var message=""
    @State private var snapshot=FileSet()
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Text(request.references ? "References":"Definitions").font(.headline)
                Text(request.term).font(mono(13)).foregroundStyle(blue)
                Spacer()
                Tool("xmark","Close"){s.navigation=nil}.keyboardShortcut(.cancelAction)
            }
            Text(request.references ? "Word matches in project text, including declarations and comments · up to 500":"Indexed declarations · current file and direct dependencies first").font(.callout).foregroundStyle(muted)
            if loading{ProgressView().controlSize(.small)}
            if !message.isEmpty{Text(message).foregroundStyle(muted)}
            ScrollView{
                LazyVStack(alignment:.leading,spacing:5){
                    ForEach(results){hit in
                        Button{visit(hit)}label:{
                            VStack(alignment:.leading,spacing:5){
                                HStack{fileIcon(hit.path);Text(hit.path).lineLimit(1).truncationMode(.middle);Text("\(hit.line)").foregroundStyle(blue);Spacer()}
                                Text(verbatim:hit.context).font(mono(12)).lineLimit(1).foregroundStyle(muted)
                            }.padding(8).background(subtle,in:RoundedRectangle(cornerRadius:7))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }.padding(20).frame(width:540,height:396).foregroundStyle(ink).background(paper)
        .task(id:request.id){
            let source=s.localTexts
            snapshot=source
            do {
                let map=try await mapProject(source,"")
                let hits=await Task.detached{EditorSearch.results(request.term,origin:request.path,refs:request.references,source:source,index:map)}.value
                guard !Task.isCancelled,s.navigation?.id==request.id else{return}
                results=hits
                if hits.isEmpty{message=request.references ? "No matches.":"No indexed declaration. Try Find References."}
                if !request.references,hits.count==1{visit(hits[0])}
            }catch{message=error.localizedDescription}
            loading=false
        }
    }
    func visit(_ hit:SymbolHit){
        guard snapshot[hit.path]==s.localTexts[hit.path] else{message="File changed. Run the search again.";return}
        s.navigation=nil
        s.jumpTo(hit.path,range:hit.range)
    }
}

@MainActor extension Session {
    func reviewRelated(_ path:String) async throws {
        let source=localTexts
        let map=try await mapProject(source,"")
        guard !Task.isCancelled,source==localTexts else{throw Issue.message("Changes arrived. Start review again.")}
        openReview(path,related:EditorSearch.related(to:path,in:map))
    }
    var reviewPaths:[String] {
        let events=saved.activity.map(\.path).filter{authored.contains($0)}
        var seen=Set<String>()
        return (events+authored).filter{seen.insert($0).inserted}
    }
}
