import SwiftUI

struct EditorComparison:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let group:Int
    let tab:FileTab
    @State private var head:GitResult?
    @State private var failure=""
    @State private var removed=[Int]()
    @State private var added=[Int]()
    @State private var anchors=[(Int,Int)]()
    @State private var step = -1
    @State private var leftJump:EditorJump?
    @State private var rightJump:EditorJump?
    var path:String{tab.path}
    var peer:Session? {tab.peer.flatMap{hub.named($0)}}
    var left:String?{
        switch tab.mode {
        case .head:return head?.headText
        case .other:return peer?.live[path]
        case .disk:return s.live[path]
        default:return s.reviewBase[path]
        }
    }
    var right:String?{s.drafts[path]?.text ?? s.live[path]}
    var title:String{
        switch tab.mode {
        case .head:return "HEAD · "+String((head?.commitBase ?? "").prefix(7))
        case .other:return peer?.displayTitle ?? "Task unavailable"
        case .disk:return "On disk"
        default:return "Original"
        }
    }
    var body:some View{
        VStack(spacing:0){
            HStack(spacing:6){
                Text(title).lineLimit(1).truncationMode(.middle)
                Text("−\(removed.count)").foregroundStyle(coral).monospacedDigit()
                Spacer()
                Tool("chevron.up","Previous change"){navigate(-1)}.disabled(anchors.isEmpty)
                Tool("chevron.down","Next change"){navigate(1)}.disabled(anchors.isEmpty)
                Spacer()
                Text("+\(added.count)").foregroundStyle(teal).monospacedDigit()
                Text(right==nil ? "Deleted":s.drafts[path] != nil ? "Draft":"Working file").lineLimit(1)
                Tool("xmark","End comparison"){s.openFile(path,mode:.source,group:group)}
            }.font(.caption).foregroundStyle(muted).padding(.horizontal,10).background(side)
            rule()
            if !failure.isEmpty {Text(failure).foregroundStyle(gold).padding();Spacer()}
            else if tab.mode == .head && head==nil {ProgressView().controlSize(.small);Spacer()}
            else {
                HSplitView {
                    Group {
                        if let left {
                            Editable(text:.constant(left),readOnly:true,language:SourceSyntax.language(path),marks:removed,marker:coral,jump:leftJump)
                        }else{Text("No file").foregroundStyle(muted)}
                    }.frame(minWidth:96,maxWidth:.infinity,maxHeight:.infinity)
                    Group {
                        if right != nil {
                            SourcePane(s:s,path:path,group:group,marks:added,localJump:rightJump)
                        }else{Text("Deleted").foregroundStyle(muted)}
                    }.frame(minWidth:96,maxWidth:.infinity,maxHeight:.infinity)
                }
            }
        }
        .task(id:s.head){
            guard tab.mode == .head else{return}
            head=nil;failure=""
            do{
                let result=try await hub.git(s,GitRequest("headFile",path:path))
                if !Task.isCancelled{head=result}
            }catch{if !Task.isCancelled{failure=error.localizedDescription}}
        }
        .task(id:[left,right]){
            let a=left,b=right
            try? await Task.sleep(for:.milliseconds(120))
            guard !Task.isCancelled else{return}
            let rows=await Task.detached(priority:.userInitiated){lines(a,b)}.value
            guard !Task.isCancelled else{return}
            var x=0,y=0,last=false,locations=[(Int,Int)]()
            for row in rows{
                if !row.sign.isEmpty && !last {locations.append((x,y))}
                last = !row.sign.isEmpty
                if row.old != nil{x+=1};if row.new != nil{y+=1}
            }
            removed=rows.filter{$0.sign=="−"}.compactMap(\.old)
            added=rows.filter{$0.sign=="+"}.compactMap(\.new)
            anchors=locations;step = -1
            if rightJump==nil,s.drafts[path]==nil,!locations.isEmpty {navigate(1)}
        }
    }
    func navigate(_ direction:Int){
        guard !anchors.isEmpty else{return}
        step = step<0 ? (direction>0 ? 0:anchors.count-1):(step+direction+anchors.count)%anchors.count
        let (a,b)=anchors[step]
        func target(_ source:String?,_ line:Int)->EditorJump {
            let starts=SourceLines(source ?? "").starts
            return EditorJump(path:path,group:group,range:NSRange(location:starts[min(line,starts.count-1)],length:0))
        }
        leftJump=target(left,a);rightJump=target(right,b)
    }
}

struct SourcePane:View {
    @ObservedObject var s:Session
    let path:String
    let group:Int
    var marks=[Int]()
    var localJump:EditorJump?
    var body:some View{
        let initial=s.live[path]
        let position=s.positions[s.positionKey(group,path)] ?? s.layout.groups[safeGroup:group]?.current?.position ?? FilePosition()
        let hook=EditorHooks(position:position,activate:{s.activate(group,path)},
          remember:{s.remember($0,group:group,path:path)},
          navigate:{term,refs in
              guard !term.isEmpty else{return}
              s.activate(group,path)
              s.navigation=NavigationRequest(term:term,path:path,references:refs)
          })
        let selection=s.jump?.path==path && s.jump?.group==group ? s.jump:nil
        Editable(text:Binding(get:{s.text(path)},set:{s.setText($0,path:path,original:initial)}),
                 language:SourceSyntax.language(path),hooks:hook,marks:marks,jump:localJump ?? selection)
    }
}
extension Array where Element==EditorGroup {
    subscript(safeGroup i:Int)->EditorGroup? {indices.contains(i) ? self[i]:nil}
}
struct FileCanvas:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let group:Int
    let tab:FileTab
    var path:String{tab.path}
    var body:some View{
        VStack(spacing:0){
            if let draft=s.drafts[path],draft.conflicts(with:s.live[path]){
                HStack{
                    Label("Changed on disk",systemImage:"exclamationmark.triangle")
                    Spacer()
                    Button("Compare"){s.openFile(path,mode:.disk,group:group)}
                    Button("Copy draft"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(draft.text,forType:.string)}
                }.font(.caption).foregroundStyle(gold).padding(8).background(gold.opacity(0.08))
            }
            if tab.mode == .reading,let text=s.live[path]{
                ReadingPage(source:s.drafts[path]?.text ?? text)
            }else if tab.mode != .source && tab.mode != .reading{
                EditorComparison(s:s,group:group,tab:tab)
            }else if s.live[path] != nil || s.drafts[path] != nil {
                SourcePane(s:s,path:path,group:group)
            }else {
                ContentUnavailableView("Preview unavailable",systemImage:"doc",
                    description:Text("The file is missing or outside Studio’s text limits."))
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity).background(paper)
    }
}
