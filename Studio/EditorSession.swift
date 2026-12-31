import SwiftUI
import AppKit

struct EditorJump:Equatable {
    var id=UUID()
    let path:String
    let group:Int
    let range:NSRange
}
struct NavigationRequest:Identifiable {
    var id=UUID()
    let term:String
    let path:String
    let references:Bool
}
@MainActor extension Session {
    var persistedWorkspace:Saved {
        var copy=saved
        copy.editor=layoutWithPositions
        copy.selected=file
        return copy
    }
    var layoutWithPositions:EditorLayout {
        var state=layout
        for i in state.groups.indices {
            for j in state.groups[i].tabs.indices {
                let key=positionKey(i,state.groups[i].tabs[j].path)
                if let p=positions[key]{state.groups[i].tabs[j].position=p}
            }
        }
        return state
    }
    func positionKey(_ group:Int,_ path:String)->String {"\(group):\(path)"}
    func remember(_ position:FilePosition,group:Int,path:String){
        guard layout.groups.indices.contains(group),layout.groups[group].selected==path else{return}
        let key=positionKey(group,path)
        guard positions[key] != position else{return}
        positions[key]=position
        queueEditorSync()
    }
    func queueEditorSync(){
        editorSync?.cancel()
        editorSync=Task{[weak self] in
            try? await Task.sleep(for:.milliseconds(650))
            guard !Task.isCancelled else{return}
            self?.onChange?()
        }
    }
    func restoreEditors(){
        if var state=saved.editor {
            state.normalize()
            layout=state
        } else if !saved.selected.isEmpty {
            let name=saved.selected
            layout.open(name,mode:FilePreview.readable(name) ? .reading : (changed.contains(name) ? .changes:.source))
        }
        cursor=file
    }
    func editLayout(_ action:(inout EditorLayout)->Void){
        var next=layoutWithPositions
        action(&next)
        next.normalize()
        if next != layout {
            if next.active != layout.active || next.current?.path != file || next.current?.mode != layout.current?.mode {jump=nil}
            positions.removeAll()
            layout=next
            if saved.selected != file {saved.selected=file}
            if tree && cursor != file{cursor=file}
            queueEditorSync()
        }
    }
    func openFile(_ name:String,preview:Bool=false,mode:FilePresentation?=nil,group:Int?=nil,peer:String?=nil){
        let dest=group ?? layout.active
        guard !name.isEmpty,layout.groups.indices.contains(dest) else{return}
        let prior=layout.groups[dest].tabs.first{$0.path==name}
        let view=mode ?? (prior?.mode == .source ? .source : FilePreview.readable(name) ? .reading:.source)
        editLayout{$0.open(name,mode:view,preview:preview && drafts[name]==nil,group:dest,peer:peer)}
        cursor=name
    }
    func select(_ name:String,edit:Bool=false){
        openFile(name,mode:edit ? .source:FilePreview.readable(name) ? .reading:changed.contains(name) ? .changes:.source)
    }
    func activate(_ group:Int,_ path:String){
        guard layout.groups.indices.contains(group),layout.groups[group].tabs.contains(where:{$0.path==path}) else{return}
        if group != layout.active || file != path {
            editLayout{$0.groups[group].selected=path;$0.active=group}
        }
    }
    func cycleFile(_ delta:Int) {
        let pane=layout.groups[layout.active]
        guard let i=pane.tabs.firstIndex(where:{$0.path==file}) else{return}
        activate(layout.active,pane.tabs[(i+delta+pane.tabs.count)%pane.tabs.count].path)
    }
    func splitEditor(_ axis:EditorSplit,path:String?=nil){
        let name=path ?? file
        let view:FilePresentation=FilePreview.readable(name) && drafts[name]==nil ? .reading:.source
        editLayout{$0.split(axis,path:name,mode:view)}
    }
    func isLastTab(_ name:String)->Bool{layout.groups.filter{$0.tabs.contains(where:{$0.path==name})}.count==1}
    func closeFile(_ name:String,group:Int,discard:Bool=false) {
        guard layout.groups.indices.contains(group),layout.groups[group].tabs.contains(where:{$0.path==name}) else{return}
        if isLastTab(name),drafts[name] != nil {
            guard discard else{return}
            drafts[name]=nil
        }
        editLayout{$0.close(name,in:group)}
    }
    var editing:Bool{layout.current?.mode == .source && (live[file] != nil || drafts[file] != nil)}
    var startingText:String{drafts[file]?.original ?? live[file] ?? ""}
    var draft:String {
        get{text(file)}
        set{setText(newValue,path:file)}
    }
    func text(_ path:String)->String{drafts[path]?.text ?? live[path] ?? ""}
    var localTexts:FileSet {live.merging(drafts.mapValues(\.text)){_,draft in draft}}
    func setText(_ next:String,path:String,original:String?=nil){
        guard layout.paths.contains(path),let initial=drafts[path]?.original ?? original ?? live[path] else{return}
        let wasDirty=dirty
        if initial.utf8.elementsEqual(next.utf8){drafts[path]=nil}
        else {drafts[path]=EditorDraft(original:initial,text:next)}
        if layout.follow || layout.groups.contains(where:{$0.tabs.contains(where:{$0.path==path && $0.preview})}) {
            editLayout{$0.keep(path);$0.follow=false}
        }
        if dirty != wasDirty {onChange?()}
    }
    func discardDraft(_ path:String){
        drafts[path]=nil
        onChange?()
    }
    func save()throws{try saveFiles([file])}
    func saveAll()throws{try saveFiles(drafts.keys.sorted())}
    func saveFiles(_ paths:[String])throws{
        let changes=paths.compactMap{key in drafts[key].map{(key,$0)}}
        guard !changes.isEmpty else{return}
        let disk=readFiles(dir)
        func destination(_ path:String,_ change:EditorDraft)throws->URL {
            let url=try work.existing(path)
            guard !change.conflicts(with:disk[path]),change.text.utf8.count<=65536,
                  !change.text.utf8.contains(0),try Data(contentsOf:url)==Data(change.original.utf8)
            else {throw Issue.message("Couldn’t save \(path). Check for newer changes or text over 64 KB. Your draft is still open.")}
            return url
        }
        // Preflight every target. Each replacement is atomic, the batch is not.
        for (path,change) in changes{_=try destination(path,change)}
        var points=saved.points ?? []
        if points.last?.content != disk {
            points.append(Snapshot(title:changes.count==1 ? "Before saving "+changes[0].0:"Before Save All",branch:currentBranch,content:disk))
            saved.points=Array(points.suffix(20))
        }
        defer{refreshFiles();onChange?()}
        for (path,change) in changes {
            let url=try destination(path,change)
            try change.text.write(to:url,atomically:true,encoding:.utf8)
            drafts[path]=nil
            lastAgentEdits[path]=nil
        }
    }
    func agentEdited(_ path:String,by agent:String) {
        lastAgentEdits[path]=agent
        record(agent+" · changed file",path)
        if layout.follow && !dirty {openFile(path,preview:true,mode:.changes)}
        onChange?()
    }
    func jumpTo(_ path:String,range:NSRange) {
        openFile(path,mode:.source)
        jump=EditorJump(path:path,group:layout.active,range:range)
        if tree {reveal(path)}
    }
    func openReview(_ path:String,related:[String]){
        guard !path.isEmpty else{return}
        reviewMode=true
        editLayout{state in
            if state.groups.count==2{state.join()}
            state.open(path,mode:.changes)
            if let first=related.first {
                state.split(.below,path:first,mode:.source)
                for item in related.dropFirst(){state.open(item,mode:.source)}
                state.groups[1].selected=first
                state.active=0
            }
        }
    }
}
@MainActor extension Hub {
    func saveFiles(_ s:Session,all:Bool=false,path:String?=nil){
        guard active===s,!checking,!inBatch,!s.speaking else{error="Finish the active operation before saving.";return}
        do{try s.saveFiles(all ? s.drafts.keys.sorted():[path ?? s.file])}
        catch{s.refreshFiles();self.error=error.localizedDescription}
    }
    func requestClose(_ s:Session,_ name:String,in group:Int) {
        guard s.isLastTab(name),let draft=s.drafts[name] else{s.closeFile(name,group:group);return}
        guard let window=NSApp.keyWindow,window.attachedSheet==nil else{return}
        let alert=NSAlert()
        alert.messageText="Save changes to “"+name.leaf+"”?"
        alert.informativeText=name
        alert.addButton(withTitle:"Save")
        alert.addButton(withTitle:"Cancel").keyEquivalent="\u{1b}"
        alert.addButton(withTitle:"Discard").hasDestructiveAction=true
        alert.beginSheetModal(for:window){ [weak self,weak s] answer in
            guard let self,let s,self.active===s,s.drafts[name]?.text==draft.text else{return}
            if answer == .alertFirstButtonReturn {self.saveFiles(s,path:name);s.closeFile(name,group:group)}
            if answer == .alertThirdButtonReturn {s.closeFile(name,group:group,discard:true);s.onChange?()}
        }
    }
}
