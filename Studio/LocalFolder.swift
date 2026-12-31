import AppKit
import SwiftUI
import CryptoKit

// A folder is a manual editor, never an agent worktree. Keep session metadata
// out of the user's checkout. Persist layout only, never file contents.
@MainActor extension Hub {
    func startFolder(_ url:URL) {
        do {
            guard url.path != "/",files.isReadableFile(atPath:url.path),try ItemStamp(url).folder else {
                throw Issue.message("Choose a readable project folder.")
            }
            let key=SHA256.hash(data:Data(url.path.utf8)).map{String(format:"%02x",$0)}.joined()
            let info=Descriptor(id:key,title:url.lastPathComponent,branch:"Local folder",origin:"",client:"Terminal")
            baseline=readFiles(url)
            var saved=Saved(info:info,selected:firstDocument)
            if let data=try? Data(contentsOf:layoutURL(key)),
               var state=try? JSONDecoder().decode(EditorLayout.self,from:data) {
                for i in state.groups.indices {
                    state.groups[i].tabs.removeAll{baseline[$0.path]==nil}
                }
                state.normalize()
                state.follow=false
                if !state.paths.isEmpty{saved.editor=state}
            }
            let s=Session(saved,baseline,root,local:url)
            s.tree=true
            s.refreshFiles()
            s.currentBranch=folderBranch(url)
            _=s.work
            s.onChange={ [weak self] in self?.rememberFolder() }
            chatVisible=false;visibleTerminal=false;focus=key;tabs=[s]
            pathTimer=Timer.scheduledTimer(withTimeInterval:2,repeats:true){[weak self] _ in
                Task{@MainActor in self?.pollFolder()}
            }
        }catch{self.error=error.localizedDescription}
    }
    private func layoutURL(_ key:String)->URL{
        root.appendingPathComponent("FolderLayouts").appendingPathComponent(key+".json")
    }
    func rememberFolder(){
        guard let s=active,direct else{return}
        let url=layoutURL(s.id)
        do{
            try files.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            try JSONEncoder().encode(s.layoutWithPositions).write(to:url,options:.atomic)
        }catch{self.error="Couldn’t remember the folder layout. Your files are unaffected."}
    }
    nonisolated private func folderBranch(_ url:URL)->String{
        guard files.fileExists(atPath:url.appendingPathComponent(".git").path),
              let result=try? run(tools.git,["branch","--show-current"],url) else{return "Local folder"}
        let name=String(decoding:result,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)
        return name.isEmpty ? "Detached":name
    }
    func pollFolder(){
        guard let url=local,let s=active,!scanning else{return}
        scanning=true
        let version=s.generation
        Task{
            let (disk,inventory,branch)=await Task.detached(priority:.utility){(readFiles(url),Inventory(url),self.folderBranch(url))}.value
            defer{scanning=false}
            guard s.generation==version else{return}
            if inventory != s.inventory{s.inventory=inventory}
            if branch != s.currentBranch{s.currentBranch=branch}
            s.update(disk)
        }
    }
    func initializeFolder()throws{
        guard let url=local,let s=active,try s.work.folder("").standardizedFileURL==url.standardizedFileURL,
              !files.fileExists(atPath:url.appendingPathComponent(".git").path),
              (try? run(tools.git,["rev-parse","--git-dir"],url))==nil
        else{throw Issue.message("This folder is already in a repository or has moved. Open the repository root.")}
        _=try run(tools.git,["init","--quiet","--template=","-b","main"],url)
        s.refreshFiles();s.currentBranch=folderBranch(url)
        guard s.inventory.gitAvailable else{throw Issue.message("Couldn’t read the new Git repository.")}
    }
}

struct FolderBar:View {
    @EnvironmentObject var hub:Hub
    @ObservedObject var s:Session
    @State private var initializing=false
    var body:some View{
        HStack(spacing:10){
            Tool("sidebar.left","Toggle explorer"){hub.showRail.toggle()}
            rule(true).frame(height:18)
            Button{hub.showProjects()}label:{
                HStack(spacing:7){
                    symbol("folder",14).foregroundStyle(blue)
                    Text(hub.projectName).fontWeight(.semibold).lineLimit(1)
                    symbol("chevron.down",10).foregroundStyle(muted)
                }
            }.buttonStyle(.plain).help("Open folder or repository  ⌘O")
            Text(s.dir.deletingLastPathComponent().path.replacingOccurrences(of:home,with:"~"))
                .foregroundStyle(muted).lineLimit(1).truncationMode(.middle)
            Spacer()
            if !s.inventory.gitAvailable {
                Button{initializing=true}label:{Label("Initialize Git",systemImage:"arrow.triangle.branch")}
                    .buttonStyle(.borderless).help("Create a repository without staging any files")
            }
            rule(true).frame(height:18)
            Tool("terminal","Toggle terminal"){hub.toggleConsole()}
            Tool("folder.badge.plus","Open folder or import a repository"){hub.showProjects()}
        }.padding(.horizontal,14).frame(height:52).background(studioBar)
        .alert("Initialize Git in \(hub.projectName)?",isPresented:$initializing){
            Button("Cancel",role:.cancel){}
            Button("Initialize Git"){do{try hub.initializeFolder();hub.gitOpen=true}catch{hub.error=error.localizedDescription}}
        }message:{Text("Creates a local .git folder and an empty main branch. You choose which files to stage and commit. Nothing is uploaded.")}
    }
}
