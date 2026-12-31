import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Keep drag tokens private to Studio, even when dropped over an editable text view.
struct StudioFileDrag:Codable,Transferable {
    let token:String
    static var transferRepresentation:some TransferRepresentation {
        CodableRepresentation(contentType:UTType(exportedAs:"app.shurongo.studio.editor-tab")).visibility(.ownProcess)
    }
}

@MainActor extension Session {
    func dragID(_ path:String,in group:Int)->String {
        editorToken.uuidString+"/\(group)/\(path.hashValue)"
    }
    func acceptTab(_ value:String?,in group:Int,at slot:Int?=nil,split:EditorSplit?=nil)->Bool {
        guard let value,layout.groups.indices.contains(group) else{return false}
        for (i,pane) in layout.groups.enumerated() {
            guard let tab=pane.tabs.first(where:{dragID($0.path,in:i)==value}) else{continue}
            editLayout {state in
                if let split {
                    state.axis=split
                    if state.groups.count==1 {
                        if pane.tabs.count>1 {state.groups.append(EditorGroup())}
                        else {state.split(split,path:tab.path,mode:tab.mode);return}
                    }
                    state.move(tab.path,from:i,to:1-group,at:Int.max)
                }else{state.move(tab.path,from:i,to:group,at:slot ?? Int.max)}
            }
            return true
        }
        return false
    }
}
struct FileChip:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let pane:EditorGroup
    let tab:FileTab
    let group:Int
    let index:Int
    @State private var hover=false
    @State private var target=false
    var path:String{tab.path}
    var active:Bool{pane.selected==path}
    var dirty:Bool{s.drafts[path] != nil}
    var related:[Session]{hub.tabs.filter{$0 !== s && !$0.saved.archived && $0.authored.contains(path)}}
    var details:String{
        var parts=[path]
        if let actor=s.lastAgentEdits[path]{parts.append("Last managed edit · "+actor)}
        if dirty{parts.append("Unsaved changes")}
        for peer in related {parts.append("Also changed in "+peer.displayTitle)}
        return parts.joined(separator:"\n")
    }
    var body:some View{
        HStack(spacing:5){
            fileIcon(path)
            if pane.tabs.contains(where:{$0.path != path && $0.path.leaf==path.leaf}) {
                Text(path.parentPath.leaf).foregroundStyle(muted).lineLimit(1).truncationMode(.head).frame(maxWidth:56)
            }
            Text(verbatim:path.leaf).italic(tab.preview).fontWeight(active ? .medium:.regular)
                .lineLimit(1).truncationMode(.middle)
            if !related.isEmpty {symbol("square.on.square",10).foregroundStyle(gold)}
            if s.lastAgentEdits[path] != nil{symbol("sparkle",10).foregroundStyle(blue)}
            if hover || (!tab.pinned && active && !dirty) {
                Button {hub.requestClose(s,path,in:group)}label:{
                    symbol("xmark",10,.medium).frame(width:16,height:21).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(muted).help("Close "+path.leaf)
            }else if dirty{Circle().fill(gold).frame(width:6,height:6).frame(width:16)}
            else if tab.pinned{symbol("pin.fill",10).foregroundStyle(muted).frame(width:16)}
            else{Color.clear.frame(width:16)}
        }.font(.system(size:12.5)).padding(.leading,10).padding(.trailing,6)
        .frame(maxWidth:215).fixedSize(horizontal:true,vertical:false).frame(height:29)
        .foregroundStyle(active ? ink:muted)
        .background(active ? paper : hover ? ink.opacity(0.05):.clear,in:RoundedRectangle(cornerRadius:7))
        .overlay(RoundedRectangle(cornerRadius:7).strokeBorder(active ? edge:.clear))
        .overlay(alignment:.leading){if target{Capsule().fill(blue).frame(width:3)}}
        .contentShape(Rectangle()).onHover{hover=$0}
        .onTapGesture(count:2){s.activate(group,path);s.editLayout{$0.keep(path)}}
        .simultaneousGesture(TapGesture().onEnded{s.activate(group,path)})
        .draggable(StudioFileDrag(token:s.dragID(path,in:group))){
            HStack{fileIcon(path);Text(path.leaf)}.padding(8).background(paper,in:RoundedRectangle(cornerRadius:7))
        }
        .dropDestination(for:StudioFileDrag.self){items,_ in s.acceptTab(items.first?.token,in:group,at:index)}isTargeted:{target=$0}
        .accessibilityAddTraits(active ? [.isButton,.isSelected]:.isButton)
        .accessibilityAction{s.activate(group,path)}
        .help(details)
        .contextMenu{
            if tab.preview{Button("Keep Open"){s.editLayout{$0.keep(path)}}}
            Button(tab.pinned ? "Unpin":"Pin"){s.editLayout{$0.pin(path,in:group)}}
            Button("Move Left"){s.editLayout{$0.move(path,from:group,to:group,at:index-1)}}.disabled(index==0)
            Button("Move Right"){s.editLayout{$0.move(path,from:group,to:group,at:index+1)}}.disabled(index+1==pane.tabs.count)
            if s.layout.groups.count==2{
                Button("Move to Other Group"){s.editLayout{$0.move(path,from:group,to:1-group,at:Int.max)}}
            }
            Button("Open to the Right"){s.activate(group,path);s.splitEditor(.right)}
            Button("Open Below"){s.activate(group,path);s.splitEditor(.below)}
            Divider()
            Button("Show in Files"){hub.showRail=true;s.activate(group,path);s.reveal(path)}
            if s.inventory.gitAvailable{Button("Compare with HEAD"){s.openFile(path,mode:.head,group:group)}}
            Button("Copy Relative Path"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(path,forType:.string)}
            Divider()
            Button("Close"){hub.requestClose(s,path,in:group)}
            Button("Close Other Saved Tabs"){
                s.activate(group,path)
                s.editLayout{layout in
                    for other in pane.tabs where other.path != path && !other.pinned && s.drafts[other.path]==nil {
                        layout.close(other.path,in:group)
                    }
                }
            }
            Button("Reopen Closed File"){s.editLayout{$0.active=group;$0.reopen()}}.disabled(s.layout.closed.isEmpty)
        }
    }
}

struct FileStrip:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let pane:EditorGroup
    let group:Int
    @State private var target=false
    var body:some View {
        HStack(spacing:3){
            ScrollViewReader{proxy in
                ScrollView(.horizontal,showsIndicators:false){
                    HStack(spacing:2){
                        ForEach(Array(pane.tabs.enumerated()),id:\.element.path){i,tab in
                            FileChip(s:s,pane:pane,tab:tab,group:group,index:i).id(tab.path)
                        }
                        Color.clear.frame(width:24,height:27).contentShape(Rectangle())
                            .dropDestination(for:StudioFileDrag.self){items,_ in s.acceptTab(items.first?.token,in:group)}
                    }.padding(.horizontal,5)
                }.onChange(of:pane.selected,initial:true){_,name in
                    proxy.scrollTo(name)
                }
            }.frame(maxWidth:.infinity)
            if !pane.tabs.isEmpty{
                Menu{
                    ForEach(pane.tabs,id:\.path){tab in
                        Button{ s.activate(group,tab.path) }label:{
                            Label(tab.path,systemImage:tab.path==pane.selected ? "checkmark":tab.pinned ? "pin":"doc")
                        }
                    }
                    Divider()
                    Button("Reopen Closed File"){s.editLayout{$0.active=group;$0.reopen()}}.disabled(s.layout.closed.isEmpty)
                    if s.layout.groups.count>1{
                        Button("Join Editor Groups"){s.activate(group,pane.selected);s.editLayout{$0.join()}}
                    }
                }label:{symbol("chevron.down",10)}
                .menuStyle(.borderlessButton).environment(\.colorScheme,StudioPalette.current.light ? .light:.dark).menuIndicator(.hidden).fixedSize().frame(width:24)
                .help("Open files and editor groups")
                if s.layout.groups.count==1{
                    Tool("rectangle.split.2x1","Split right · drag a tab here to move it"){s.splitEditor(.right)}
                        .foregroundStyle(target ? blue:muted)
                        .dropDestination(for:StudioFileDrag.self){items,_ in s.acceptTab(items.first?.token,in:group,split:.right)}isTargeted:{target=$0}
                }
            }
        }.padding(.trailing,4).frame(height:38).background(side)
        .overlay(alignment:.bottom){rule()}
    }
}
