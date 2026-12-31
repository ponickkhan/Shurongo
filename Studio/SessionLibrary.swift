import SwiftUI
import AppKit

enum SessionTitle{
    static func from(_ prompt:String)->String{
        var line=prompt.split(whereSeparator:{$0.isNewline}).first.map(String.init) ?? ""
        for mark in [" — "," – "," - ",": ","? ",". "]{
            if let i=line.range(of:mark),line[..<i.lowerBound].count>=4{line=String(line[..<i.lowerBound])}
        }
        let words=line.split(whereSeparator:{$0.isWhitespace})
        var kept=""
        for word in words.prefix(7){
            if !kept.isEmpty && kept.count+word.count>=36{break}
            kept+=(kept.isEmpty ? "":" ")+word
        }
        return kept.isEmpty ? "New task":String(kept.prefix(48))
    }
}
extension Session {
    var important:Bool{saved.important==true}
    var collection:String{saved.collection ?? ""}
    var displayTitle:String{
        if let custom=saved.customTitle,!custom.isEmpty{return custom}
        if let brief=saved.brief,brief.hasPrefix(saved.info.title){return SessionTitle.from(brief)}
        return saved.info.title
    }
}
extension Hub{
    var collections:[String]{Array(Set(tabs.map(\.collection).filter{!$0.isEmpty})).sorted{$0.localizedStandardCompare($1) == .orderedAscending}}
    func pin(_ s:Session){
        s.saved.pinned.toggle()
        if s.saved.pinned{s.saved.archived=false}
        sync()
    }
    func star(_ s:Session){s.saved.important = !s.important;sync()}
    func organize(_ s:Session,title:String,collection:String){
        let label=String(title.trimmingCharacters(in:.whitespacesAndNewlines).prefix(72))
        let group=String(collection.trimmingCharacters(in:.whitespacesAndNewlines).prefix(36))
        s.saved.customTitle=label.isEmpty ? nil:label
        s.saved.collection=group.isEmpty ? nil:(collections.first{$0.localizedCaseInsensitiveCompare(group) == .orderedSame} ?? group)
        sync()
    }
    func toggleConsole(){
        guard let s=active else{return}
        if visibleTerminal && !s.activity{visibleTerminal=false;return}
        visibleTerminal=true;s.activity=false
        if s.terminal==nil{s.start("Terminal")}
        DispatchQueue.main.async{[weak self,weak s] in
            guard let self,let s,self.visibleTerminal,self.active===s,let view=s.terminal else{return}
            view.window?.makeFirstResponder(view)
        }
    }
}
struct TerminalToggle:View{
    @EnvironmentObject var hub:Hub
    @State private var hover=false
    var body:some View{
        Button{hub.toggleConsole()}label:{
            HStack(spacing:6){
                symbol("terminal",12)
                Text("Terminal").fontWeight(.medium)
                if !hub.visibleTerminal{Text("⌃`").font(mono(11))}
            }.padding(.horizontal,7).frame(height:22)
            .foregroundStyle(hover ? ink:hub.visibleTerminal ? muted:blue)
            .background(ink.opacity(hover ? 0.11:hub.visibleTerminal ? 0:0.07),in:RoundedRectangle(cornerRadius:5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover{hover=$0}.help("Toggle terminal  ⌃`")
    }
}
struct SessionActions:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    var body:some View{
        Button{hub.pin(s)}label:{Label(s.saved.pinned ? "Unpin":"Pin tab",systemImage:s.saved.pinned ? "pin.slash":"pin")}
        Button{hub.star(s)}label:{Label(s.important ? "Remove important mark":"Mark important",systemImage:s.important ? "star.slash":"star")}
        Button{hub.sessionList=false;hub.organizing=s}label:{Label("Rename or group…",systemImage:"pencil")}
        Menu("Move to group"){
            Button("New group…"){hub.sessionList=false;hub.organizing=s}
            if !s.collection.isEmpty{Button("Remove from group"){s.saved.collection=nil;hub.sync()}}
            ForEach(hub.collections,id:\.self){name in
                Button{s.saved.collection=name;hub.sync()}label:{
                    if s.collection==name{Label(name,systemImage:"checkmark")}else{Text(verbatim:name)}
                }
            }
        }
    }
}
struct OrganizeSession:View{
    @EnvironmentObject var hub:Hub
    @Environment(\.dismiss) var dismiss
    @ObservedObject var s:Session
    @State var title=""
    @State var group=""
    var body:some View{
        VStack(alignment:.leading,spacing:14){
            Text("Organize session").font(.title2.bold())
            Text("Name").foregroundStyle(muted)
            TextField("Automatic title",text:$title).onChange(of:title){_,v in if v.count>72{title=String(v.prefix(72))}}
            Text("Group").foregroundStyle(muted)
            HStack{
                TextField("Type a new group or leave blank",text:$group).onChange(of:group){_,v in if v.count>36{group=String(v.prefix(36))}}
                if !hub.collections.isEmpty{Menu("Choose"){ForEach(hub.collections,id:\.self){name in Button(name){group=name}};Button("No group"){group=""}}.fixedSize()}
            }
            HStack{Spacer();Button("Cancel"){dismiss()}.keyboardShortcut(.cancelAction)
                Button("Save"){hub.organize(s,title:title,collection:group);dismiss()}.keyboardShortcut(.defaultAction)}
        }.textFieldStyle(.roundedBorder).padding(22).frame(width:420).background(paper)
        .onAppear{title=s.displayTitle;group=s.collection}
    }
}
struct SessionList:View{
    @EnvironmentObject var hub:Hub
    @Environment(\.dismiss) private var dismiss
    @State private var query=""
    @State private var filter=0
    @State private var collapsed=Set<String>()
    @FocusState private var searching:Bool
    var matches:[Session]{
        hub.tabs.filter{ s in
            guard filter==0 || (filter==1 && s.important) || (filter==2 && s.saved.archived) else{return false}
            return query.isEmpty || [s.currentBranch,s.displayTitle,s.collection,s.saved.brief ?? "",s.saved.chatProvider ?? ""].contains{$0.localizedCaseInsensitiveContains(query)} ||
            s.messages.contains{$0.question.localizedCaseInsensitiveContains(query) || ($0.reply ?? "").localizedCaseInsensitiveContains(query)}
        }
    }
    func select(_ s:Session){
        dismiss();hub.sessionList=false;hub.open(s);hub.chatVisible=true
        if s.interactive{hub.visibleTerminal=true;s.activateShell(s.agentShell?.id)}
    }
    var body:some View{
        let groups=Dictionary(grouping:matches){$0.collection}
        let names=groups.keys.sorted{$0.isEmpty ? false:$1.isEmpty || $0.localizedStandardCompare($1) == .orderedAscending}
        VStack(alignment:.leading,spacing:12){
            HStack{
                Text("Sessions").font(.system(size:16,weight:.semibold));Spacer()
                Tool("square.and.pencil","New session  ⌘T"){dismiss();hub.sessionList=false;hub.setupFlow = .chat;hub.creating=true}
            }
            HStack{
                symbol("magnifyingglass").foregroundStyle(muted)
                TextField("Search chats, groups or branches",text:$query).textFieldStyle(.plain).focused($searching)
                    .onSubmit{if let s=matches.first,matches.count==1{select(s)}}
                if !query.isEmpty{Tool("xmark.circle.fill","Clear search"){query=""}}
            }.padding(.horizontal,10).frame(height:33).background(ink.opacity(0.07),in:RoundedRectangle(cornerRadius:9))
            Picker("Filter",selection:$filter){
                Text("All").tag(0);Text("Important").tag(1);Text("Hidden").tag(2)
            }.labelsHidden().pickerStyle(.segmented)
            ScrollView{
                if names.isEmpty{Text(filter==1 && query.isEmpty ? "Star a session to find it here.":"No matching sessions").foregroundStyle(muted).padding()}
                LazyVStack(alignment:.leading,spacing:4){
                    ForEach(names,id:\.self){group in
                        let rows=groups[group] ?? []
                        let expanded = !collapsed.contains(group) || !query.isEmpty
                        Button{
                            if collapsed.contains(group){collapsed.remove(group)}else{collapsed.insert(group)}
                        }label:{
                            HStack(spacing:6){
                                symbol(expanded ? "chevron.down":"chevron.right",10).frame(width:12)
                                Text(group.isEmpty ? "Ungrouped":group).fontWeight(.semibold).lineLimit(1)
                                Text(String(rows.count)).monospacedDigit();Spacer()
                            }.font(.callout).foregroundStyle(muted).padding(.horizontal,6).frame(height:26).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(!query.isEmpty)
                        if expanded{
                            ForEach(rows.filter{$0.saved.pinned}+rows.filter{!$0.saved.pinned}){s in
                                LibraryRow(s:s){select(s)}
                            }
                        }
                    }
                }
            }
            rule()
            Text("Pin to keep a tab open. Star to find it under Important.").font(.caption).foregroundStyle(muted)
        }.padding(16).frame(width:414,height:461).background(paper).foregroundStyle(ink).onAppear{searching=true}
    }
}
private struct LibraryRow:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let choose:()->Void
    @State private var hover=false
    var body:some View{
        HStack(spacing:2){
            Button(action:choose){
                HStack(spacing:9){
                    Group{
                        if s.speaking{ProgressView().controlSize(.mini)}
                        else if s.unread{Circle().fill(teal).frame(width:7,height:7)}
                        else if let p=s.saved.chatProvider{ClientMark(kind:p,size:17)}
                        else{symbol("terminal")}
                    }.frame(width:20).foregroundStyle(hub.focus==s.id ? teal:muted)
                    VStack(alignment:.leading,spacing:4){
                        Text(s.displayTitle).fontWeight(.medium).lineLimit(1)
                        HStack(spacing:5){
                            if s.saved.archived{Text("Hidden ·")}
                            Text(s.saved.chatProvider ?? s.client)
                            if let last=s.messages.last{Text("·");Text(last.date,style:.relative)}
                            if !s.proposals.isEmpty{Text("· Review").foregroundStyle(blue)}
                        }.font(.caption).lineLimit(1).foregroundStyle(muted)
                    }
                    Spacer(minLength:2)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Button{hub.pin(s)}label:{symbol(s.saved.pinned ? "pin.fill":"pin",12).foregroundStyle(s.saved.pinned ? blue:muted).frame(width:25,height:28).contentShape(Rectangle())}
                .help(s.saved.pinned ? "Unpin":"Pin tab").accessibilityLabel(s.saved.pinned ? "Unpin":"Pin tab")
            Button{hub.star(s)}label:{symbol(s.important ? "star.fill":"star",13).foregroundStyle(s.important ? gold:muted).frame(width:25,height:28).contentShape(Rectangle())}
                .help(s.important ? "Remove important mark":"Mark important").accessibilityLabel(s.important ? "Remove important mark":"Mark important")
            Menu{SessionActions(s:s)}label:{symbol("ellipsis",13).frame(width:23,height:28)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Organize "+s.displayTitle)
        }.buttonStyle(.plain).padding(.horizontal,8).frame(height:52)
            .background(ink.opacity(hub.focus==s.id ? 0.095:hover ? 0.05:0),in:RoundedRectangle(cornerRadius:9))
            .onHover{hover=$0}.contextMenu{SessionActions(s:s)}
    }
}
