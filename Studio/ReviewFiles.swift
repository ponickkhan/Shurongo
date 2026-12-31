import SwiftUI

enum FileFilter:String,CaseIterable{
    case all="All changes",shared="Shared files",removed="Deletions",tests="Tests",unmarked="Unmarked"
}
struct ReviewGroup:Identifiable{
    let task:Session
    let paths:[String]
    let shared:Set<String>
    var id:String{task.id}
}
extension Hub{
    func reviewGroups(_ filter:FileFilter,query:String)->[ReviewGroup]{
        batch.compactMap{task in
            let shared=Set((scores[task.id] ?? []).map(\.path))
            let paths=task.authored.filter{p in
                guard query.isEmpty || p.localizedCaseInsensitiveContains(query) || task.saved.info.title.localizedCaseInsensitiveContains(query) else{return false}
                switch filter{
                case .all:return true
                case .shared:return shared.contains(p)
                case .removed:return task.live[p]==nil
                case .tests:return p.hasPrefix("tests/") || p.contains("/tests/") || p.leaf.hasPrefix("test_") || p.contains(".test.") || p.hasSuffix("Tests.swift")
                case .unmarked:return !task.reviewed(p)
                }
            }
            if paths.isEmpty{return nil}
            return ReviewGroup(task:task,paths:paths,shared:shared)
        }
    }
}

struct ReviewFiles:View{
    @EnvironmentObject var hub:Hub
    @Binding var taskID:String
    @Binding var file:String
    @Binding var comparison:Snapshot?
    @State private var filter=FileFilter.all
    @State private var query=""
    @State private var folded=Set<String>()
    var body:some View{
        let groups=hub.reviewGroups(filter,query:query)
        let current=groups.first{$0.id==(taskID.isEmpty ? hub.focus:taskID)} ?? groups.first
        let preferred=file.isEmpty ? current?.task.file ?? "":file
        let path=current?.paths.contains(preferred)==true ? preferred:current?.paths.first ?? ""
        HStack(spacing:0){
            VStack(spacing:0){
                HStack{
                    symbol("magnifyingglass",12)
                    TextField("Find a path or task",text:$query).textFieldStyle(.plain).onExitCommand{query=""}
                    if !query.isEmpty{Button{query=""}label:{symbol("xmark.circle.fill")}.buttonStyle(.plain)}
                }.foregroundStyle(muted).padding(.horizontal,9).frame(height:29).background(subtle,in:RoundedRectangle(cornerRadius:7)).padding(12)
                HStack{
                    Picker("Filter",selection:$filter){ForEach(FileFilter.allCases,id:\.self){f in Text(f.rawValue).tag(f)}}
                        .labelsHidden().pickerStyle(.menu).menuStyle(.borderlessButton).fixedSize()
                    Spacer()
                    Text("\(groups.reduce(0){$0+$1.paths.count})").font(mono(11)).foregroundStyle(muted)
                }.padding(.horizontal,16).padding(.bottom,10)
                rule()
                ScrollView{
                    LazyVStack(alignment:.leading,spacing:1){
                        ForEach(groups){group in
                            let task=group.task
                            Button{if !folded.insert(group.id).inserted{folded.remove(group.id)}}label:{
                                HStack(spacing:6){
                                    symbol(folded.contains(group.id) ? "chevron.right":"chevron.down",9)
                                    Text(task.saved.info.title).font(.callout.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    Text("\(group.paths.count)").font(mono(10)).foregroundStyle(muted)
                                }.padding(.horizontal,7).frame(height:31).contentShape(Rectangle())
                            }.buttonStyle(.plain).padding(.top,5)
                            if !folded.contains(group.id){
                                ForEach(group.paths,id:\.self){name in
                                    Button{taskID=task.id;file=name;comparison=nil}label:{
                                        HStack(spacing:6){
                                            fileIcon(name)
                                            Text(name).font(.callout).lineLimit(1).truncationMode(.middle)
                                            Spacer(minLength:2)
                                            if group.shared.contains(name){symbol("square.on.square",11).foregroundStyle(gold)}
                                            if task.live[name]==nil{Text("D").font(mono(11)).foregroundStyle(coral)}
                                            if task.reviewed(name){symbol("checkmark",11).foregroundStyle(teal)}
                                        }.padding(.leading,18).padding(.trailing,8).frame(height:28)
                                        .background(current?.id==task.id && name==path ? subtle:Color.clear,in:RoundedRectangle(cornerRadius:6)).contentShape(Rectangle())
                                    }.buttonStyle(.plain).help(name)
                                }
                            }
                        }
                    }.padding(.horizontal,9).padding(.bottom,12)
                }
            }.frame(width:286).background(side)
            .onChange(of:filter){_,_ in folded.removeAll()}
            .onChange(of:query){_,_ in folded.removeAll()}
            rule(true)
            if let task=current?.task{
                VStack(spacing:0){
                    HStack(spacing:7){
                        Text(path).lineLimit(1).truncationMode(.middle).font(mono()).help(path)
                        Spacer()
                        Tool("rectangle.split.2x1","Open in editor beside original"){hub.open(task);task.openFile(path,mode:.changes);hub.reviewing=false}
                        Menu{
                            Button(task.reviewed(path) ? "Remove review mark":"Mark file reviewed"){task.select(path);task.setReview()}.disabled(hub.blocked)
                        }label:{symbol("ellipsis.circle",15)}.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Optional file review")
                    }.padding(.horizontal,16).frame(height:48)
                    rule()
                    if let other=hub.scores[task.id]?.first(where:{$0.path==path}),let peer=hub.named(other.other){
                        Button{taskID=peer.id;file=path;query=""}label:{Label(other.kind+" with "+peer.saved.info.title,systemImage:"square.on.square")}.buttonStyle(.plain).foregroundStyle(gold).padding(.vertical,9)
                    }
                    CodeView(rows:lines(task.reviewBase[path],task.live[path]),language:SourceSyntax.language(path)).id(task.id+path)
                }
            }else{
                ContentUnavailableView("No matching changes",systemImage:"doc.text.magnifyingglass",description:Text("Try another filter or search."))
            }
        }
    }
}
