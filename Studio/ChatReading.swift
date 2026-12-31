import SwiftUI
import AppKit

// Replies are untrusted. Format locally and never resolve media or activate links.
enum ReplyPart:Equatable{
    case text(String),heading(String),bullet(String),code(String,String),table([[String]])
    static func parse(_ raw:String,document:Bool=false)->[ReplyPart]{
        if raw.utf8.count>65536{return [.text(raw)]}
        let lines=raw.components(separatedBy:"\n")
        guard lines.count<=(document ? 4000:500) else{return [.text(raw)]}
        var parts=[ReplyPart](),buffer=[String](),fence:String?,language=""
        func flush(){
            let prose=buffer.joined(separator:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
            if !prose.isEmpty{parts.append(.text(prose))}
            buffer=[]
        }
        func cells(_ line:String)->[String]{
            var text=line.trimmingCharacters(in:.whitespaces)
            guard text.contains("|") else{return []}
            if text.first=="|"{text.removeFirst()}
            if text.last=="|",!text.hasSuffix("\\|"){text.removeLast()}
            var parts=[String](),value="",escaped=false,code=false
            for c in text{
                if escaped{if c != "|"{value.append("\\")};value.append(c);escaped=false;continue}
                if c=="\\"{escaped=true;continue}
                if c=="`"{code.toggle()}
                if c=="|",!code{parts.append(value.trimmingCharacters(in:.whitespaces));value=""}
                else{value.append(c)}
            }
            if escaped{value.append("\\")}
            return parts+[value.trimmingCharacters(in:.whitespaces)]
        }
        var at=0
        while at<lines.count{
            let line=lines[at];at+=1
            let tidy=line.trimmingCharacters(in:.whitespaces)
            if let delimiter=fence{
                if tidy==delimiter{
                    parts.append(.code(language,buffer.joined(separator:"\n")))
                    buffer=[];fence=nil
                }else{buffer.append(line)}
            }else if tidy.hasPrefix("~~~") || tidy.hasPrefix("\u{60}\u{60}\u{60}"){
                flush()
                let run=tidy.prefix(while:{$0==tidy.first})
                fence=String(run)
                language=String(tidy.dropFirst(run.count).prefix(28))
            }else if document && tidy.isEmpty{flush()}
            else if at<lines.count,tidy.contains("|"),lines[at].contains("---"),
                     case let heading=cells(tidy),(2...12).contains(heading.count),
                     case let separators=cells(lines[at]),separators.count==heading.count,
                     separators.allSatisfy({$0.wholeMatch(of:/:?-{3,}:?/) != nil}){
                flush();at+=1
                var rows=[heading]
                while at<lines.count{
                    let next=cells(lines[at])
                    if next.count != heading.count{break}
                    rows.append(next);at+=1
                }
                parts.append(.table(rows))
            }else if tidy.isEmpty{flush()}
            else if tidy.hasPrefix("#"),tidy.drop(while:{$0=="#"}).first==" "{
                flush();parts.append(.heading(String(tidy.drop(while:{$0=="#"}).dropFirst())))
            }else if tidy.hasPrefix("- ") || tidy.hasPrefix("* "){
                flush();parts.append(.bullet(String(tidy.dropFirst(2))))
            }else{buffer.append(line)}
        }
        if fence != nil{parts.append(.code(language,buffer.joined(separator:"\n")))}else{flush()}
        return parts
    }
    static func inline(_ value:String)->Text{
        Text(ChatText.rich(value))
    }
}
struct CopyChatText:View{
    let value:String
    var label="Copy reply"
    @State private var copied=false
    var body:some View{
        Button{
            let board=NSPasteboard.general
            board.clearContents();copied=board.setString(value,forType:.string)
        }label:{
            symbol(copied ? "checkmark":"doc.on.doc",12).frame(width:24,height:24).contentShape(Rectangle())
                .foregroundStyle(copied ? teal:muted)
        }.buttonStyle(.plain).accessibilityLabel(label).help(copied ? "Copied":label)
        .task(id:copied){if copied{try? await Task.sleep(for:.seconds(1.4));if !Task.isCancelled{copied=false}}}
    }
}
struct CodeExcerpt:View{
    let language,source:String
    @State private var wrap=true
    var code:some View{
        Text(ChatText.code(source,language)).font(mono(12)).lineSpacing(4).textSelection(.enabled)
    }
    var body:some View{
        VStack(spacing:0){
            HStack{
                Text(verbatim:language.isEmpty ? "Code":language).font(mono(11)).foregroundStyle(muted).lineLimit(1)
                Spacer()
                Button{wrap.toggle()}label:{symbol("return",12).foregroundStyle(wrap ? blue:muted).frame(width:24,height:24).contentShape(Rectangle())}
                    .buttonStyle(.plain).accessibilityLabel(wrap ? "Disable line wrap":"Wrap lines").help(wrap ? "Disable line wrap":"Wrap lines")
                CopyChatText(value:source,label:"Copy code")
            }.padding(.leading,12).padding(.trailing,6).frame(height:32).background(ink.opacity(0.04))
            if wrap{
                code.frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true).padding(12)
            }else{
                ScrollView(.horizontal){code.fixedSize().padding(12)}.fixedSize(horizontal:false,vertical:true)
            }
        }.background(side,in:RoundedRectangle(cornerRadius:10))
        .clipShape(RoundedRectangle(cornerRadius:10))
        .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(ink.opacity(0.09)))
    }
}
struct ReplyTable:View{
    let rows:[[String]]
    var wide:Bool{rows[0].count>3}
    var body:some View{
        Group{
            if wide{ScrollView(.horizontal){grid}.fixedSize(horizontal:false,vertical:true)}
            else{grid}
        }.background(side).clipShape(RoundedRectangle(cornerRadius:9))
        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(edge))
    }
    var grid:some View{
            VStack(alignment:.leading,spacing:0){
                ForEach(rows.indices,id:\.self){i in
                    if i>0{rule()}
                    HStack(alignment:.top,spacing:0){
                        ForEach(rows[i].indices,id:\.self){j in
                            ReplyPart.inline(rows[i][j])
                                .font(.system(size:12.5,weight:i==0 ? .semibold:.regular))
                                .foregroundStyle(i==0 ? muted:ink)
                                .lineSpacing(2).frame(minWidth:0,maxWidth:.infinity,alignment:.leading).frame(width:wide ? 124:nil,alignment:.leading)
                                .fixedSize(horizontal:false,vertical:true).padding(.horizontal,7).padding(.vertical,8)
                        }
                    }.background(ink.opacity(i==0 ? 0.07:0))
                }
            }.fixedSize(horizontal:false,vertical:true)
    }
}
struct ChatAnswer:View,Equatable{
    let raw:String
    @State private var destination:URL?
    static func ==(lhs:Self,rhs:Self)->Bool{lhs.raw==rhs.raw}
    var body:some View{
        let parts=ReplyPart.parse(raw)
        VStack(alignment:.leading,spacing:10){
            ForEach(parts.indices,id:\.self){index in
                switch parts[index]{
                case .text(let text):ReplyPart.inline(text)
                case .heading(let title):ReplyPart.inline(title).font(.system(size:15,weight:.semibold)).padding(.top,index==0 ? 0:5)
                case .bullet(let line):
                    HStack(alignment:.firstTextBaseline,spacing:8){Text("•").foregroundStyle(muted);ReplyPart.inline(line)}
                case .table(let rows):ReplyTable(rows:rows)
                case .code(let label,let source):CodeExcerpt(language:label,source:source)
                }
            }
        }.font(.system(size:14)).lineSpacing(4).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
        .environment(\.openURL,OpenURLAction{url in
            guard ChatText.web(url) else{return .discarded}
            destination=url
            return .handled
        })
        .sheet(isPresented:Binding(get:{destination != nil},set:{if !$0{destination=nil}})){
            if let destination{LinkPreview(url:destination)}
        }
    }
}
extension Exchange{
    var displayReply:String?{
        // Earlier builds appended this temporary status to otherwise immutable history.
        guard let reply,edit else{return reply}
        return reply.replacingOccurrences(of:#"\n\n(?:One file awaits|[0-9]+ files await) your decision\.(?=\n|$)"#,with:"",options:.regularExpression)
    }
    var modelLabel:String{
        if let actual=reportedModel{return actual}
        if let model,!model.isEmpty{return model}
        return "Provider default"
    }
    var effortLabel:String{
        if let actual=reportedEffort{return actual.capitalized}
        if let effort,!effort.isEmpty{return effort.capitalized}
        return "Auto"
    }
}
struct DecisionReceipt:View{
    let decisions:[String:String]
    let pending:Set<String>
    var body:some View{
        VStack(spacing:7){
            ForEach(decisions.keys.sorted(),id:\.self){path in
                let state=pending.contains(path) ? "Review":decisions[path] ?? ""
                HStack(spacing:7){
                    symbol(state=="Accepted" ? "checkmark.circle":state=="Rejected" ? "minus.circle":state=="Review" ? "clock":"circle.lefthalf.filled",13)
                        .foregroundStyle(state=="Accepted" ? teal:state=="Review" ? blue:muted)
                    Text(verbatim:path.leaf).lineLimit(1).truncationMode(.middle).help(path)
                    Spacer();Text(state).foregroundStyle(muted)
                }.font(.system(size:12))
            }
        }.padding(10).background(ink.opacity(0.04),in:RoundedRectangle(cornerRadius:9))
    }
}
struct TranscriptRow:View{
    let message:Exchange
    var pending=Set<String>()
    var streaming=""
    var status=""
    var metadata:String{
        [message.mode ?? (message.edit ? "Edit":"Ask"),message.modelLabel,message.effortLabel+" effort"].filter{!$0.isEmpty}.joined(separator:"  ·  ")
    }
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Spacer(minLength:23)
                VStack(alignment:.leading,spacing:7){
                    ForEach(message.files ?? [],id:\.self){file in
                        Label(file,systemImage:"paperclip").font(.caption).foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
                    }
                    Text(verbatim:message.question).font(.system(size:14)).textSelection(.enabled).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
                }.padding(.horizontal,14).padding(.vertical,11)
                .background(studioHighlight,in:RoundedRectangle(cornerRadius:16,style:.continuous))
                .overlay(RoundedRectangle(cornerRadius:16,style:.continuous).strokeBorder(ink.opacity(0.065)))
                .contextMenu{Button("Copy message"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(message.question,forType:.string)}}
            }.padding(.bottom,9)
            HStack(spacing:7){
                ClientMark(kind:message.provider,size:18)
                Text(message.provider).font(.system(size:13,weight:.semibold))
                Text(message.date,style:.time).font(.system(size:11)).foregroundStyle(muted)
                Spacer()
                if let text=message.displayReply,message.issue==nil{CopyChatText(value:text)}
            }.frame(height:22)
            if let trail=message.steps,!trail.isEmpty{ToolHistory(steps:trail)}
            if let answer=message.displayReply,message.issue==nil{
                ChatAnswer(raw:answer).equatable()
                if let decisions=message.decisions,!decisions.isEmpty{DecisionReceipt(decisions:decisions,pending:pending)}
                Text(verbatim:metadata).lineLimit(1).truncationMode(.middle).help(metadata).font(.system(size:11)).foregroundStyle(muted)
            }else if let issue=message.issue{
                Label{Text(verbatim:issue).textSelection(.enabled)}icon:{symbol("exclamationmark.circle")}.foregroundStyle(gold)
            }else if !streaming.isEmpty{
                TurnActivity(start:message.date,status:"Writing reply…")
                Text(verbatim:streaming).font(.system(size:14)).lineSpacing(4).textSelection(.enabled)
            }else{
                TurnActivity(start:message.date,status:status)
            }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}
