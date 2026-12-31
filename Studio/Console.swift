import AppKit
import SwiftUI

extension Hub{
    func newShell(_ profile:ShellProfile? = nil){
        guard let s=active else{return}
        visibleTerminal=true
        s.start("Terminal",profile:profile)
        s.activateShell(s.selectedShell)
    }
}
struct Console:View{
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Namespace private var highlight
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    @State private var closing:Session.Shell?
    @State private var hover:UUID?
    @State private var handle:UUID?
    @State private var renaming:Session.Shell?
    @State private var name=""
    func rename(_ item:Session.Shell){name=item.label;renaming=item}
    func close(_ item:Session.Shell){
        s.closeShell(item.id)
        if s.shells.isEmpty{hub.visibleTerminal=false}
    }
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var choosingPersonal=false
    private var current:ShellProfile {s.defaultProfile}
    private func choose(_ profile:ShellProfile,asDefault:Bool=false){
        if profile == .personal && asDefault {
            choosingPersonal=true
        } else if asDefault {
            UserDefaults.standard.set(profile.rawValue,forKey:s.profileKey)
            s.objectWillChange.send()
        } else {
            hub.newShell(profile)
        }
    }
    private func requestClose(_ item:Session.Shell){
        if item.running{closing=item}else{close(item)}
    }
    private func chip(_ item:Session.Shell,moving:Bool)->some View{
        let on=s.selectedShell==item.id && !s.activity
        let over=hover==item.id
        let glyph=item.running ? item.badge : "stop.fill"
        let grip=s.shells.count>1 && (handle==item.id || moving)
        return HStack(spacing:0){
            Button{s.activateShell(item.id)}label:{
                HStack(spacing:7){
                    TerminalBadge(symbol:glyph,active:on || over,grip:grip,dragging:moving)
                        .scaleEffect(0.86)
                        .saturation(on || over || moving ? 1:0.32)
                        .opacity(on || over || moving ? 1:0.78)
                        .frame(width:21,height:26).contentShape(Rectangle())
                        .onHover{if $0{handle=item.id}else if handle==item.id{handle=nil}}
                    Text(verbatim:item.label).lineLimit(1).truncationMode(.middle)
                        .font(.system(size:12.5,weight:.medium))
                        .foregroundStyle(on || over || moving ? ink:muted)
                }.frame(maxWidth:.infinity,alignment:.leading)
                    .padding(.leading,10).frame(height:28).contentShape(Rectangle())
            }.help(item.label+" · "+(item.running ? "Double-click to rename":"Exited")+"\n"+s.dir.path)
            .accessibilityAddTraits(on ? .isSelected:[])
            Button{requestClose(item)}label:{
                symbol("xmark",9,.semibold).frame(width:20,height:24).contentShape(Rectangle())
            }.foregroundStyle(muted)
                .opacity((over && !moving) || contrast == .increased ? 1:0)
                .accessibilityLabel("Close "+item.label).help("Close "+item.label)
        }.padding(.trailing,3).buttonStyle(.plain)
        .background {
            if on || moving {
                let surface=WorkspaceSelection(radius:10,lifted:moving)
                    .overlay(RoundedRectangle(cornerRadius:10,style:.continuous)
                        .strokeBorder(LinearGradient(colors:[.white.opacity(StudioPalette.current.light ? 0.6:0.11),.clear],
                            startPoint:.top,endPoint:.center),lineWidth:0.75).padding(0.75))
                if reduced || moving {surface}
                else {surface.matchedGeometryEffect(id:"active-shell",in:highlight)}
            } else if over {
                RoundedRectangle(cornerRadius:10,style:.continuous).fill(ink.opacity(0.055))
            }
        }
        .padding(.horizontal,2)
        .animation(reduced ? nil:.easeOut(duration:0.12),value:over)
        .onHover{if $0{hover=item.id}else if hover==item.id{hover=nil}}
        .contextMenu{
            Button("Rename terminal…"){rename(item)}
            Button("Move left"){s.moveShell(item.id,by:-1)}.disabled(s.shells.first?.id==item.id)
            Button("Move right"){s.moveShell(item.id,by:1)}.disabled(s.shells.last?.id==item.id)
            Divider()
            Button("New terminal"){hub.newShell()}
            Button("Close terminal…"){requestClose(item)}
        }
    }
    private var shellTabs:some View{
        let items=s.shells
        let longest=items.map{$0.label.count}.max() ?? 0
        let width=min(178,max(106,CGFloat(longest)*7+69))
        return StudioTabStrip(ids:items.map{$0.id.uuidString},current:s.selectedShell?.uuidString,stride:width,
            select:{ i,clicks in
                if clicks==2 {rename(items[i])} else {s.activateShell(items[i].id)}
            },reorder:{from,to in s.moveShell(items[from].id,by:to-from)}){i,moving in
                chip(items[i],moving:moving)
            }
    }
    private var profiles:some View {
        Menu {
            Button("New My Zsh (login)") {choose(.personal)}
                .help("Load your login files, prompt, plugins and history in this worktree")
            ForEach(ShellProfile.available.filter{$0 != .personal}){profile in
                Button("New "+profile.label){choose(profile)}
            }
            Menu("Default for this project"){
                ForEach(ShellProfile.available){profile in
                    Button{choose(profile,asDefault:true)}label:{
                        if current==profile {Label(profile.label,systemImage:"checkmark")}
                        else {Text(profile.label)}
                    }
                }
            }
            Divider()
            if let active=s.shells.first(where:{$0.id==s.selectedShell}){
                Button("Rename terminal…"){rename(active)}
                Button("Close terminal…"){requestClose(active)}
            }
            Button("New AI terminal session…"){hub.setupFlow = .interactive;hub.creating=true}.disabled(hub.inBatch || hub.chatting)
            Button(s.activity ? "Show terminal":"Session activity"){s.activity.toggle()}
            Button("Terminal settings…"){openWindow(id:"terminal-settings")}
        } label:{symbol("chevron.down",10).foregroundStyle(muted).frame(width:18,height:26)}
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("Shell profiles and terminal options").help("Shell profiles and terminal options")
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:3){
                shellTabs
                if s.activity {
                    Tool("terminal","Return to terminal"){s.activity=false}
                }
                HStack(spacing:0) {
                    Tool("plus","New "+current.label+" terminal  ⌃⇧\u{60}"){hub.newShell()}
                    profiles
                }
                Rectangle().fill(edge).frame(width:1,height:14).padding(.horizontal,4)
                Tool(hub.expandedTerminal ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right",
                     hub.expandedTerminal ? "Restore editor":"Maximize terminal"){
                    hub.expandedTerminal.toggle()
                }
                Tool("chevron.down","Hide terminal  ⌃\u{60}"){hub.visibleTerminal=false}
            }.padding(.leading,13).padding(.trailing,8).frame(height:47).background(paper)
            if s.activity{
                ScrollView{LazyVStack(spacing:0){
                    ForEach(Array(s.saved.activity.enumerated()),id:\.offset){_,a in
                        HStack{Text(a.time,style:.time).foregroundStyle(muted).frame(width:100,alignment:.leading);Text(a.action).foregroundStyle(teal);Text(a.path).foregroundStyle(ink);Spacer()}.font(mono()).padding(.vertical,6)
                    }
                }.padding(14)}
            }else if let term=s.terminal{
                TermSurface(v:term).id(ObjectIdentifier(term)).padding(.horizontal,16).padding(.top,4).padding(.bottom,10)
            }else{
                Button{hub.newShell()}label:{Label("New terminal",systemImage:"plus")}.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }.background(paper)
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("Shurongo.terminalSettingsChanged"))){_ in
            s.shells.forEach{$0.view.applyTerminalPreferences()}
        }
        .alert("Use your login shell in "+hub.projectName+"?",isPresented:$choosingPersonal){
            Button("Cancel",role:.cancel){}
            Button("Use My Zsh"){
                UserDefaults.standard.set(ShellProfile.personal.rawValue,forKey:s.profileKey)
                s.objectWillChange.send()
            }
        }message:{Text("New local terminals in this project will load your Zsh startup files, plugins and history. Only enable this for projects you trust. Existing terminals stay open.")}
        .alert("Rename terminal",isPresented:Binding(get:{renaming != nil},set:{if !$0{renaming=nil}}),presenting:renaming){item in
            TextField("Terminal name",text:$name)
            Button("Cancel",role:.cancel){}
            Button("Rename"){s.renameShell(item.id,to:name)}.disabled(name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
        }
        .alert("Close "+(closing?.label ?? "terminal")+"?",isPresented:Binding(get:{closing != nil},set:{if !$0{closing=nil}}),presenting:closing){item in
            Button("Cancel",role:.cancel){}
            Button("Close terminal",role:.destructive){close(item)}
        }message:{_ in Text("This stops its running process. Hide the panel to keep it running.")}
    }
}
