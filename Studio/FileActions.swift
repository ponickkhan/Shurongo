import AppKit
import SwiftUI

@MainActor struct FileActions{
    let s:Session
    let hub:Hub
    var work:FileWork{s.work}
    var current:String{s.inventory.entries[s.cursor] != nil ? s.cursor:""}
    func parent(_ path:String)->String{s.inventory.entries[path]==true ? path:path.parentPath}
    func run(creating:Bool=false,_ body:()throws->Void){
        do{
            guard hub.active === s else{throw Issue.message("Return to this task before changing its files.")}
            guard creating || !s.dirty else{throw Issue.message("Save or discard your drafts before moving, renaming or deleting files.")}
            guard !s.speaking && !s.interactive && !hub.inBatch && !hub.checking else{throw Issue.message("Wait for the task or checks to finish before changing files.")}
            try body()
        }catch{s.refreshFiles();hub.error=error.localizedDescription}
    }
    func prompt(_ title:String,_ detail:String,_ verb:String,_ icon:String,field:NSView?=nil,danger:Bool=false,creating:Bool=false,done:@escaping ()throws->Void){
        guard let window=NSApp.mainWindow ?? NSApp.keyWindow ?? NSApp.windows.first(where:{$0.isVisible && $0.canBecomeMain}),window.attachedSheet==nil else{return}
        let alert=NSAlert()
        alert.messageText=title;alert.informativeText=detail
        alert.icon=NSImage(systemSymbolName:icon,accessibilityDescription:title)
        alert.accessoryView=field
        let go=alert.addButton(withTitle:verb)
        let cancel=alert.addButton(withTitle:"Cancel")
        cancel.keyEquivalent="\u{1b}"
        if danger{go.hasDestructiveAction=true;go.keyEquivalent="";cancel.keyEquivalent="\r"}
        if let text=field as? NSTextField{alert.window.initialFirstResponder=text}
        alert.beginSheetModal(for:window){response in
            if response == .alertFirstButtonReturn{run(creating:creating,done)}
        }
        if let text=field as? NSTextField{alert.window.makeFirstResponder(text);text.selectText(nil)}
    }
    func create(folder:Bool,in parent:String){
        run(creating:true){
            _=try work.folder(parent)
            let input=NSTextField(frame:NSRect(x:0,y:0,width:310,height:26))
            input.placeholderString=folder ? "Folder name":"File name and extension"
            prompt(folder ? "New Folder":"New File","In "+hub.projectName+(parent.isEmpty ? "":"/"+parent),"Create",folder ? "folder.badge.plus":"doc.badge.plus",field:input,creating:true){
                let name=input.stringValue
                try work.create(name,in:parent,folder:folder)
                s.changedItem(to:parent.child(name),folder:folder,action:folder ? "New folder":"New file")
            }
        }
    }
    func rename(_ path:String){
        run{
            let stamp=try ItemStamp(work.existing(path))
            let input=NSTextField(frame:NSRect(x:0,y:0,width:310,height:26))
            input.stringValue=path.leaf
            prompt("Rename "+(stamp.folder ? "Folder":"File"),path,"Rename","pencil",field:input){
                let name=input.stringValue
                guard name != path.leaf else{return}
                try moveNow(path,parent:path.parentPath,name:name,stamp:stamp)
            }
        }
    }
    func moveNow(_ path:String,parent:String,name:String,stamp:ItemStamp)throws{
        guard try ItemStamp(work.existing(path))==stamp else{throw Issue.message("The item changed. Select it again.")}
        try work.move(path,to:parent,named:name)
        s.changedItem(from:path,to:parent.child(name),folder:stamp.folder,action:path.parentPath==parent ? "Renamed":"Moved")
    }
    func move(_ path:String){
        run{
            let stamp=try ItemStamp(work.existing(path))
            let destinations=([""]+s.inventory.entries.filter{$0.value}.keys.sorted()).filter{!$0.under(path) && $0 != path.parentPath}
            guard !destinations.isEmpty else{throw Issue.message("Create another folder first.")}
            let menu=NSPopUpButton(frame:NSRect(x:0,y:0,width:320,height:28))
            menu.addItems(withTitles:destinations.map{$0.isEmpty ? hub.projectName:hub.projectName+" / "+$0})
            prompt("Move “"+path.leaf+"”","Choose a folder in this task.","Move","folder",field:menu){
                guard destinations.indices.contains(menu.indexOfSelectedItem) else{return}
                try moveNow(path,parent:destinations[menu.indexOfSelectedItem],name:path.leaf,stamp:stamp)
            }
        }
    }
    func remove(_ path:String){
        run{
            let stamp=try work.inventory(work.existing(path))
            let detail=stamp[""]?.folder==true ? "This includes all \(stamp.count-1) items inside the folder. ":""
            prompt("Move “"+path.leaf+"” to Trash?",detail+"Only "+s.saved.info.title+" on "+s.currentBranch+" will change. You can put it back from Trash.","Move to Trash","trash",danger:true){
                s.checkpoint("Before Trash · "+path,automatic:true)
                s.trashReceipt=try work.trash(path,matching:stamp)
                s.changedItem(from:path,action:"Moved to Trash")
            }
        }
    }
    func restore(){
        run{
            guard let item=s.trashReceipt else{return}
            try work.restore(item);s.trashReceipt=nil
            s.changedItem(to:item.original,folder:item.stamp.folder,action:"Put back")
        }
    }
    func drop(_ urls:[URL],in parent:String,local:Bool){
        run{
            guard let first=urls.first else{return}
            if local{
                let prefix=s.dir.standardizedFileURL.path+"/"
                guard urls.count==1,first.standardizedFileURL.path.hasPrefix(prefix) else{throw Issue.message("Move items within a single task.")}
                let path=String(first.standardizedFileURL.path.dropFirst(prefix.count))
                if path.parentPath==parent{return}
                try moveNow(path,parent:parent,name:path.leaf,stamp:ItemStamp(work.existing(path)))
            }else{
                let names=urls.map{$0.lastPathComponent}
                guard Set(names.map{$0.lowercased()}).count==urls.count else{throw Issue.message("Choose items with distinct names.")}
                for name in names{_=try work.destination(name,in:parent)}
                prompt(urls.count==1 ? "Copy “"+first.lastPathComponent+"” into this task?":"Copy \(urls.count) items into this task?","Destination  ·  "+hub.projectName+(parent.isEmpty ? "":"/"+parent)+"\nOriginals stay in place. Agents working in this task may read imported files. Leave out secrets and private data.","Copy","doc.on.doc"){
                    for url in urls{
                        try work.importCopy(url,in:parent)
                        let key=parent.child(url.lastPathComponent)
                        s.changedItem(to:key,folder:(try? ItemStamp(work.existing(key)).folder)==true,action:"Imported")
                    }
                }
            }
        }
    }
    func open(_ key:String,preview:Bool=false){
        s.openFile(key,preview:preview)
    }
    func attach(_ key:String){
        hub.chatVisible=true
        let binding=Binding<[Attachment]>(get:{s.attachments},set:{s.attachments=$0})
        let warning=Binding<String>(get:{s.fileWarning},set:{s.fileWarning=$0})
        AttachButton(items:binding,warning:warning).add([s.dir.appendingPathComponent(key)])
    }
}

extension Hub {
    func newItem(folder:Bool){
        guard let task=active else{return}
        let actions=FileActions(s:task,hub:self)
        actions.create(folder:folder,in:task.tree && showRail ? actions.parent(actions.current):"")
    }
}
