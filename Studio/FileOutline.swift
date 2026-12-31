import SwiftUI

/// Inspect the active branch on demand. Unsaved text stays inside this local map.
struct FileOutline:View{
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    let file:String
    var group:Int
    @State private var visible=false
    @State private var map:CodeMap?
    @State private var failure=""
    var body:some View{
        Tool("list.bullet.indent","Symbols and dependencies"){visible.toggle()}
            .popover(isPresented:$visible,arrowEdge:.bottom){
                VStack(alignment:.leading,spacing:11){
                    HStack{
                        Text("File outline").font(.headline)
                        Spacer()
                        Text(map?.entries[file]?.kind ?? "").font(.caption).foregroundStyle(muted)
                    }
                    if let map,let row=map.entries[file]{
                        let users=map.entries.keys.filter{map.entries[$0]?.deps.contains(file)==true}.sorted()
                        ScrollView{
                            VStack(alignment:.leading,spacing:8){
                                ForEach(row.errors ?? [],id:\.self){Text(verbatim:$0).foregroundStyle(coral)}
                                Text("Symbols").fontWeight(.medium).foregroundStyle(muted)
                                if row.symbols.isEmpty{Text("No declarations").foregroundStyle(muted)}
                                ForEach(Array(row.symbols.enumerated()),id:\.offset){_,value in
                                    Button {
                                        let starts=SourceLines(s.text(file)).starts
                                        guard let n=EditorSearch.number(value),starts.indices.contains(n-1) else{return}
                                        visible=false;s.activate(group,file)
                                        s.jumpTo(file,range:NSRange(location:starts[n-1],length:0))
                                    }label:{Text(verbatim:value).font(mono(12)).foregroundStyle(blue)}
                                    .buttonStyle(.plain)
                                }
                                links("Uses",row.deps)
                                links("Used by",users)
                            }.frame(maxWidth:.infinity,alignment:.leading)
                        }.frame(maxHeight:350)
                    }else if !failure.isEmpty{Text(failure).foregroundStyle(gold)}
                    else{ProgressView().controlSize(.small)}
                }.padding(16).frame(width:340).foregroundStyle(ink).background(paper)
                .task{
                    let copy=s.localTexts
                    map=nil;failure=""
                    do{map=try await mapProject(copy,"")}
                    catch{failure=error.localizedDescription}
                }
            }
    }
    @ViewBuilder func links(_ title:String,_ paths:[String])->some View{
        if !paths.isEmpty{
            rule().padding(.vertical,4)
            Text(title).fontWeight(.medium).foregroundStyle(muted)
            ForEach(paths,id:\.self){path in
                Button{
                    visible=false
                    s.openFile(path,group:group)
                }label:{
                    HStack{fileIcon(path);Text(verbatim:path).lineLimit(1).truncationMode(.middle).foregroundStyle(blue)}
                }.buttonStyle(.plain).help(path)
            }
        }
    }
}
