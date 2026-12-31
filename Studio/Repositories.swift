import Foundation
import SwiftUI
import AppKit

let projectLibrary=root.appendingPathComponent("Projects")
struct StudioProject:Codable,Identifiable {
    let id,name,branch,sha:String
    let publicName:String?
    let initial:Descriptor
    var folder:URL{projectLibrary.appendingPathComponent(id)}
    var caption:String{branch+" · "+String(sha.prefix(8))}
    var displayName:String{publicName ?? name}
    static var recent:[StudioProject]{
        let dirs=(try? files.contentsOfDirectory(at:projectLibrary,includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap{url -> (Date,StudioProject)? in
            guard UUID(uuidString:url.lastPathComponent) != nil,
                  (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false,
                  let data=try? Data(contentsOf:url.appendingPathComponent("project.json")),
                  let item=try? JSONDecoder().decode(StudioProject.self,from:data),item.id==url.lastPathComponent else{return nil}
            return ((try? url.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate) ?? Date.distantPast,item)
        }.sorted{$0.0>$1.0}.map{$0.1}
    }
    static func call(_ action:String,_ location:URL,_ value:String)throws->Data{
        let tool="projects"
        let result=try run(tools.runtime,[tool,action,location.path,value])
        if let failure=try? JSONDecoder().decode([String:String].self,from:result),let text=failure["error"]{throw Issue.message(text)}
        return result
    }
    static func load(_ source:String)throws->StudioProject{
        try JSONDecoder().decode(StudioProject.self,from:call("import",projectLibrary,source))
    }
    func newTask(_ name:String)throws->Descriptor{
        try JSONDecoder().decode(Descriptor.self,from:Self.call("new",folder,name))
    }
    func check(_ info:Descriptor)throws{
        let task=folder.appendingPathComponent(info.id)
        guard info.id.range(of:"^[a-f0-9]{12}$",options:.regularExpression) != nil,
              info.origin==sha,(try? task.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink)==false,
              Scan(task).branch != "Unknown" else{throw Issue.message("The saved task folder is missing or moved. Open another project or import a new copy.")}
    }
}
extension Hub {
    var folder:URL{project?.folder ?? root}
    var workspaceFile:URL{folder.appendingPathComponent("workspace.json")}
    var projectName:String{local?.lastPathComponent ?? project?.name ?? "Parcel"}
    var projectBranch:String{project?.branch ?? "main"}
    var projectLabel:String{direct ? "Local folder":project == nil ? "Local sample":"Local · "+projectBranch}
    var firstDocument:String{
        let paths=baseline.keys.sorted()
        return paths.first{$0.lowercased().hasPrefix("readme.")} ?? paths.first ?? ""
    }
    func newDescriptor(_ title:String)throws->Descriptor{
        guard !direct else{throw Issue.message("Import a repository for isolated sessions.")}
        if let project{return try project.newTask(title)}
        return try JSONDecoder().decode(Descriptor.self,from:fixture(title))
    }
    var switchingAllowed:Bool{!planOpen && !checking && !chatting && !inBatch && !rehearsing && !gitOpen && !creating && !reviewing && !inspecting && !permissionsOpen}
    func showProjects(){if switchingAllowed{projectsOpen=true}}
}

struct ProjectPicker:View{
    @EnvironmentObject var hub:Hub
    @State private var address=""
    @State private var busy=false
    @State private var error=""
    @State private var recent=StudioProject.recent
    @State private var folder:URL?
    @State private var inPlace=true
    func select(_ item:StudioProject?){
        if (item?.id ?? "sample") != hub.workspaceID{hub.pendingSelection=item?.id ?? "sample"}
        hub.projectsOpen=false
    }
    func prepare(_ source:String){
        guard !busy else{return}
        busy=true;error=""
        Task{
            defer{busy=false}
            do{let item=try await Task.detached{try StudioProject.load(source)}.value;select(item)}
            catch{self.error=error.localizedDescription}
        }
    }
    func choose(){
        let p=NSOpenPanel();p.canChooseDirectories=true;p.canChooseFiles=false;p.allowsMultipleSelection=false
        p.prompt="Choose Folder";p.message="Open a local folder or import a committed repository into an isolated workspace."
        if p.runModal() == .OK,let url=p.url{folder=url.resolvingSymlinksInPath();inPlace=true;address="";error=""}
    }
    func row(_ id:String,_ icon:String,_ name:String,_ detail:String)->some View{
        let selected=hub.workspaceID==id
        return Button{
            if !selected{hub.pendingSelection=id}
            hub.projectsOpen=false
        }label:{
            HStack(spacing:12){
                symbol(icon,17).foregroundStyle(selected ? blue:muted).frame(width:23)
                VStack(alignment:.leading,spacing:3){
                    Text(name).fontWeight(.medium)
                    Text(detail).font(.caption).foregroundStyle(muted).truncationMode(.middle)
                }.lineLimit(1)
                Spacer()
                if selected{symbol("checkmark",12).foregroundStyle(teal)}
            }.padding(.horizontal,10).frame(height:49).background(selected ? subtle:.clear,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain).help(detail).accessibilityAddTraits(selected ? .isSelected:[])
    }
    var body:some View{
        let folders=hub.openFolders()
        VStack(alignment:.leading,spacing:14){
            HStack{Text("Projects").font(.title2.bold());Spacer();Tool("xmark","Done"){hub.projectsOpen=false}.keyboardShortcut(.cancelAction)}
            ScrollView{
                VStack(spacing:2){
                    ForEach(folders,id:\.path){url in
                        row("folder:"+url.path,"folder",url.lastPathComponent,"Editing here · "+(url.path as NSString).abbreviatingWithTildeInPath)
                    }
                    ForEach(recent){item in
                        row(item.id,"arrow.triangle.branch",item.displayName,"Isolated copy · "+item.caption)
                    }
                    row("sample","square.3.layers.3d","Parcel","Practice project")
                }
            }.frame(height:min(204,CGFloat(folders.count+recent.count+1)*52))
            rule()
            HStack{
                Button{choose()}label:{Label(folder==nil ? "Open Folder…":"Choose Another Folder…",systemImage:"folder")}
                Spacer()
                if folder != nil{Picker("Mode",selection:$inPlace){
                    Text("Edit here").tag(true);Text("Import copy").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width:210)}
            }
            if let folder{
                HStack{symbol("folder");Text(folder.path).lineLimit(1).truncationMode(.middle);Spacer();Tool("xmark","Clear selection"){self.folder=nil}}
            }else{
                HStack{symbol("link");TextField("https://github.com/owner/repository",text:$address).textFieldStyle(.plain)}
                    .padding(10).background(subtle,in:RoundedRectangle(cornerRadius:8))
            }
            Text(folder != nil && inPlace ? "Saves go directly to this folder. Git is optional. For isolated agent sessions, import a committed copy.":"Import the latest commit and its history for isolated agent sessions. Unsaved and uncommitted changes stay in the original folder.").foregroundStyle(muted).lineSpacing(2).fixedSize(horizontal:false,vertical:true)
            if !error.isEmpty{Text(error).foregroundStyle(gold).textSelection(.enabled)}
            HStack{
                if busy{ProgressView().controlSize(.small);Text("Preparing local copy…").foregroundStyle(muted)}
                else{Text(folder != nil && inPlace ? "Local editing":"Public GitHub URL or local Git folder").font(.callout).foregroundStyle(muted)}
                Spacer()
                Button(folder != nil && inPlace ? "Open Folder":"Import Copy"){
                    if let folder,inPlace{hub.pendingSelection="folder:"+folder.path;hub.projectsOpen=false}
                    else{prepare(folder?.path ?? address.trimmingCharacters(in:.whitespacesAndNewlines))}
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(folder==nil && address.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
        }.padding(23).frame(width:505).background(paper).foregroundStyle(ink).disabled(busy).interactiveDismissDisabled(busy)
    }
}

extension Session{
    // Capture the index as a tree object so staging during export cannot change this patch.
    func exportPatch(tree:String)throws->Data{
        guard !tree.isEmpty,tree.count==40,tree.allSatisfy(\.isHexDigit),
              saved.info.origin.count==40,saved.info.origin.allSatisfy(\.isHexDigit) else{throw Issue.message("Resolve conflicts and refresh first.")}
        let opts=["--no-optional-locks","-c","core.hooksPath=/dev/null","-c","core.fsmonitor=false"]
        let latest=try run(tools.git,opts+["write-tree"],dir)
        guard String(decoding:latest,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)==tree else{throw Issue.message("The staged files changed. Refresh and review before exporting.")}
        let patch=try run(tools.git,opts+["diff","--no-color","--binary","--no-renames","--no-ext-diff","--no-textconv",saved.info.origin,tree,"--"],dir)
        guard !patch.isEmpty else{throw Issue.message("Stage your changes before exporting.")}
        return patch
    }
}
