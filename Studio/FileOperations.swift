import Foundation
import AppKit
import Darwin

extension String {
    var leaf:String{(self as NSString).lastPathComponent}
    var parentPath:String{(self as NSString).deletingLastPathComponent}
    func child(_ name:String)->String{isEmpty ? name:self+"/"+name}
    func under(_ path:String)->Bool{self==path || hasPrefix(path+"/")}
}

struct Inventory:Equatable {
    var entries=[String:Bool]() // directory flag, including empty directories
    var status=[String:String]()
    var truncated=false
    var gitAvailable=false
    init(_ folder:URL?=nil){
        guard let folder else{return}
        if let walk=files.enumerator(atPath:folder.path){
            for case let path as String in walk {
                if entries.count>=1500{truncated=true;break}
                let url=folder.appendingPathComponent(path)
                if path.leaf.hasPrefix(".") || FileWork.skipped.contains(path.leaf.lowercased()){
                    walk.skipDescendants();continue
                }
                guard let v=try? url.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey,.isRegularFileKey]),
                      v.isSymbolicLink==false, v.isDirectory==true || v.isRegularFile==true else{walk.skipDescendants();continue}
                entries[path]=v.isDirectory==true
            }
        }
        guard files.fileExists(atPath:folder.appendingPathComponent(".git").path),let result=try? run(tools.git,["--no-optional-locks","-c","core.fsmonitor=false","status","--porcelain=v1","-z","--no-renames","--untracked-files=all","--ignore-submodules=all"],folder) else{return}
        gitAvailable=true
        for line in result.split(separator:0) where line.count>3{
            status[String(decoding:line.dropFirst(3),as:UTF8.self)]=String(decoding:line.prefix(2),as:UTF8.self)
        }
    }
}

struct ItemStamp:Equatable {
    let inode:UInt64
    let modified:Date
    let size:UInt64
    let folder:Bool
    init(_ url:URL)throws{
        let a=try files.attributesOfItem(atPath:url.path)
        let type=a[.type] as? FileAttributeType
        guard type == .typeRegular || type == .typeDirectory else{throw Issue.message("Links and special files are protected.")}
        inode=(a[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        modified=a[.modificationDate] as? Date ?? .distantPast
        size=(a[.size] as? NSNumber)?.uint64Value ?? 0
        folder=type == .typeDirectory
    }
}
struct TrashReceipt {
    let original:String
    let url:URL
    let stamp:ItemStamp
}
struct FileWork {
    static let skipped:Set<String>=["vendor","node_modules","dist","build","__pycache__",".venv"]
    static let reserved:Set<String>=["task-status","agents.md","claude.md"]
    let base:URL
    let anchor:UInt64
    init(_ dir:URL){
        base=dir.standardizedFileURL
        anchor=(try? ItemStamp(base).inode) ?? 0
    }
    static func valid(_ name:String)throws{
        guard !name.isEmpty, name==name.trimmingCharacters(in:.whitespacesAndNewlines), !name.hasPrefix("."), !name.contains("/"), !name.contains(":"),
              name.rangeOfCharacter(from:.controlCharacters)==nil,name.utf8.count<=255,!skipped.contains(name.lowercased()) else{
            throw Issue.message("Use a single visible name, without a slash, colon or leading or trailing spaces. Dependency and build folders are excluded.")
        }
    }
    func checkPath(_ path:String)throws{
        guard !path.isEmpty else{throw Issue.message("Choose a file or folder inside this task.")}
        for part in path.components(separatedBy:"/"){try Self.valid(part)}
        if Self.reserved.contains(path.components(separatedBy:"/")[0].lowercased()){throw Issue.message("This is a protected task instruction or coordination file.")}
    }
    func folder(_ path:String)throws->URL{
        guard anchor != 0,try ItemStamp(base).inode==anchor,base.resolvingSymlinksInPath().path==base.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(base.lastPathComponent).path else{throw Issue.message("Task folder changed. Reopen the workspace.")}
        var url=base
        if !path.isEmpty{
            try checkPath(path)
            for part in path.components(separatedBy:"/"){
                url.appendPathComponent(part)
                guard try ItemStamp(url).folder else{throw Issue.message("Choose an existing folder.")}
            }
        }
        return url
    }
    func existing(_ path:String)throws->URL{
        try checkPath(path)
        let url=try folder(path.parentPath).appendingPathComponent(path.leaf)
        _=try ItemStamp(url)
        return url
    }
    func destination(_ name:String,in parent:String)throws->URL{
        try Self.valid(name);try checkPath(parent.child(name))
        let url=try folder(parent).appendingPathComponent(name)
        var info=stat()
        guard lstat(url.path,&info) != 0,errno==ENOENT else{throw Issue.message("“"+name+"” already exists or is inaccessible. Choose another name.")}
        return url
    }
    func create(_ name:String,in parent:String,folder isFolder:Bool)throws{
        let url=try destination(name,in:parent)
        if isFolder{try files.createDirectory(at:url,withIntermediateDirectories:false)}
        else{try Data().write(to:url,options:.withoutOverwriting)}
    }
    func inventory(_ url:URL,importing:Bool=false)throws->[String:ItemStamp]{
        let rootStamp=try ItemStamp(url)
        var stamps=["":rootStamp],total=rootStamp.size
        if rootStamp.folder{
            var failure:Error?
            guard let it=files.enumerator(at:url,includingPropertiesForKeys:nil,errorHandler:{_,error in failure=error;return false}) else{throw Issue.message("Cannot inspect this folder.")}
            for case let child as URL in it{
                let key=String(child.path.dropFirst(url.path.count+1))
                if child.lastPathComponent != ".DS_Store"{try Self.valid(child.lastPathComponent)}
                let stamp=try ItemStamp(child)
                total+=stamp.size;stamps[key]=stamp
                if stamps.count>1500{throw Issue.message("This folder is too large for this workspace.")}
            }
            if let failure{throw failure}
        }
        if importing && total>16*1024*1024{throw Issue.message("Choose an item under 16 MB for this workspace.")}
        return stamps
    }
    func relocate(_ src:URL,_ dst:URL)throws{
        guard renamex_np(src.path,dst.path,UInt32(RENAME_EXCL))==0 else{throw NSError(domain:NSPOSIXErrorDomain,code:Int(errno))}
    }
    func move(_ path:String,to parent:String,named name:String)throws{
        let src=try existing(path)
        guard !parent.lowercased().under(path.lowercased()) else{throw Issue.message("A folder can’t move into itself.")}
        _=try inventory(src)
        let dest=try destination(name,in:parent)
        try relocate(src,dest)
    }
    func trash(_ path:String,matching before:[String:ItemStamp])throws->TrashReceipt{
        let src=try existing(path)
        guard try inventory(src)==before else{throw Issue.message("The selection changed. Check it again before moving it to Trash.")}
        var moved:NSURL?
        try files.trashItem(at:src,resultingItemURL:&moved)
        guard let url=moved as URL? else{throw Issue.message("Moved to Trash. Use Finder to put it back.")}
        return TrashReceipt(original:path,url:url,stamp:before[""]!)
    }
    func restore(_ receipt:TrashReceipt)throws{
        let dest=try destination(receipt.original.leaf,in:receipt.original.parentPath)
        guard try ItemStamp(receipt.url).inode==receipt.stamp.inode else{throw Issue.message("The item in Trash changed. Check Finder.")}
        try relocate(receipt.url,dest)
    }
    func importCopy(_ src:URL,in parent:String)throws{
        guard src.isFileURL,!src.path.contains("/.git/"),!src.path.contains("/.ssh/") else{throw Issue.message("Choose a regular local project item.")}
        let dst=try destination(src.lastPathComponent,in:parent)
        guard !dst.resolvingSymlinksInPath().path.under(src.resolvingSymlinksInPath().path) else{throw Issue.message("Choose a destination outside this folder.")}
        _=try inventory(src,importing:true)
        try files.copyItem(at:src,to:dst)
    }
}

@MainActor extension Session {
    func refreshFiles(){
        generation+=1
        let current=Inventory(dir)
        if inventory != current{inventory=current}
        update(readFiles(dir))
    }
    func reveal(_ path:String){
        tree=true;cursor=path;revealID+=1
    }
    func changedItem(from previous:String?=nil,to next:String?=nil,folder:Bool=false,action:String){
        let old=file
        refreshFiles()
        if let previous {
            editLayout{$0.relocate(previous,to:next)}
            if let next,!folder,!old.under(previous){select(next,edit:true)}
        }else if let next,!folder{select(next,edit:true)}
        record(action,[previous,next].compactMap{$0}.joined(separator:" → "))
        reveal(next ?? previous?.parentPath ?? "")
        onChange?()
    }
}
