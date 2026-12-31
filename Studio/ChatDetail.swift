import SwiftUI
import AppKit

enum ChatText {
    static func web(_ url:URL)->Bool{
        guard let scheme=url.scheme?.lowercased(),["https","http"].contains(scheme),
              let host=url.host,!host.isEmpty,url.user==nil,url.password==nil else{return false}
        return url.absoluteString.utf8.count<=4096
    }
    static let detector=try? NSDataDetector(types:NSTextCheckingResult.CheckingType.link.rawValue)
    static func rich(_ input:String)->AttributedString{
        guard input.utf8.count<16000,!input.contains("!["),
              var body=try? AttributedString(markdown:input,options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace))
        else{return AttributedString(input)}
        let plain=String(body.characters)
        if plain.contains("://"){
            for match in detector?.matches(in:plain,range:NSRange(plain.startIndex...,in:plain)) ?? []{
                guard let link=match.url,web(link),let range=Range(match.range,in:plain),
                      plain[range].lowercased().hasPrefix("http"),let start=AttributedString.Index(range.lowerBound,within:body),let end=AttributedString.Index(range.upperBound,within:body),
                      !body[start..<end].runs.contains(where:{$0.link != nil || $0.inlinePresentationIntent?.contains(.code)==true}) else{continue}
                body[start..<end].link=link
            }
        }
        for run in body.runs{
            if let link=run.link{
                if !web(link){body[run.range].link=nil}
                else{body[run.range].foregroundColor=blue;body[run.range].underlineStyle = .single}
            }
            if run.inlinePresentationIntent?.contains(.code)==true{
                body[run.range].font=mono(12.5)
                body[run.range].foregroundColor=blue
            }
        }
        return body
    }
    static func code(_ source:String,_ lang:String)->AttributedString{
        guard source.utf8.count<=16000 else{return AttributedString(source)}
        let kind=lang.lowercased()
        if kind=="diff" || kind=="patch"{
            var output=AttributedString()
            for row in source.components(separatedBy:"\n").enumerated(){
                if row.offset>0{output.append(AttributedString("\n"))}
                var line=AttributedString(row.element)
                if row.element.hasPrefix("+"){line.foregroundColor=teal}
                if row.element.hasPrefix("-"){line.foregroundColor=coral}
                output.append(line)
            }
            return output
        }
        return SourceSyntax.formatted(source,kind)
    }
}
struct LinkPreview:View{
    @Environment(\.dismiss) var dismiss
    let url:URL
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Label("Open external link?",systemImage:"arrow.up.right.square").font(.headline)
            Text(verbatim:url.host ?? "").fontWeight(.semibold)
            ScrollView{Text(verbatim:url.absoluteString).font(mono()).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}.frame(maxHeight:96)
            HStack{
                Button("Copy link"){
                    NSPasteboard.general.clearContents();NSPasteboard.general.setString(url.absoluteString,forType:.string);dismiss()
                }
                Spacer()
                Button("Cancel"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("Open in browser"){if ChatText.web(url){NSWorkspace.shared.open(url)};dismiss()}
            }
        }.padding(20).frame(width:420).background(paper)
    }
}
struct ToolRequest:Identifiable{
    let id=UUID()
    let action,branch,details:String
}
struct ApprovalPanel:View{
    @ObservedObject var session:Session
    let request:ToolRequest
    @State private var zoom=false
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            Label("Approval needed",systemImage:"hand.raised").font(.headline).foregroundStyle(gold)
            Text(request.action).fontWeight(.medium)
            Text(verbatim:request.branch).font(mono(11)).foregroundStyle(muted)
            if let data=session.reviewImage,let image=NSImage(data:data){
                Button{zoom=true}label:{
                    Image(nsImage:image).resizable().scaledToFit().frame(maxHeight:122)
                        .overlay(alignment:.bottomTrailing){symbol("arrow.up.left.and.arrow.down.right",11).padding(5).background(.regularMaterial,in:Circle())}
                }.buttonStyle(.plain).help("Inspect image before sharing").accessibilityLabel("Inspect image")
                .sheet(isPresented:$zoom){
                    VStack{HStack{Text("Review image").font(.headline);Spacer();Button("Done"){zoom=false}.keyboardShortcut(.cancelAction)}
                        Image(nsImage:image).resizable().scaledToFit()
                    }.padding(20).frame(width:740,height:510).background(paper)
                }
            }
            ScrollView{Text(verbatim:request.details).font(mono(12)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)}
                .frame(maxHeight:125)
            HStack{
                CopyChatText(value:request.details,label:"Copy tool request")
                Spacer()
                Button(request.action.hasPrefix("Share result") ? "Keep private":"Deny"){session.decide(request.id,false)}
                Button(request.action.hasPrefix("Share result") ? "Share once":"Allow once"){session.decide(request.id,true)}.buttonStyle(.borderedProminent)
            }
        }.padding(12).background(subtle,in:RoundedRectangle(cornerRadius:13))
            .overlay(RoundedRectangle(cornerRadius:13).strokeBorder(gold.opacity(0.38)))
    }
}
struct TurnActivity:View{
    let start:Date
    let status:String
    var body:some View{
        HStack(spacing:9){
            ProgressView().controlSize(.mini)
            Text(status.isEmpty ? "Preparing…":status).font(.callout).lineLimit(2)
            Spacer()
            Text(start,style:.timer).monospacedDigit().font(.caption).fixedSize()
        }.foregroundStyle(muted)
    }
}
