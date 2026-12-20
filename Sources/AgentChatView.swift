#if OLONGHON_WORKSPACE
import SwiftUI

struct AgentChatView:View {
    let scope:AgentChats.Scope
    let client: InvestigationClient.Kind
    let blocked:Bool
    let hint:String
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject private var chats=AgentChats.shared
    @ObservedObject private var model=WorkspaceInvestigation.shared
    @State private var browsing=false
    @State private var filter=""
    @State private var deleting:AgentChat?
    @State private var renaming:AgentChat?
    @State private var replacement=""
    @FocusState private var focused:Bool
    private var current:AgentChat? { chats.current(scope) }

    var body: some View {
        VStack(alignment:.leading,spacing:0) {
            tabBar
            if let chat=current {
                transcript(chat).id(chat.id)
                compose(chat).id(chat.id)
            }
        }.task(id:scope) { chats.prepare(scope) }
        .alert("Delete this chat?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting=nil}}),presenting:deleting) { chat in
            Button("Cancel",role:.cancel){}
            Button("Delete",role:.destructive){ chats.close(chat.id,delete:true) }
        } message: { chat in Text("Remove “\(chat.label)” from this Mac? Activity records and any provider copies are separate.") }
        .alert("Rename chat",isPresented:Binding(get:{renaming != nil},set:{if !$0 {renaming=nil}}),presenting:renaming) { chat in
            TextField("Name",text:$replacement)
            Button("Cancel",role:.cancel){}
            Button("Save"){ chats.rename(chat.id,replacement) }
        }
    }

    private var tabBar:some View {
        HStack(spacing:10) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal,showsIndicators:false) {
                    HStack(spacing:6) {
                        ForEach(chats.tabs(scope)) { chat in
                            let selected = chat.id==current?.id
                            HStack(spacing:6) {
                                Button { chats.select(chat.id) } label:{
                                    HStack(spacing:6) {
                                        if model.sessions[chat.id] != nil {ProgressView().controlSize(.mini)}
                                        Text(verbatim:chat.label).lineLimit(1).frame(maxWidth:150)
                                    }.fontWeight(selected ? .semibold:.regular)
                                }.help(chat.label+" · "+chat.number)
                                if model.sessions[chat.id]==nil {
                                    Button { chats.close(chat.id) } label:{ Image(systemName:"xmark").font(.caption) }
                                        .help("Close tab").accessibilityLabel("Close "+chat.label)
                                }
                            }.padding(.horizontal,10).frame(height:30)
                                .foregroundStyle(selected ? Ink.white:Ink.quiet)
                                .background(selected ? Ink.subtle:Color.clear,in:RoundedRectangle(cornerRadius:7))
                                .id(chat.id)
                        }
                    }
                }.onChange(of:current?.id) { _,id in if let id {proxy.scrollTo(id)} }
            }
            Button { chats.create(scope);focused=true } label:{Image(systemName:"plus")}
                .help("New chat").accessibilityLabel("New chat").accessibilityIdentifier("agents.newChat")
            Button { filter="";browsing=true } label:{Image(systemName:"clock.arrow.circlepath")}
                .help("Chat history").accessibilityLabel("Chat history")
                .popover(isPresented:$browsing) { history }
            if let chat=current {
                Menu {
                    Button("Rename…"){ replacement=chat.label; renaming=chat }.disabled(model.sessions[chat.id] != nil)
                    if !chats.saved.contains(chat.id) {
                        Button("Save encrypted history on this Mac"){ chats.save(chat.id) }
                    }
                    Button("Delete chat…",role:.destructive){ deleting=chat }.disabled(model.sessions[chat.id] != nil)
                } label:{ Image(systemName:"ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().help("Chat options")
            }
        }.buttonStyle(.plain).padding(.vertical,12).overlay(alignment:.bottom){Divider()}
    }
    private var history:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Chat history").font(.headline)
            TextField("Search this project · "+scope.client,text:$filter)
            ScrollView {
                LazyVStack(alignment:.leading,spacing:12) {
                    ForEach(chats.list(scope).filter { c in
                        filter.isEmpty || c.label.localizedCaseInsensitiveContains(filter) ||
                            c.turns.contains { $0.question.localizedCaseInsensitiveContains(filter) || ($0.answer ?? "").localizedCaseInsensitiveContains(filter) }
                    }) { chat in
                        HStack {
                            Button { chats.select(chat.id); browsing=false } label:{
                                VStack(alignment:.leading,spacing:3) {
                                    Text(verbatim:chat.label).lineLimit(1)
                                    Text((chats.saved.contains(chat.id) ? "Saved":"Temporary")+" · "+chat.number+" · \(chat.turns.count) requests").foregroundStyle(Ink.quiet).font(.caption)
                                }.frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())
                            }
                            Button { browsing=false;deleting=chat } label:{Image(systemName:"trash")}
                                .disabled(model.sessions[chat.id] != nil).accessibilityLabel("Delete "+chat.label)
                        }.buttonStyle(.plain)
                    }
                }
            }
            Text("Temporary chats disappear when Shurongo quits. Saved chats stay encrypted on this Mac. Drafts are never saved to disk.").font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }.padding(18).frame(width:360,height:370)
    }
    private func transcript(_ chat:AgentChat)->some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:22) {
                    if chat.turns.isEmpty && model.sessions[chat.id]==nil {
                        VStack(alignment:.leading,spacing:9){
                            Text("Ask "+scope.client).font(.title2.weight(.semibold))
                            Text("Use a new tab for each issue. Open Access to review connections and permissions.").foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                        }.padding(.top,28)
                    }
                    ForEach(chat.turns) { turn in
                        request(turn.question)
                        VStack(alignment:.leading,spacing:12) {
                            if turn.record.outcome=="Discussion only" {
                                Label("Earlier messages only · No live check",systemImage:"text.bubble")
                                    .font(.callout).foregroundStyle(Ink.quiet)
                                Text(verbatim:turn.answer ?? "").fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
                            } else {
                                InvestigationResult(row:turn.record,answer:turn.answer)
                            }
                            HStack {
                                Text(turn.record.date,style:.date).foregroundStyle(Ink.quiet)
                                Button("View in Activity log"){tabs.openAgentLog(run:turn.id)}.foregroundStyle(Ink.mint)
                                Spacer()
                                Button("Use as draft"){chats.drafts[chat.id]=turn.question;focused=true}.disabled(!(chats.drafts[chat.id] ?? "").isEmpty)
                            }.font(.callout).buttonStyle(.plain)
                        }
                        Divider()
                    }
                    if let active=model.sessions[chat.id] {
                        if let query=active.lastQuestion {request(query)}
                        HStack { ProgressView().controlSize(.small);Text(active.state).foregroundStyle(Ink.quiet) }
                    }
                    Color.clear.frame(height:1).id("latest")
                }.padding(.vertical,16).padding(.horizontal,2).frame(maxWidth:.infinity,alignment:.leading)
            }.defaultScrollAnchor(chat.turns.isEmpty ? .top:.bottom)
            .onChange(of:chat.turns.count){_,_ in proxy.scrollTo("latest",anchor:.bottom)}
            .onChange(of:model.sessions[chat.id] != nil){_,_ in proxy.scrollTo("latest",anchor:.bottom)}
        }
    }
    private func request(_ q:String)->some View {
        Text(verbatim:q).fixedSize(horizontal:false,vertical:true).textSelection(.enabled)
            .padding(13).background(Ink.subtle,in:RoundedRectangle(cornerRadius:12))
            .frame(maxWidth:.infinity,alignment:.trailing).padding(.leading,24)
    }
    private func compose(_ chat:AgentChat)->some View {
        let id=chat.id
        let draft=Binding(get:{chats.drafts[id] ?? ""},set:{chats.drafts[id]=$0})
        let idle=model.sessions[id]==nil
        let available=model.available(tabs.workspaceID)
        let canSend=idle && available && !blocked && InvestigationPlan.validQuestion(draft.wrappedValue)
        let send={if canSend {model.send(id,client:client,in:tabs)}}
        return VStack(alignment:.leading,spacing:9) {
            if let error=chats.error { HStack {Text(error).foregroundStyle(Ink.warning); Button("Dismiss"){chats.error=nil} } }
            HStack {
                Text((chats.saved.contains(id) ? "Saved on Mac":"Temporary")+" · "+chat.number)
                    .help("Temporary chats are cleared on quit. Save a chat from its menu to keep it encrypted on this Mac.")
                Spacer()
                if !chat.turns.isEmpty {
                    Toggle("Include recent messages",isOn:Binding(get:{chats.includeHistory[id] ?? true},set:{chats.includeHistory[id]=$0}))
                        .help("Send up to eight completed exchanges to "+scope.client+" with your next message.")
                }
            }.font(.callout).foregroundStyle(Ink.quiet)
            HStack(alignment:.bottom,spacing:8) {
                TextField("Message "+scope.client,text:draft,axis:.vertical).lineLimit(2...6)
                    .font(.system(size:14)).textFieldStyle(.plain).focused($focused)
                    .accessibilityIdentifier("agents.question").onSubmit(send)
                Button(action:send){ Image(systemName:"arrow.up.circle.fill").font(.system(size:26)) }
                    .buttonStyle(.plain).disabled(!canSend).keyboardShortcut(.return,modifiers:.command)
                    .accessibilityLabel("Send message").help("Send (⌘Return)")
            }.padding(12).background(Ink.panel,in:RoundedRectangle(cornerRadius:12))
                .overlay{RoundedRectangle(cornerRadius:12).strokeBorder(focused ? Ink.mint:Ink.line)}
            Text(draft.wrappedValue.utf8.count>1000 ? "Shorten this message to 1,000 bytes." : !idle ? "This chat is running. Write a draft or open a new tab." : !available ? "Up to four chats can run together in one workspace." : hint)
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }.padding(.bottom,17)
    }
}
#endif
