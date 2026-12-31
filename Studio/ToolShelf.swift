import SwiftUI
import AppKit

let playwrightPath=Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Connectors/playwright/node_modules/.bin/playwright-mcp").path

struct ToolHistory:View{
    let steps:[ToolStep]
    var body:some View{
        VStack(alignment:.leading,spacing:8){
            ForEach(steps){item in
                HStack(spacing:8){
                    if item.seconds==nil{ProgressView().controlSize(.mini)}
                    else{symbol(item.state=="Approved to share" ? "checkmark.circle":"minus.circle",12).foregroundStyle(item.state=="Approved to share" ? teal:gold)}
                    Text(verbatim:item.title).lineLimit(1).truncationMode(.middle).help(item.title)
                    Spacer(minLength:1)
                    Text(item.state=="Approved to share" ? "Approved":item.state).foregroundStyle(muted)
                    if let seconds=item.seconds{Text(seconds==0 ? "<1s":"\(seconds)s").monospacedDigit().foregroundStyle(muted)}
                }
            }
        }.font(.system(size:11.5,weight:.medium)).padding(10).background(subtle,in:RoundedRectangle(cornerRadius:10))
    }
}
struct LinkSection:View{
    @ObservedObject var s:Session
    @ObservedObject var link:StudioLink
    @State private var search=""
    @State private var expanded=true
    var body:some View{
        VStack(alignment:.leading,spacing:12){
            HStack{
                Button{expanded.toggle()}label:{
                    HStack(spacing:10){
                        symbol(link.kind.icon,16).foregroundStyle(blue)
                        Text(verbatim:link.label).font(.headline)
                        symbol(expanded ? "chevron.down":"chevron.right",10).foregroundStyle(muted)
                    }
                }.buttonStyle(.plain)
                Spacer()
                Text(link.online ? "\(link.catalog.count) tools":"Disconnected").foregroundStyle(link.online ? teal:gold)
                Button(link.online ? "Disconnect":"Remove"){
                    if s.activeLink===link{s.cancelRequest()}
                    link.stop();s.links.removeAll{$0===link};s.record("Disconnected",link.label)
                }.controlSize(.small)
            }
            if !link.failure.isEmpty{Text(link.failure).foregroundStyle(gold)}
            if expanded && link.online{
                TextField("Filter tools",text:$search).textFieldStyle(.roundedBorder)
                ForEach(link.catalog.filter{search.isEmpty || $0.Name.localizedCaseInsensitiveContains(search)}){t in
                    HStack{
                        VStack(alignment:.leading,spacing:3){
                            Text(verbatim:t.Name).font(mono(12)).lineLimit(1).truncationMode(.middle)
                            Text(verbatim:t.Description).lineLimit(2).foregroundStyle(muted).help(t.Description)
                        }
                        Spacer()
                        Button{
                            s.question+=(s.question.isEmpty ? "":" ")+"Use "+link.label+" tool "+t.Name+" to "
                            s.toolSheet=false
                        }label:{symbol("text.insert",12).frame(width:21,height:24)}.buttonStyle(.plain).help("Insert tool into prompt").accessibilityLabel("Use "+t.Name).disabled(s.speaking || link.rule(t.id) == .block || !s.offers(s.mode).contains(where:{$0.link===link}))
                        Picker(t.id,selection:Binding(get:{link.rule(t.id)},set:{choice in
                            link.rules[t.id]=choice;s.record(choice.rawValue,link.label+" · "+t.id);s.objectWillChange.send()
                        })){
                            if link.kind == .custom && !t.id.hasPrefix("browser_"){Text("Allow").tag(Consent.allow)}
                            Text("Ask").tag(Consent.ask)
                            Text("Block").tag(Consent.block)
                        }.labelsHidden().frame(width:87).disabled(s.speaking)
                    }
                }
                if link.kind == .custom{Text("Allow runs that tool and shares its text automatically for this connection. Images always need review.").foregroundStyle(gold)}
            }
        }.font(.callout)
    }
}
struct ToolShelf:View{
    @ObservedObject var s:Session
    @EnvironmentObject var hub:Hub
    @State var form:LinkKind?
    @State var name=""
    @State var program=""
    @State var arguments=""
    @State var error=""
    @State var connecting=false
    @State var confirm=false
    @Environment(\.dismiss) private var dismiss
    func prepare(_ kind:LinkKind){
        error="";form=kind
        name=kind == .browser ? "Playwright":kind == .desktop ? "Desktop":""
        program=kind == .browser && files.isExecutableFile(atPath:playwrightPath) ? playwrightPath:""
        arguments=kind == .browser ? "--isolated\n--headless":""
    }
    var parameters:[String]{arguments.components(separatedBy:"\n").filter{!$0.isEmpty}}
    var valid:Bool{
        !program.isEmpty && !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.count<=32 && !name.contains(where:{$0.isNewline}) && !s.links.contains(where:{$0.label==name}) && !s.speaking
    }
    func connect(){
        guard valid,let form,!connecting else{return}
        let link=StudioLink(form,name)
        connecting=true;error=""
        Task{
            defer{connecting=false}
            do{
                try await link.start(s,program,parameters)
                s.links.append(link);s.record("Connected",name)
                self.form=nil;self.arguments="";self.program=""
            }catch{self.error=error.localizedDescription}
        }
    }
    func option(_ kind:LinkKind,_ description:String)->some View{
        Button{prepare(kind)}label:{
            HStack(spacing:13){
                symbol(kind.icon,17).frame(width:25).foregroundStyle(blue)
                VStack(alignment:.leading,spacing:4){
                    Text(kind.rawValue).font(.system(size:13,weight:.medium))
                    Text(description).font(.callout).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
                }
                Spacer()
                symbol("plus",14).foregroundStyle(muted)
            }.contentShape(Rectangle()).padding(.vertical,4)
        }.buttonStyle(.plain).disabled(s.speaking)
    }
    func setup(_ kind:LinkKind)->some View{
        VStack(alignment:.leading,spacing:14){
            Label(kind.rawValue,systemImage:kind.icon).font(.headline)
            if kind == .browser{
                Text("Playwright opens a separate, temporary browser profile when a browser action runs. Keep the isolated setting.").foregroundStyle(muted)
            }else if kind == .desktop{
                Text("Choose a trusted computer-use MCP server you installed. It may need Screen Recording or Accessibility access. For a single snapshot, use the capture menu instead.").foregroundStyle(muted)
            }else{Text("Connect a local MCP server or a plugin with a standard input and output interface.").foregroundStyle(muted)}
            TextField("Connection name",text:$name)
            HStack{
                TextField("Absolute executable path",text:$program)
                Button("Choose…"){
                    let picker=NSOpenPanel();picker.prompt="Choose"
                    if picker.runModal() == .OK,let url=picker.url{program=url.path;if name.isEmpty{name=url.lastPathComponent}}
                }
            }
            Text("Arguments · one per line").foregroundStyle(muted)
            TextEditor(text:$arguments).font(mono()).frame(height:60).padding(7).scrollContentBackground(.hidden).background(side,in:RoundedRectangle(cornerRadius:8))
            Text("Start only programs you trust. A server runs with your Mac account’s access. Studio controls the requests it sends. Keep passwords and tokens out of these fields.").font(.callout).foregroundStyle(gold)
            if !error.isEmpty{Text(error).foregroundStyle(coral)}
            HStack{
                Button("Back"){form=nil}
                Spacer()
                if connecting{ProgressView().controlSize(.small);Text("Discovering tools…").foregroundStyle(muted)}
                Button("Connect…"){confirm=true}.buttonStyle(.borderedProminent).disabled(!valid)
            }
        }.disabled(connecting).textFieldStyle(.roundedBorder)
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{
                VStack(alignment:.leading,spacing:5){
                    Text("Chat tools").font(.system(size:19,weight:.semibold))
                    Text(verbatim:s.saved.info.title+"   /   "+s.provider).lineLimit(1).foregroundStyle(muted)
                }
                Spacer()
                Button("Done"){dismiss()}.keyboardShortcut(.cancelAction).disabled(connecting)
            }.padding(22)
            rule()
            ScrollView{
                VStack(alignment:.leading,spacing:18){
                    if let form{setup(form)}
                    else{
                        if s.mode == .ask || s.mode == .assist{
                            HStack{
                                Text("Tools are paused in "+s.mode.rawValue+" mode.").foregroundStyle(gold)
                                Spacer()
                                Button("Use Agent"){s.mode = .agent;hub.sync()}.disabled(s.speaking)
                            }
                        }
                        ForEach(s.links){link in LinkSection(s:s,link:link);rule()}
                        Text("Add a connection").font(.headline)
                        option(.browser,files.isExecutableFile(atPath:playwrightPath) ? "Playwright MCP available · separate profile":"Choose an installed Playwright MCP executable")
                        option(.desktop,"Connect a local screen or desktop automation server")
                        option(.custom,"Bring your own tools and set access for each one")
                        rule()
                        Text("Add context").font(.headline)
                        HStack(spacing:12){
                            symbol("camera.viewfinder",17).frame(width:25).foregroundStyle(blue)
                            Text("Pin one window · refresh on demand")
                            Spacer()
                            Button("Pin…"){dismiss();Task{try? await Task.sleep(nanoseconds:350_000_000);WindowPin.picker.present(s)}}.disabled(s.speaking)
                        }
                        HStack(spacing:12){
                            symbol("viewfinder",17).frame(width:25).foregroundStyle(blue)
                            Text("Window or screen region")
                            Spacer()
                            Button("Select…"){dismiss();s.snapshot()}.disabled(s.speaking)
                        }
                        HStack(spacing:12){
                            symbol("book.pages",17).frame(width:25).foregroundStyle(blue)
                            Text("Use a skill for the next message")
                            Spacer()
                            Button("Choose file…"){dismiss();s.chooseSkill()}.disabled(s.speaking)
                        }
                    }
                }.padding(22).frame(maxWidth:.infinity,alignment:.leading)
            }
            rule()
            Label("Connections stay in this chat until disconnected or Studio quits. Both providers can use them in Agent or Autopilot.",systemImage:"lock").font(.callout).foregroundStyle(muted).padding(18)
        }.frame(width:524,height:575).background(paper).foregroundStyle(ink).interactiveDismissDisabled(connecting)
        .alert("Start this program on your Mac?",isPresented:$confirm){
            Button("Cancel",role:.cancel){}
            Button("Start"){connect()}
        }message:{Text(verbatim:([program]+parameters).joined(separator:"\n")+"\n\nStudio will request the tool list. Each action starts on Ask or Block.")}
    }
}
extension Session{
    func snapshot(){
        Task{
            try? await Task.sleep(nanoseconds:350_000_000)
            let dest=files.temporaryDirectory.appendingPathComponent("Selection-"+UUID().uuidString.prefix(6)+".png")
            defer{try? files.removeItem(at:dest)}
            let p=Process();p.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            p.arguments=["-i","-x","-t","png",dest.path]
            do{
                try p.run()
                while p.isRunning{try await Task.sleep(nanoseconds:100_000_000)}
                guard files.fileExists(atPath:dest.path) else{return}
                attachments=try Attachment.adding(Attachment.load(dest),to:attachments);fileWarning=""
            }catch{fileWarning=error.localizedDescription}
        }
    }
    func chooseSkill(){
        let picker=NSOpenPanel();picker.prompt="Use skill";picker.message="Choose a trusted SKILL.md or Markdown guide. Only this file is included. Scripts are never launched."
        guard picker.runModal() == .OK,let url=picker.url else{return}
        do{
            let f=try Attachment.load(url)
            guard f.text != nil,url.pathExtension.lowercased()=="md" else{throw Issue.message("Choose a Markdown file.")}
            let skill=Attachment(name:"Skill · "+f.name,data:f.data,mime:"text/markdown+skill",text:f.text)
            attachments=try Attachment.adding(skill,to:attachments);fileWarning=""
        }catch{fileWarning=error.localizedDescription}
    }
}
struct ContextMenuButton:View{
    @ObservedObject var s:Session
    var body:some View{
        Menu{
            Button("Pin a window…"){WindowPin.picker.present(s)}
            Button("Select window or region…"){s.snapshot()}
            Button("Use a skill…"){s.chooseSkill()}
            Divider()
            Button("Focus on "+s.file.leaf){s.question+="\nFocus on "+s.file+"."}.disabled(s.file.isEmpty)
            Button("Review working changes"){
                s.question+="\nReview changes against the starting snapshot. Prioritize regressions and missing tests. Cite paths and explain the risk."
                do{
                    let changes=Dictionary(uniqueKeysWithValues:s.changed.map{($0,s.base[$0] ?? "(new file)")})
                    let data=try JSONEncoder().encode(changes)
                    guard data.count<=65536 else{throw Issue.message("Select fewer changes for review.")}
                    s.attachments=try Attachment.adding(Attachment(name:"Before changes.json",data:data,mime:"text/plain",text:String(decoding:data,as:UTF8.self)),to:s.attachments)
                }catch{s.fileWarning=error.localizedDescription}
            }.disabled(s.changed.isEmpty)
        }label:{symbol("viewfinder",15).frame(width:24,height:28)}
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(muted).help("Add visual context, a skill or Git changes").accessibilityLabel("Add context")
    }
}
