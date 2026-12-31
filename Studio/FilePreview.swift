import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum FilePreview {
    static func readable(_ path:String)->Bool{
        ["md","markdown","mdown","rst"].contains((path as NSString).pathExtension.lowercased())
    }
    static func formatted(_ text:String)->String{
        // Treat Setext and simple reStructuredText headings as headings.
        var result=[String](),fence=""
        for line in text.replacingOccurrences(of:"\r\n",with:"\n").components(separatedBy:"\n"){
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"){
                let token=String(trimmed.prefix(3))
                if fence==token{fence=""}else if fence.isEmpty{fence=token}
            }
            if fence.isEmpty,trimmed.count>=3,let title=result.last,!title.isEmpty,!title.hasPrefix("#"),
               (trimmed.allSatisfy({$0=="="}) || trimmed.allSatisfy({$0=="-"})){
                result[result.count-1]=(trimmed.first=="=" ? "# ":"## ")+title
            }else{result.append(line)}
        }
        return result.joined(separator:"\n")
    }
}
struct ReadingPage:View{
    let source:String
    @State private var destination:URL?
    var body:some View{
        let parts=ReplyPart.parse(FilePreview.formatted(source),document:true)
        ScrollView{
            LazyVStack(alignment:.leading,spacing:13){
                ForEach(parts.indices,id:\.self){i in
                    switch parts[i]{
                    case .heading(let text):
                        ReplyPart.inline(text).font(.system(size:i==0 ? 25:19,weight:.semibold)).padding(.top,i==0 ? 0:12)
                    case .text(let text):
                        if text=="---"{rule()}else{ReplyPart.inline(text)}
                    case .bullet(let text):
                        HStack(alignment:.firstTextBaseline,spacing:9){
                            if text.lowercased().hasPrefix("[x] "){symbol("checkmark.square",13).foregroundStyle(teal);ReplyPart.inline(String(text.dropFirst(4)))}
                            else if text.hasPrefix("[ ] "){symbol("square",13).foregroundStyle(muted);ReplyPart.inline(String(text.dropFirst(4)))}
                            else{Text("•").foregroundStyle(muted);ReplyPart.inline(text)}
                        }
                    case .table(let rows):ReplyTable(rows:rows)
                    case .code(let language,let code):CodeExcerpt(language:language,source:code)
                    }
                }
            }.font(.system(size:15)).lineSpacing(5).textSelection(.enabled).frame(maxWidth:710,alignment:.leading).padding(28).frame(maxWidth:.infinity,alignment:.center)
        }.environment(\.openURL,OpenURLAction{url in
            guard ChatText.web(url) else{return .discarded}
            destination=url;return .handled
        }).sheet(isPresented:Binding(get:{destination != nil},set:{if !$0{destination=nil}})){
            if let destination{LinkPreview(url:destination)}
        }
    }
}
extension FileActions{
    func verifiedDocument(_ path:String)throws->URL{
        guard s.inventory.entries[path]==false,!FileWork.reserved.contains(path.lowercased()) || path.lowercased().hasSuffix(".md") else{throw Issue.message("Select a regular file.")}
        try FileWork.valid(path.leaf)
        let url=try work.folder(path.parentPath).appendingPathComponent(path.leaf)
        guard !(try ItemStamp(url)).folder else{throw Issue.message("Choose a file.")}
        return url
    }
    func openDefault(_ path:String){
        guard let file=try? verifiedDocument(path),let app=NSWorkspace.shared.urlForApplication(toOpen:file),app.pathExtension=="app",app != Bundle.main.bundleURL,app != file else{
            hub.error="No default app is available. Choose Open With… to select one."
            return
        }
        openExternal(path,with:app)
    }
    func openExternal(_ path:String,with choice:URL?){
        run{
            let url=try verifiedDocument(path)
            var app=choice
            if app==nil{
                let panel=NSOpenPanel();panel.directoryURL=URL(fileURLWithPath:"/Applications")
                panel.allowedContentTypes=[.applicationBundle];panel.prompt="Open With";panel.allowsMultipleSelection=false
                guard panel.runModal() == .OK else{return};app=panel.url
            }
            guard let app,app.pathExtension=="app",app != Bundle.main.bundleURL,try verifiedDocument(path)==url,!s.dirty,hub.active===s else{throw Issue.message("Check this file and application.")}
            NSWorkspace.shared.open([url],withApplicationAt:app,configuration:NSWorkspace.OpenConfiguration()){_,error in
                Task{@MainActor in
                    if let error{hub.error=error.localizedDescription}
                    else{s.record("Opened externally",path);hub.poll()}
                }
            }
        }
    }
}
struct OpenWithControl:View{
    let actions:FileActions
    let path:String
    var body:some View{
        Menu{
            Button("Open with Default App",systemImage:"arrow.up.forward.app"){actions.openDefault(path)}
            Button("Open With…",systemImage:"macwindow.badge.plus"){actions.openExternal(path,with:nil)}
        }label:{symbol("arrow.up.forward.app",14).frame(width:28,height:28)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(muted)
        .help("Open in another app").accessibilityLabel("Open in another app")
    }
}
