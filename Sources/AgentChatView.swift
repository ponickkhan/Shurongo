#if OLONGHON_WORKSPACE
import SwiftUI

struct AgentChatView:View {
    let scope:AgentChats.Scope
    let client: InvestigationClient.Kind
    let blocked:Bool
    let hint:String
    let starterHosts:[ResourceHost]
    @EnvironmentObject private var tabs:Tabs
    @ObservedObject private var chats=AgentChats.shared
    @ObservedObject private var model=WorkspaceInvestigation.shared
    @State private var browsing=false
    @State private var filter=""
    @State private var savedOnly=false
    @State private var destination:UUID?
    @State private var preview=false
    private func openHistory() { filter=""; savedOnly=false; browsing=true }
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
        .onChange(of:current?.id) { _,_ in preview=false }
        .onChange(of:scope) { _,_ in browsing=false; filter=""; destination=nil; renaming=nil; deleting=nil }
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
            Button { openHistory() } label:{Image(systemName:"clock.arrow.circlepath")}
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
        let query=filter.trimmingCharacters(in:.whitespacesAndNewlines)
        let results=chats.history(scope,savedOnly:savedOnly,query:query)
        return VStack(alignment:.leading,spacing:12) {
            HStack {
                Text("Chat history").font(.headline)
                Spacer()
                Picker("Filter",selection:$savedOnly) {
                    Text("All").tag(false)
                    Text("Saved").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            HStack {
                Image(systemName:"magnifyingglass").foregroundStyle(Ink.quiet)
                TextField("Search "+scope.client+" chats in this project",text:$filter).textFieldStyle(.plain)
                if !filter.isEmpty {
                    Button { filter="" } label:{Image(systemName:"xmark.circle.fill")}
                        .buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(8).background(Ink.subtle,in:RoundedRectangle(cornerRadius:7))
            if results.isEmpty {
                Text(!query.isEmpty ? "No matching chats" : savedOnly ? "No saved chats yet" : "No conversations yet")
                    .foregroundStyle(Ink.quiet).frame(maxWidth:.infinity,maxHeight:.infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:3) {
                        ForEach(results) { chat in
                            historyRow(chat,match:chat.matchingTurn(query),manage:true)
                        }
                    }
                }
            }
            Divider()
            Text("Saved chats stay encrypted on this Mac. Temporary chats and unsent drafts disappear when you quit.")
                .font(.callout).foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
        }.padding(18).frame(width:390,height:420)
    }

    private func historyRow(_ chat:AgentChat,match:AgentTurn?=nil,manage:Bool=false)->some View {
        let saved=chats.saved.contains(chat.id)
        return HStack(spacing:10) {
            Button {
                browsing=false
                destination=match?.id
                chats.reopen(chat.id,in:scope)
            } label:{
                HStack(spacing:10) {
                    Image(systemName:saved ? "lock" : "bubble.left").frame(width:16)
                        .foregroundStyle(Ink.quiet).accessibilityLabel(saved ? "Saved" : "Temporary")
                    VStack(alignment:.leading,spacing:3) {
                        Text(verbatim:chat.label).fontWeight(.medium).lineLimit(1)
                        Text(verbatim:match?.question ?? (chat.turns.isEmpty && !saved ? "Unsent draft" : chat.requestCount))
                            .foregroundStyle(Ink.quiet).font(.callout).lineLimit(1)
                    }
                    Spacer(minLength:4)
                    if let date=match?.record.date ?? chat.turns.last?.record.date {
                        ChatTime(date:date)
                    }
                }.contentShape(Rectangle())
            }.help(match == nil ? "Open chat" : "Open matching exchange")
            if manage {
                Button { browsing=false;deleting=chat } label:{Image(systemName:"trash")}
                    .disabled(model.sessions[chat.id] != nil).accessibilityLabel("Delete "+chat.label).foregroundStyle(Ink.quiet)
            }
        }.buttonStyle(.plain).padding(8)
            .background(current?.id == chat.id ? Ink.subtle : Color.clear,in:RoundedRectangle(cornerRadius:8))
    }

    private var welcome:some View {
        let recent=chats.history(scope).filter { !$0.turns.isEmpty }.prefix(3)
        return VStack(alignment:.leading,spacing:6){
            Text("Ask "+scope.client).font(.title2.weight(.semibold))
            if starterHosts.isEmpty {
                Text("Open Access to check permissions. Open Monitor for live graphs.")
                    .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
            } else if let chat = current, (chats.drafts[chat.id] ?? "").isEmpty {
                Text("Draft a read-only question about a Linux server. Review it before sending.")
                    .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                Menu {
                    ForEach(starterHosts) { server in
                        Button(server.host.title + " · " + server.env.rawValue) {
                            guard chats.drafts[chat.id,default:""].isEmpty,
                                  ResourceCatalog.load(scope.project).hosts.contains(server) else { return }
                            chats.drafts[chat.id] = "Check "+server.env.rawValue+" using only server_metrics on "+server.alias+" once. Which processes are using the most CPU and memory? Make no changes."
                        }
                    }
                } label: {
                    Label("Draft a server health question",systemImage:"waveform.path.ecg")
                }.fixedSize().disabled(blocked).padding(.top,6)
            }
            if !recent.isEmpty {
                HStack {
                    Text("Continue a chat").fontWeight(.semibold)
                    Spacer()
                    Button("View history"){ openHistory() }.buttonStyle(.plain).foregroundStyle(Ink.mint)
                }.padding(.top,18)
                ForEach(recent) { chat in historyRow(chat) }
            }
        }.frame(maxWidth:540,alignment:.leading).padding(.top,16)
    }

    private func transcript(_ chat:AgentChat)->some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment:.leading,spacing:24) {
                    if chat.turns.isEmpty && model.sessions[chat.id]==nil { welcome }
                    ForEach(chat.turns) { turn in
                        VStack(alignment:.leading,spacing:15) {
                            request(turn.question)
                            ChatReply(turn:turn,canReuse:(chats.drafts[chat.id] ?? "").isEmpty) {
                                chats.drafts[chat.id]=turn.question
                                focused=true
                            }
                        }.id(turn.id)
                    }
                    if let active=model.sessions[chat.id] {
                        if let query=active.lastQuestion {request(query)}
                        HStack { ProgressView().controlSize(.small);Text(active.state).foregroundStyle(Ink.quiet) }
                    }
                    Color.clear.frame(height:1).id("latest")
                }.padding(.top,18).padding(.horizontal,2).frame(maxWidth:.infinity,alignment:.leading)
            }.onAppear {
                if destination == nil && !chat.turns.isEmpty { proxy.scrollTo("latest",anchor:.bottom) }
            }
            .onChange(of:destination,initial:true){_,target in
                if let target,chat.turns.contains(where:{$0.id==target}) {
                    proxy.scrollTo(target,anchor:.top)
                    destination=nil
                }
            }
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
        let useContext=Binding(get:{chats.includeHistory[id] ?? true},set:{chats.includeHistory[id]=$0})
        let idle=model.sessions[id]==nil
        let available=model.available(tabs.workspaceID)
        let canSend=idle && available && !blocked && InvestigationPlan.validQuestion(draft.wrappedValue)
        let send={if canSend {model.send(id,client:client,in:tabs)}}
        return VStack(alignment:.leading,spacing:9) {
            if let error=chats.error { HStack {Text(error).foregroundStyle(Ink.warning); Button("Dismiss"){chats.error=nil} } }
            HStack {
                if chats.saved.contains(id) {
                    Label("Saved on Mac",systemImage:"lock").help("Encrypted on this Mac · "+chat.number)
                } else {
                    Button { chats.save(id) } label:{ Label("Save chat",systemImage:"square.and.arrow.down") }
                        .buttonStyle(.plain).help("This temporary chat disappears on quit. Save it encrypted on this Mac.")
                }
                Spacer(minLength:4)
                if !idle { Text(chat.number).monospacedDigit() }
                if !chat.turns.isEmpty {
                    Toggle("Include history",isOn:useContext)
                        .help("Include up to eight earlier exchanges from this chat. This does not change tool permissions.")
                    Button { preview=true } label:{ Image(systemName:"info.circle") }
                        .buttonStyle(.plain).disabled(!useContext.wrappedValue)
                        .accessibilityLabel("Preview included history").help("Preview included history")
                        .popover(isPresented:$preview){ ChatContextPreview(chat:chat) }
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

private struct ChatTime: View {
    let date:Date
    var body:some View {
        Text(date.formatted(date:Calendar.current.isDateInToday(date) ? .omitted : .abbreviated,time:.shortened))
            .font(.callout).foregroundStyle(Ink.quiet).fixedSize()
    }
}

private struct ChatReply: View {
    let turn:AgentTurn
    let canReuse:Bool
    let reuse:()->Void
    @EnvironmentObject private var tabs:Tabs
    @State private var details=false
    @State private var copied=false
    private var row:InvestigationRecord { turn.record }
    private var discussion:Bool { row.outcome=="Discussion only" }

    var body:some View {
        VStack(alignment:.leading,spacing:10) {
            HStack(alignment:.firstTextBaseline,spacing:7) {
                Button { details.toggle() } label:{
                    HStack(alignment:.firstTextBaseline,spacing:6) {
                        Image(systemName:discussion ? "text.bubble" : row.icon)
                            .foregroundStyle(discussion ? Ink.quiet : row.tint)
                        Text(turn.sourceTitle).fontWeight(.medium).fixedSize(horizontal:false,vertical:true)
                            .foregroundStyle(discussion || row.outcome=="Completed" ? Ink.quiet : row.tint)
                        Image(systemName:"chevron.down").font(.caption2).foregroundStyle(Ink.quiet)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("View request details").accessibilityHint("Show request details")
                    .popover(isPresented:$details) { requestDetails }
                Spacer(minLength:2)
                ChatTime(date:row.date)
            }.font(.callout)
            // Treat replies as untrusted plain text, including links and commands.
            Text(verbatim:turn.answer ?? row.explanation).font(.system(size:14))
                .lineSpacing(3).textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:16) {
                if let answer=turn.answer {
                    Button {
                        let board=NSPasteboard.general
                        board.clearContents()
                        copied=board.setString(answer,forType:.string)
                    } label:{ Label(copied ? "Copied":"Copy",systemImage:copied ? "checkmark":"doc.on.doc") }
                        .help("Copy answer").task(id:copied) {
                            if copied { try? await Task.sleep(for:.seconds(2)); copied=false }
                        }
                }
                Button(action:reuse){Label("Use as draft",systemImage:"arrow.uturn.backward")}
                    .disabled(!canReuse).help(canReuse ? "Edit the question before sending" : "Clear your current draft first")
                Spacer(minLength:0)
                Button { tabs.openAgentLog(run:turn.id) } label:{Label("Activity",systemImage:"list.bullet.rectangle")}
                    .help("View in Activity log")
            }.font(.callout).buttonStyle(.plain).foregroundStyle(Ink.quiet)
        }
    }

    private var requestDetails:some View {
        VStack(alignment:.leading,spacing:10) {
            Text(row.outcome).font(.headline)
            Text(row.date.formatted()).foregroundStyle(Ink.quiet)
            if discussion {
                Text("This reply used chat context. No project tool was called.")
            } else {
                if let mode=row.mode { Text(mode) }
                if row.confirmedClosed { Label("Access closed",systemImage:"lock") }
                if !row.reads.isEmpty {
                    Text(row.summary)
                    ScrollView {
                        Text(verbatim:row.reads.joined(separator:"\n")).font(.system(.callout,design:.monospaced))
                            .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                    }.frame(maxHeight:125).fixedSize(horizontal:false,vertical:true)
                }
            }
            Button("View in Activity log"){details=false;tabs.openAgentLog(run:turn.id)}
        }.padding(16).frame(width:320,alignment:.leading)
    }
}

private struct ChatContextPreview:View {
    let chat:AgentChat
    var body:some View {
        let items=chat.exchanges()
        VStack(alignment:.leading,spacing:10) {
            Text("Included with your next message").font(.headline)
            if items.isEmpty {
                Text("No earlier messages qualify.").foregroundStyle(Ink.quiet)
            } else {
                Text("Only these excerpts go to "+chat.client+" as chat history. Project permissions still apply.")
                    .foregroundStyle(Ink.quiet).fixedSize(horizontal:false,vertical:true)
                ScrollView {
                    VStack(alignment:.leading,spacing:12) {
                        ForEach(items.indices,id:\.self) { index in
                            let item=items[index]
                            Divider()
                            HStack {
                                Text(item.mode=="Discussion only" ? "From chat" : "Completed")
                                Spacer()
                                if let date=ISO8601DateFormatter().date(from:item.at) { ChatTime(date:date) }
                            }.foregroundStyle(Ink.quiet).font(.callout)
                            Text(verbatim:item.question).fontWeight(.medium)
                            Text(verbatim:item.answer)
                        }
                    }.textSelection(.enabled).fixedSize(horizontal:false,vertical:true)
                }.frame(height:280)
            }
        }.padding(16).frame(width:375,alignment:.leading)
    }
}
#endif
