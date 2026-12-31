import SwiftUI
import AppKit

struct DocumentPane:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    @State private var moving:Double?
    @State private var syntax=false
    @State private var discard:String?
    @State private var reviewing=false
    var name:String{s.file}
    var group:Int{s.layout.active}
    var current:FileTab?{s.layout.current}
    var multiple:Bool{s.layout.groups.count==2}
    var comparing:Bool{
        s.layout.groups.contains{pane in
            guard let mode=pane.current?.mode else{return false}
            return mode != .source && mode != .reading
        }
    }
    var body:some View{
        VStack(spacing:0){
            GeometryReader{geo in
                let stacked=s.layout.axis == .below || geo.size.width < (comparing ? 1180:470)
                let length=max(1,stacked ? geo.size.height:geo.size.width)
                let minimum=min(0.45,(stacked ? 112.0:212.0)/length)
                let fraction=min(1-minimum,max(minimum,moving ?? s.layout.fraction))
                let first=multiple ? floor((length-1)*fraction):length
                let axis=stacked ? AnyLayout(VStackLayout(spacing:0)):AnyLayout(HStackLayout(spacing:0))
                axis {
                    pane(0).frame(width:stacked ? nil:first,height:stacked ? first:nil).clipped()
                    if multiple {
                        rule(!stacked)
                        pane(1).clipped()
                    }
                }.frame(width:geo.size.width,height:geo.size.height)
                .overlay(alignment:.topLeading){
                    if multiple{
                        Color.clear.frame(width:stacked ? geo.size.width:8,height:stacked ? 8:geo.size.height)
                            .contentShape(Rectangle())
                            .onHover{on in if on{(stacked ? NSCursor.resizeUpDown:NSCursor.resizeLeftRight).push()}else{NSCursor.pop()}}
                            .onTapGesture(count:2){s.editLayout{$0.fraction=0.5}}
                            .gesture(DragGesture(minimumDistance:1,coordinateSpace:.global).onChanged{v in
                                let offset=stacked ? v.translation.height:v.translation.width
                                moving=s.layout.fraction+offset/length
                            }.onEnded{_ in
                                s.editLayout{$0.fraction=fraction};moving=nil
                            })
                            .offset(x:stacked ? 0:first-4,y:stacked ? first-4:0)
                    }
                }
            }
            rule()
            toolbar
        }.background(paper)
        .sheet(item:$s.navigation){item in SymbolBrowser(s:s,request:item)}
        .alert("Discard the unsaved edits?",isPresented:Binding(get:{discard != nil},set:{if !$0{discard=nil}}),presenting:discard){path in
            Button("Keep Editing",role:.cancel){}
            Button("Discard",role:.destructive){s.discardDraft(path)}
        }message:{path in Text(verbatim:path)}
    }
    @ViewBuilder func pane(_ i:Int)->some View{
        if let pane=s.layout.groups[safeGroup:i]{
            VStack(spacing:0){
                FileStrip(s:s,pane:pane,group:i)
                if let tab=pane.current{
                    FileCanvas(s:s,group:i,tab:tab).id(CanvasKey(path:tab.path,mode:tab.mode,peer:tab.peer))
                        .simultaneousGesture(TapGesture().onEnded{s.activate(i,tab.path)})
                        .overlay(alignment:.top){if multiple && group==i{Rectangle().fill(blue.opacity(0.5)).frame(height:1)}}
                        .dropDestination(for:StudioFileDrag.self){items,_ in s.acceptTab(items.first?.token,in:i)}
                }else{
                    VStack(spacing:10){
                        Spacer()
                        symbol("doc.on.doc",24)
                        Text("Open a file").font(.headline)
                        Text("Click to preview. Double-click to keep it open.").font(.callout).multilineTextAlignment(.center)
                        if !s.layout.closed.isEmpty{Button("Reopen Last File"){s.editLayout{$0.reopen()}}}
                        Spacer()
                    }.padding().foregroundStyle(muted).frame(maxWidth:.infinity)
                }
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
            .dropDestination(for:URL.self){urls,_ in
                guard urls.count==1,let url=urls.first,url.isFileURL else{return false}
                let prefix=s.dir.standardizedFileURL.path+"/"
                guard url.standardizedFileURL.path.hasPrefix(prefix) else{return false}
                let key=String(url.standardizedFileURL.path.dropFirst(prefix.count))
                guard s.inventory.entries[key]==false else{return false}
                s.openFile(key,group:i);return true
            }
        }
    }
    struct CanvasKey:Hashable{let path:String,mode:FilePresentation,peer:String?}
    @ViewBuilder var toolbar:some View{
        GeometryReader{size in
            HStack(spacing:1){
                if !name.isEmpty{
                    if s.reviewMode{
                        Tool("chevron.left","Previous changed file"){review(-1)}
                        Tool("chevron.right","Next changed file"){review(1)}
                        Tool("xmark","Leave review"){s.reviewMode=false;s.openFile(name,mode:.source)}
                    }
                    if size.size.width>355 && !s.reviewMode{
                        Text(verbatim:name).lineLimit(1).truncationMode(.middle).font(.caption).help(name)
                    }
                }
                Spacer(minLength:1)
                if s.layout.follow{Tool("sparkles","Stop following agent edits",primary:true){s.editLayout{$0.follow=false}}}
                if !name.isEmpty{
                    if FilePreview.readable(name){
                        Tool(current?.mode == .reading ? "chevron.left.forwardslash.chevron.right":"text.book.closed","Switch reading and source"){
                            s.openFile(name,mode:current?.mode == .reading ? .source:.reading)
                        }
                    }
                    if size.size.width>420 && s.inventory.entries[name]==false {
                        OpenWithControl(actions:FileActions(s:s,hub:hub),path:name)
                            .disabled(s.drafts[name] != nil || hub.inBatch || hub.checking || s.speaking)
                    }
                    if size.size.width>335 {
                        Tool("paintpalette","Syntax highlighting and line focus"){syntax.toggle()}
                            #if STUDIO_PREVIEW
                            .onReceive(NotificationCenter.default.publisher(for:Notification.Name("studio.preview.syntax"))){_ in syntax.toggle()}
                            #endif
                        FileOutline(s:s,file:name,group:group).id(name)
                    }
                    if s.drafts[name] != nil{
                        Tool("arrow.uturn.backward","Discard edits to "+name.leaf){discard=name}
                        Tool("square.and.arrow.down","Save "+name.leaf+"  ⌘S",primary:true){hub.saveFiles(s)}
                    }
                }
                Tool(s.layout.focusMode ? "arrow.down.right.and.arrow.up.left":"arrow.up.left.and.arrow.down.right","Toggle editor focus"){s.toggleEditorFocus()}
                actions
            }.foregroundStyle(muted).padding(.horizontal,7).frame(height:32)
        }.frame(height:32).background(paper)
        .popover(isPresented:$syntax){SyntaxPanel()}
    }
    func review(_ offset:Int){
        let paths=s.reviewPaths
        guard !paths.isEmpty,!reviewing else{return}
        let i=paths.firstIndex(of:name) ?? 0
        let path=paths[(i+paths.count+offset)%paths.count]
        reviewing=true
        Task{
            defer{reviewing=false}
            do{try await s.reviewRelated(path)}catch{hub.error=error.localizedDescription}
        }
    }
    var actions:some View{
        Menu{
            Button("Save All"){hub.saveFiles(s,all:true)}.disabled(!s.dirty)
            Button("Reopen Closed File"){s.editLayout{$0.reopen()}}.disabled(s.layout.closed.isEmpty)
            Divider()
            if !name.isEmpty{
                Button("Split Right"){s.splitEditor(.right)}
                Button("Split Below"){s.splitEditor(.below)}
                if multiple{
                    Button("Rotate Split"){s.editLayout{$0.axis=$0.axis == .right ? .below:.right}}
                    Button("Join Editor Groups"){s.editLayout{$0.join()}}
                }
                Divider()
                if s.inventory.gitAvailable{Button("Compare with Git HEAD"){s.openFile(name,mode:.head)}}
                Button(hub.direct ? "Compare with Opening Version":"Compare with Task Original"){s.openFile(name,mode:.changes)}
                let others=hub.tabs.filter{$0 !== s && $0.live[name] != nil}
                if !others.isEmpty{
                    Menu("Compare with Task"){
                        ForEach(others){other in
                            Button(other.displayTitle){s.openFile(name,mode:.other,peer:other.id)}
                        }
                    }
                }
            }
            Button("Review Changes with Related Files"){review(0)}.disabled(s.authored.isEmpty || reviewing)
            if !hub.direct{Toggle("Follow Agent Edits",isOn:Binding(get:{s.layout.follow},set:{value in s.editLayout{$0.follow=value}}))}
            if !s.lastAgentEdits.isEmpty{
                Menu("Agent Changes"){
                    ForEach(s.lastAgentEdits.keys.sorted(),id:\.self){path in
                        Button(path+" · "+(s.lastAgentEdits[path] ?? "")){s.openFile(path,mode:.changes)}
                    }
                }
            }
            Divider()
            Button("Syntax Highlighting…"){syntax=true}
            if s.inventory.entries[name]==false{
                Button("Open with Default App"){FileActions(s:s,hub:hub).openDefault(name)}
                Button("Open With…"){FileActions(s:s,hub:hub).openExternal(name,with:nil)}
            }
        }label:{symbol("ellipsis",15).frame(width:27,height:28)}
        .menuStyle(.borderlessButton).environment(\.colorScheme,StudioPalette.current.light ? .light:.dark).menuIndicator(.hidden).fixedSize().help("Editor layout, review and agent options")
    }
}
@MainActor extension Session{
    func toggleEditorFocus(){
        editLayout{$0.focusMode.toggle()}
        onChange?()
    }
}
