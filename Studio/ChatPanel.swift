import SwiftUI
import AppKit

struct ChatPanel:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    @FocusState var writing:Bool
    @State var confirm=false
    @State var erase=false
    var blocked:Bool{s.speaking || hub.inBatch || hub.checking || s.interactive}
    var valid:Bool{!s.takingFrame && s.proposals.isEmpty && !blocked && !s.dirty && hub.connected(s.provider) && !s.question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && s.question.utf8.count<=12000}
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var account=false
    @State private var historyOpen=false
    @State private var readingEarlier=false
    var ready:Bool{hub.status(s.provider) == .ready}
    var motion:Animation?{reduceMotion ? nil:.easeOut(duration:0.17)}
    var header:some View{
        HStack(spacing:3){
            Button{account=true}label:{
                ClientMark(kind:s.provider,size:21)
                    .overlay(alignment:.bottomTrailing){
                        Circle().fill(ready ? teal:gold).frame(width:7,height:7)
                            .overlay(Circle().stroke(paper,lineWidth:1.6)).offset(x:1,y:1)
                    }.frame(width:26,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Manage "+s.provider+" account")
            .help(hub.status(s.provider).rawValue+" · Manage account")
            Menu{
                ForEach(agentNames,id:\.self){name in
                    Button{s.saved.chatProvider=name;hub.sync()}label:{
                        if s.provider==name{Label(name,systemImage:"checkmark")}else{Text(name)}
                    }.disabled(blocked)
                }
                Divider()
                Button("Manage "+s.provider+" account…"){account=true}
            }label:{
                Text(s.provider).font(.system(size:14,weight:.semibold))
            }.menuStyle(.borderlessButton).fixedSize()
            .help(s.provider+" · "+hub.status(s.provider).rawValue).accessibilityLabel(s.provider+", "+hub.status(s.provider).rawValue)
            .task(id:s.provider){hub.refreshAccount(s.provider)}
            Spacer(minLength:3)
            Tool("puzzlepiece.extension","Chat tools and connections"){s.toolSheet=true}
                .overlay(alignment:.topTrailing){if s.links.contains(where:{$0.online}){Circle().fill(s.offers(s.mode).isEmpty ? gold:teal).frame(width:6,height:6).offset(x:-2,y:2).allowsHitTesting(false)}}
            if !ready && hub.status(s.provider) == .login{
                Button("Sign in"){account=true}.controlSize(.small)
            }else{
                Tool("clock.arrow.circlepath","Session history"){historyOpen=true}
                    .popover(isPresented:$historyOpen){SessionList().environmentObject(hub).onChange(of:hub.creating){_,value in if value{historyOpen=false}}}
            }
            Menu{
                SessionActions(s:s)
                Divider()
                Button("New provider thread"){s.saveThread(nil,s.provider);s.record("New thread",s.provider);hub.sync()}.disabled(blocked)
                Button("Show sessions"){hub.sessionList=true}
                Divider()
                Button("Project permissions…"){hub.permissionsOpen=true}.disabled(blocked)
                Button(hub.status(s.provider).rawValue+" · "+s.provider+"…"){account=true}
                Divider()
                Button("Clear chat history…"){erase=true}.disabled(s.messages.isEmpty || blocked)
            }label:{symbol("ellipsis",14).frame(width:25,height:27)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(muted).accessibilityLabel("Chat options")
            Tool("xmark","Hide chat  ⇧⌘J"){hub.chatVisible=false}
        }.padding(.leading,16).padding(.trailing,9).frame(height:49)
    }
    var conversation:some View{
        GeometryReader{bounds in
            ScrollViewReader{proxy in
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:26){
                        ForEach(s.messages){item in
                            TranscriptRow(message:item,pending:item.id==s.messages.last?.id ? Set(s.proposals.map(\.path)):[],streaming:item.id==s.messages.last?.id ? s.partial:"",status:item.id==s.messages.last?.id ? s.progress:"").id(item.id)
                        }
                    }.padding(.horizontal,19).padding(.top,21).padding(.bottom,16)
                    .frame(maxWidth:.infinity,minHeight:bounds.size.height,alignment:.topLeading)
                    .background(alignment:.bottom){
                        GeometryReader{g in Color.clear.preference(key:ChatBottom.self,value:g.frame(in:.named("scroll")).maxY)}
                            .frame(height:1)
                    }
                    Color.clear.frame(height:1).id("end")
                }
                .coordinateSpace(name:"scroll")
                .onPreferenceChange(ChatBottom.self){y in readingEarlier=y>bounds.size.height+60}
                .onAppear{
                    if let last=s.messages.last,(last.reply?.count ?? 0)>650{proxy.scrollTo(last.id,anchor:.top)}
                    else{proxy.scrollTo("end",anchor:.bottom)}
                }
                .onChange(of:bounds.size.height){_,_ in if !readingEarlier{proxy.scrollTo("end",anchor:.bottom)}}
                .onChange(of:s.messages.count){_,_ in proxy.scrollTo("end",anchor:.bottom)}
                .onChange(of:s.partial){_,_ in if !readingEarlier{proxy.scrollTo("end",anchor:.bottom)}}
                .onChange(of:s.speaking){_,busy in
                    if !busy && !readingEarlier,let last=s.messages.last{
                        if (last.reply?.count ?? 0)>650{proxy.scrollTo(last.id,anchor:.top)}
                        else{proxy.scrollTo("end",anchor:.bottom)}
                    }
                }
                .overlay(alignment:.bottom){
                    if readingEarlier{
                        Button{withAnimation(motion){proxy.scrollTo("end",anchor:.bottom)}}label:{
                            symbol("arrow.down",13,.medium).frame(width:31,height:31).background(.regularMaterial,in:Circle())
                                .overlay(Circle().stroke(ink.opacity(0.13))).shadow(radius:4)
                        }.buttonStyle(.plain).accessibilityLabel("Jump to latest reply").help("Jump to latest reply").padding(.bottom,9)
                    }
                }
            }
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            header
            rule()
            if s.messages.isEmpty{
                ChatStart(s:s,blocked:blocked,choose:{text in s.question=text;writing=true},account:{account=true})
            }else{conversation}
            if s.interactive{
                Button{hub.visibleTerminal=true;s.activateShell(s.agentShell?.id)}label:{
                    Label("Continue in \(s.client) terminal",systemImage:"terminal")
                }.controlSize(.large).frame(maxWidth:.infinity).padding(18)
            }else{composer}
        }.background(paper).foregroundStyle(ink)
        .sheet(isPresented:$s.toolSheet){ToolShelf(s:s).environmentObject(hub)}
        .sheet(isPresented:$account){AccountSheet(name:s.provider).environmentObject(hub)}
        .alert("Send to \(s.provider)?",isPresented:$confirm){
            Button("Cancel",role:.cancel){}
            Button("Send"){if valid{if !hub.settings.trusted.contains(s.provider){hub.settings.trusted.append(s.provider)};hub.send(s)}}
        }message:{Text("Send the supported task text and selected attachments to \(s.provider). This can use paid quota. Studio and the provider save this conversation. Future sends in this project use its permissions. "+s.attachments.notice)}
        .alert("Clear this task’s local chat?",isPresented:$erase){
            Button("Cancel",role:.cancel){}
            Button("Clear",role:.destructive){s.saved.messages=[];s.saved.threads=[:];hub.sync()}
        }message:{Text("This keeps the original task brief, files and provider records.")}
    }
    var placeholder:String{
        if !s.messages.isEmpty{return "Ask a follow-up…"}
        switch s.mode{
        case .ask:return "Ask about "+hub.projectName+"…"
        case .assist:return "Describe an edit to review…"
        case .agent:return "What should we change?"
        case .autopilot:return "Describe a change to build and test…"
        }
    }
    var editor:some View{
        Text(verbatim:s.question+"\u{200B}").fixedSize(horizontal:false,vertical:true)
                .frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,5).hidden().accessibilityHidden(true)
            .frame(minHeight:45,maxHeight:130,alignment:.topLeading)
            .fixedSize(horizontal:false,vertical:true)
            .overlay(alignment:.topLeading){
                TextEditor(text:$s.question).focused($writing).scrollContentBackground(.hidden)
                    .accessibilityLabel("Message "+s.provider).tint(blue)
                    .overlay(alignment:.topLeading){
                        if s.question.isEmpty{
                            Text(verbatim:placeholder).lineLimit(2).foregroundStyle(muted)
                                .padding(.horizontal,5).allowsHitTesting(false)
                        }
                    }
            }.font(.system(size:14)).lineSpacing(3)
    }
    var sendButton:some View{
        Group{
            if s.speaking{
                Button{s.cancelRequest()}label:{
                    symbol("stop.fill",11).frame(width:30,height:30).foregroundStyle(paper).background(ink,in:Circle())
                }.accessibilityLabel("Stop this request").help("Stop this request")
            }else{
                Button{if !hub.settings.trusted.contains(s.provider) || !s.attachments.isEmpty{confirm=true}else{hub.send(s)}}label:{
                    symbol("arrow.up",15,.bold).frame(width:30,height:30)
                        .foregroundStyle(valid ? paper:muted).background(valid ? blue:studioHighlight,in:Circle())
                        .overlay(Circle().strokeBorder(ink.opacity(0.07)))
                }.keyboardShortcut(.return,modifiers:.command).disabled(!valid).help("Send  ⌘Return").accessibilityLabel("Send prompt")
            }
        }.buttonStyle(.plain).animation(motion,value:valid)
    }
    var composer:some View{
        VStack(alignment:.leading,spacing:9){
            if let request=s.request{
                ApprovalPanel(session:s,request:request)
            }
            if !s.proposals.isEmpty{
                Button{s.showProposal=true}label:{
                    HStack(spacing:9){
                        symbol("doc.text.magnifyingglass",14)
                        Text(s.proposals.count==1 ? "Review proposed change":"Review \(s.proposals.count) proposed changes")
                        Spacer();symbol("chevron.left",10)
                    }.font(.system(size:13,weight:.medium)).foregroundStyle(blue).padding(.horizontal,10).frame(height:33).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if s.dirty{Text("Save or discard your file edits first.").foregroundStyle(gold)}
            else if hub.inBatch || hub.checking{Text("You can draft a follow-up while the run finishes.").foregroundStyle(muted)}
            else if s.question.utf8.count>12000{Text("Shorten your message to 12 KB.").foregroundStyle(gold)}
            VStack(alignment:.leading,spacing:9){
                if s.request==nil{ContextStatus(s:s)}
                AttachTray(items:$s.attachments,warning:$s.fileWarning)
                if s.request==nil{editor}
                HStack(spacing:5){
                    AttachButton(items:$s.attachments,warning:$s.fileWarning)
                    ContextMenuButton(s:s).disabled(blocked)
                    ModeControl(mode:Binding(get:{s.mode},set:{s.mode=$0;hub.sync()})).disabled(blocked)
                    Tool("slider.horizontal.3","Project permissions"){hub.permissionsOpen=true}.disabled(blocked)
                    Spacer(minLength:0)
                    if valid{Text("⌘↩").font(.system(size:11,weight:.medium)).foregroundStyle(muted).accessibilityHidden(true)}
                    sendButton
                }.font(.system(size:12,weight:.medium))
            }.padding(.horizontal,11).padding(.top,15).padding(.bottom,10)
            .background(LinearGradient(colors:[StudioPalette.current.light ? studioPanel : subtle,studioPanel],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:17,style:.continuous))
            .overlay(RoundedRectangle(cornerRadius:17,style:.continuous).strokeBorder(
                LinearGradient(colors:writing ? [blue.opacity(0.65),blue.opacity(0.32)]:[ink.opacity(0.20),ink.opacity(0.10)],startPoint:.top,endPoint:.bottom)))
            .shadow(color:.black.opacity(StudioPalette.current.light ? 0.07:0.18),radius:6,y:3)
            .animation(motion,value:writing).acceptFiles($s.attachments,$s.fileWarning)
            HStack(spacing:8){
                ModelControls(provider:s.provider,session:s).id(s.provider).disabled(blocked)
                Spacer(minLength:0)
                if s.thread(s.provider) != nil{symbol("link",11).foregroundStyle(teal).help("Continuing the saved provider session")}
            }.foregroundStyle(muted).padding(.horizontal,6).frame(height:21)
        }.font(.callout).padding(.horizontal,14).padding(.bottom,12).padding(.top,7)
    }
}
private struct ChatBottom:PreferenceKey{
    static let defaultValue:CGFloat=0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat){value=nextValue()}
}
