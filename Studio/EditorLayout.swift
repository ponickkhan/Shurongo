import Foundation

enum EditorSplit:String,Codable { case right, below }
enum FilePresentation:String,Codable { case source, reading, changes, head, other, disk }
struct FilePosition:Codable,Equatable {
    var location=0, length=0
    var scroll=0.0
}
struct FileTab:Codable,Equatable {
    var path:String
    var pinned=false
    var preview=false
    var mode:FilePresentation = .source
    var peer:String?
    var position=FilePosition()
}
struct EditorGroup:Codable,Equatable {
    var tabs:[FileTab]=[]
    var selected=""
    var current:FileTab? { tabs.first{$0.path==selected} }
    var pinCount:Int { tabs.prefix(while:{$0.pinned}).count }
    mutating func take(_ path:String)->FileTab? {
        guard let i=tabs.firstIndex(where:{$0.path==path}) else{return nil}
        let tab=tabs.remove(at:i)
        if selected==path { selected=tabs.isEmpty ? "":tabs[min(i,tabs.count-1)].path }
        return tab
    }
    mutating func insert(_ tab:FileTab, at destination:Int?=nil) {
        let limit=pinCount
        let pos=destination ?? (tab.pinned ? limit:tabs.count)
        tabs.insert(tab,at:tab.pinned ? max(0,min(limit,pos)):max(limit,min(tabs.count,pos)))
        selected=tab.path
    }
}
struct EditorLayout:Codable,Equatable {
    var groups=[EditorGroup()]
    var active=0
    var axis:EditorSplit = .right
    var fraction=0.5
    var closed=[FileTab]()
    var focusMode=false
    var follow=false
    var current:FileTab? {groups[active].current}
    var paths:Set<String> {Set(groups.flatMap{$0.tabs.map(\.path)})}
    mutating func normalize() {
        if groups.isEmpty {groups=[EditorGroup()]}
        groups=Array(groups.prefix(2))
        fraction=max(0.2,min(0.8,fraction))
        for i in groups.indices {
            var seen=Set<String>()
            groups[i].tabs.removeAll{$0.path.isEmpty || !seen.insert($0.path).inserted}
            if groups[i].current==nil {groups[i].selected=groups[i].tabs.first?.path ?? ""}
        }
        active=max(0,min(active,groups.count-1))
        if groups.count==2,let empty=groups.firstIndex(where:{$0.tabs.isEmpty}) {
            groups.remove(at:empty); active=0
        }
    }
    mutating func open(_ path:String,mode:FilePresentation,preview:Bool=false,group:Int?=nil,peer:String?=nil) {
        let target=group ?? active
        guard !path.isEmpty,groups.indices.contains(target) else{return}
        active=target
        var pane=groups[target]
        if let i=pane.tabs.firstIndex(where:{$0.path==path}) {
            pane.selected=path
            if !preview {pane.tabs[i].preview=false}
            pane.tabs[i].mode=mode; pane.tabs[i].peer=peer
        } else {
            var index:Int?
            if preview,let i=pane.tabs.firstIndex(where:{$0.preview && !$0.pinned}) {
                index=i; pane.tabs.remove(at:i)
            }
            pane.insert(FileTab(path:path,preview:preview,mode:mode,peer:peer),at:index)
        }
        groups[target]=pane
        closed.removeAll{$0.path==path}
    }
    mutating func keep(_ path:String) {
        for i in groups.indices {
            if let j=groups[i].tabs.firstIndex(where:{$0.path==path}) {groups[i].tabs[j].preview=false}
        }
    }
    mutating func pin(_ path:String,in group:Int) {
        guard groups.indices.contains(group),var tab=groups[group].take(path) else{return}
        tab.pinned.toggle();tab.preview=false
        groups[group].insert(tab,at:groups[group].pinCount);active=group
    }
    mutating func split(_ direction:EditorSplit,path:String,mode:FilePresentation) {
        guard !path.isEmpty else{return}
        axis=direction
        if groups.count==1 {
            if groups[0].tabs.isEmpty {open(path,mode:mode);return}
            groups.append(EditorGroup());fraction=0.5
        }
        open(path,mode:mode,group:1-active)
    }
    mutating func move(_ path:String,from:Int,to:Int,at index:Int) {
        guard groups.indices.contains(from),groups.indices.contains(to),
              var tab=groups[from].take(path) else{return}
        if let prior=groups[to].take(path),prior.pinned {tab.pinned=true}
        tab.preview=false
        groups[to].insert(tab,at:index);active=to
        normalize()
    }
    mutating func join() {
        guard groups.count==2 else{return}
        var pane=groups[active]
        for var tab in groups[1-active].tabs where !pane.tabs.contains(where:{$0.path==tab.path}) {
            tab.preview=false
            pane.insert(tab)
        }
        pane.selected=groups[active].selected
        groups=[pane]; active=0
    }
    mutating func close(_ path:String,in group:Int) {
        guard groups.indices.contains(group),var tab=groups[group].take(path) else{return}
        normalize()
        if !paths.contains(path) {
            tab.preview=false
            closed.removeAll{$0.path==path}
            closed=Array(([tab]+closed).prefix(25))
        }
    }
    mutating func reopen() {
        guard !closed.isEmpty else{return}
        let tab=closed.removeFirst()
        if !paths.contains(tab.path){groups[active].insert(tab)}
    }
    mutating func relocate(_ path:String,to newPath:String?) {
        func map(_ tab:FileTab)->FileTab? {
            guard tab.path==path || tab.path.hasPrefix(path+"/") else{return tab}
            guard let newPath else{return nil}
            var next=tab; next.path=newPath+tab.path.dropFirst(path.count)
            return next
        }
        for i in groups.indices {
            let next=groups[i].current.flatMap(map)?.path
            groups[i].tabs=groups[i].tabs.compactMap(map)
            groups[i].selected=next ?? ""
        }
        closed=closed.compactMap(map)
        normalize()
    }
}

struct EditorDraft {
    let original:String
    var text:String
    func conflicts(with disk:String?)->Bool {
        guard let disk else{return true}
        return !original.utf8.elementsEqual(disk.utf8)
    }
}
