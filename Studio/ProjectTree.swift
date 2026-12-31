import SwiftUI
import AppKit

private final class TreeNode:NSObject{
    let path:String
    let folder:Bool
    var children=[TreeNode]()
    init(_ path:String,_ folder:Bool){self.path=path;self.folder=folder}
}
private struct NodeLabel:View{
    let path:String
    let folder:Bool
    var expanded:Bool
    let git:String
    let shared:Bool
    let reviewed:Bool
    var mark:String{git=="??" ? "U":git.trimmingCharacters(in:.whitespaces)}
    var body:some View{
        HStack(spacing:8){
            if folder{SourceMark(path:path,folder:true,expanded:expanded)}
            else{fileIcon(path)}
            Text(path.leaf).lineLimit(1).truncationMode(.middle).font(.system(size:12.5,weight:folder ? .medium:.regular)).foregroundStyle(ink)
            Spacer(minLength:2)
            if shared{symbol("square.on.square",11).foregroundStyle(gold)}
            if reviewed{symbol("checkmark",10).foregroundStyle(teal)}
            if !mark.isEmpty{
                Text(mark).font(mono(10)).foregroundStyle(mark.contains("D") ? coral:mark.contains("M") ? gold:teal)
            }
        }.padding(.trailing,6).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading)
    }
}
private final class FileRow:NSTableRowView{
    override func drawSelection(in dirtyRect:NSRect){
        NSColor(blue).withAlphaComponent(isEmphasized ? 0.18:0.11).setFill()
        NSBezierPath(roundedRect:bounds.insetBy(dx:3,dy:0),xRadius:6,yRadius:6).fill()
    }
}

private final class TreeMenuItem:NSMenuItem{
    var actionBlock:(()->Void)?
    @objc func fire(){actionBlock?()}
}
final class ProjectOutline:NSOutlineView,NSOutlineViewDataSource,NSOutlineViewDelegate{
    var palette = StudioPalette.current
    private var top=TreeNode("",true)
    private var nodes=[String:TreeNode]()
    private var snapshot=Inventory()
    private var search=""
    private var selectedPath=""
    private var reveal = -1
    private var shared=Set<String>()
    private var reviewed=Set<String>()
    private var collapsed=Set<String>()
    private var rebuilding=false
    var actions:FileActions!
    var currentPath:String{selectedRow<0 ? "":(item(atRow:selectedRow) as? TreeNode)?.path ?? ""}
    func configure(){
        let column=NSTableColumn(identifier:.init("file"))
        column.resizingMask = .autoresizingMask
        addTableColumn(column);outlineTableColumn=column
        headerView=nil;rowHeight=29;intercellSpacing=NSSize(width:1,height:1)
        indentationPerLevel=14;style = .sourceList
        backgroundColor = .clear;focusRingType = .none
        allowsMultipleSelection=false;allowsEmptySelection=true
        usesAutomaticRowHeights=false
        delegate=self;dataSource=self
        target=self;action=#selector(clickNode)
        doubleAction=#selector(doubleClickNode)
        registerForDraggedTypes([.fileURL])
        setDraggingSourceOperationMask([.move,.copy],forLocal:true)
        setDraggingSourceOperationMask(.copy,forLocal:false)
        draggingDestinationFeedbackStyle = .sourceList
        setAccessibilityLabel("Project files")
    }
    func render(_ a:FileActions,query:String,overlap:Set<String>,done:Set<String>){
        actions=a
        let s=a.s
        let key=s.cursor.isEmpty && reveal == -1 ? s.file:s.cursor
        let newReveal=reveal != s.revealID
        let reload=snapshot != s.inventory || query != search || shared != overlap || reviewed != done
        guard reload || selectedPath != key || newReveal else{return}
        rebuilding=true
        defer{rebuilding=false}
        let initial=reveal == -1
        if reload{
            if search.isEmpty && !initial{
                collapsed=Set(nodes.values.filter{$0.folder && !isItemExpanded($0) && row(forItem:$0) >= 0}.map{$0.path})
            }
            snapshot=s.inventory;search=query;shared=overlap;reviewed=done
            top=TreeNode("",true);nodes=[:]
            var visible=Set<String>()
            for key in snapshot.entries.keys where query.isEmpty || key.localizedCaseInsensitiveContains(query){
                var p=key
                while !p.isEmpty{visible.insert(p);p=p.parentPath}
            }
            for p in visible{nodes[p]=TreeNode(p,snapshot.entries[p] ?? true)}
            let order=nodes.values.sorted{a,b in a.folder != b.folder ? a.folder:a.path.localizedStandardCompare(b.path) == .orderedAscending}
            for node in order{(nodes[node.path.parentPath] ?? top).children.append(node)}
            reloadData()
            for node in order where node.folder && (!collapsed.contains(node.path) || !query.isEmpty){expandItem(node)}
        }
        reveal=s.revealID;selectedPath=key
        if let node=nodes[key]{
            if newReveal{
                var p=""
                for part in key.parentPath.split(separator:"/"){p=p.child(String(part));if let ancestor=nodes[p]{expandItem(ancestor)}}
            }
            let target=row(forItem:node)
            if target>=0{
                selectRowIndexes(IndexSet(integer:target),byExtendingSelection:false)
                if newReveal && !initial{scrollRowToVisible(target)}
            }
        }else{deselectAll(nil)}
    }
    func outlineViewItemDidExpand(_ notification:Notification){ refreshFolder(notification) }
    func outlineViewItemDidCollapse(_ notification:Notification){ refreshFolder(notification) }
    private func refreshFolder(_ notification:Notification){
        guard let node=notification.userInfo?["NSObject"] as? TreeNode else{return}
        let index=row(forItem:node)
        guard index>=0,let cell=view(atColumn:0,row:index,makeIfNecessary:false) as? NSHostingView<NodeLabel> else{return}
        cell.rootView.expanded=isItemExpanded(node)
    }
    func outlineView(_ v:NSOutlineView,numberOfChildrenOfItem item:Any?)->Int{((item as? TreeNode) ?? top).children.count}
    func outlineView(_ v:NSOutlineView,child i:Int,ofItem item:Any?)->Any{((item as? TreeNode) ?? top).children[i]}
    func outlineView(_ v:NSOutlineView,isItemExpandable item:Any)->Bool{(item as? TreeNode)?.folder==true}
    func outlineView(_ v:NSOutlineView,rowViewForItem item:Any)->NSTableRowView?{FileRow()}
    func outlineView(_ v:NSOutlineView,viewFor column:NSTableColumn?,item:Any)->NSView?{
        guard let node=item as? TreeNode else{return nil}
        let path=node.path,git=snapshot.status[path] ?? ""
        let cell=NSHostingView(rootView:NodeLabel(path:path,folder:node.folder,expanded:isItemExpanded(node),git:git,shared:shared.contains(path),reviewed:reviewed.contains(path)))
        let states:[Character:String]=["M":"Modified","A":"Added","U":"Unmerged","D":"Deleted","T":"Type changed"]
        let status=git=="??" ? "Untracked":zip(["Staged","Working tree"],git).compactMap{label,flag in states[flag].map{label+" · "+$0}}.joined(separator:"\n")
        cell.toolTip=path+(status.isEmpty ? "":"\n"+status)
        cell.setAccessibilityLabel(path.leaf+" "+status)
        return cell
    }
    func outlineViewSelectionDidChange(_ notification:Notification){
        guard !rebuilding,let actions else{return}
        selectedPath=currentPath;actions.s.cursor=currentPath
    }
    @objc func clickNode(){
        if clickedRow>=0,let node=item(atRow:clickedRow) as? TreeNode,!node.folder{actions.open(node.path,preview:true)}
    }
    @objc func doubleClickNode(){
        guard clickedRow>=0,let node=item(atRow:clickedRow) as? TreeNode else{return}
        if !node.folder{actions.open(node.path);return}
        if isItemExpanded(node){collapseItem(node)}else{expandItem(node)}
    }
    override func keyDown(with event:NSEvent){
        if event.keyCode==36 || event.keyCode==76 {
            if !currentPath.isEmpty{actions.rename(currentPath)}
            return
        }
        super.keyDown(with:event)
    }
    override func performKeyEquivalent(with event:NSEvent)->Bool{
        guard window?.firstResponder === self else{return super.performKeyEquivalent(with:event)}
        let mods=event.modifierFlags.intersection([.command,.shift,.option,.control])
        let key=event.charactersIgnoringModifiers?.lowercased()
        if key=="n" && (mods == .command || mods == [.command,.shift]){
            actions.create(folder:mods.contains(.shift),in:actions.parent(currentPath));return true
        }
        if mods == .command && event.keyCode==51 && !currentPath.isEmpty{actions.remove(currentPath);return true}
        if mods == [.command,.shift] && key=="m" && !currentPath.isEmpty{actions.move(currentPath);return true}
        if mods == .command && key=="o",selectedRow>=0,let node=item(atRow:selectedRow) as? TreeNode{
            if node.folder{expandItem(node)}else{actions.open(node.path)}
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
    override func menu(for event:NSEvent)->NSMenu?{
        let index=row(at:convert(event.locationInWindow,from:nil))
        window?.makeFirstResponder(self)
        if index>=0{selectRowIndexes(IndexSet(integer:index),byExtendingSelection:false)}
        else{deselectAll(nil)}
        return menuForPath(currentPath)
    }
    func menuForPath(_ key:String)->NSMenu{
        let m=NSMenu()
        let a=actions!,parent=a.parent(key)
        func add(_ title:String,_ symbol:String,_ shortcut:String="",_ mods:NSEvent.ModifierFlags = .command,_ handler:@escaping ()->Void){
            let item=TreeMenuItem(title:title,action:#selector(TreeMenuItem.fire),keyEquivalent:shortcut)
            item.target=item;item.keyEquivalentModifierMask=mods;item.actionBlock=handler
            item.image=NSImage(systemSymbolName:symbol,accessibilityDescription:nil)
            m.addItem(item)
        }
        if !key.isEmpty && snapshot.entries[key]==false{
            add("Open","doc","o"){a.open(key)}
            add("Open to the Right","rectangle.split.2x1"){a.s.splitEditor(.right,path:key)}
            add("Open Below","rectangle.split.1x2"){a.s.splitEditor(.below,path:key)}
            if a.s.inventory.gitAvailable{add("Compare with HEAD","arrow.left.arrow.right"){a.s.openFile(key,mode:.head)}}
            add("Open with Default App","arrow.up.forward.app"){a.openDefault(key)}
            add("Open With…","macwindow.badge.plus"){a.openExternal(key,with:nil)}
            if !a.hub.direct{add("Attach to Chat","paperclip"){a.attach(key)}}
            m.addItem(.separator())
        }
        add("New File…","doc.badge.plus","n"){a.create(folder:false,in:parent)}
        add("New Folder…","folder.badge.plus","n",[.command,.shift]){a.create(folder:true,in:parent)}
        if !parent.isEmpty{
            add("New File at Project Root…","plus"){a.create(folder:false,in:"")}
            add("New Folder at Project Root…","folder"){a.create(folder:true,in:"")}
        }
        if !key.isEmpty{
            m.addItem(.separator())
            add("Rename…","pencil","\r",[]){a.rename(key)}
            add("Move to…","folder","m",[.shift,.command]){a.move(key)}
            add("Copy Relative Path","doc.on.doc"){NSPasteboard.general.clearContents();NSPasteboard.general.setString(key,forType:.string)}
            add("Reveal in Finder","magnifyingglass"){NSWorkspace.shared.activateFileViewerSelecting([a.s.dir.appendingPathComponent(key)])}
            m.addItem(.separator())
            add("Move to Trash…","trash","\u{8}"){a.remove(key)}
        }
        return m
    }
    func outlineView(_ v:NSOutlineView,pasteboardWriterForItem item:Any)->NSPasteboardWriting?{
        guard let node=item as? TreeNode,let url=try? actions.work.existing(node.path) else{return nil}
        return url as NSURL
    }
    func outlineView(_ v:NSOutlineView,validateDrop info:NSDraggingInfo,proposedItem item:Any?,proposedChildIndex index:Int)->NSDragOperation{
        let node=item as? TreeNode
        let folder=node?.folder==true ? node:nodes[node?.path.parentPath ?? ""]
        let local=(info.draggingSource as? ProjectOutline) === self
        if local && (folder?.path ?? "").under(currentPath){return []}
        v.setDropItem(folder,dropChildIndex:NSOutlineViewDropOnItemIndex)
        return local ? .move:.copy
    }
    func outlineView(_ v:NSOutlineView,acceptDrop info:NSDraggingInfo,item:Any?,childIndex index:Int)->Bool{
        accept(info.draggingPasteboard,parent:(item as? TreeNode)?.path ?? "",local:(info.draggingSource as? ProjectOutline) === self)
    }
    func accept(_ board:NSPasteboard,parent:String,local:Bool)->Bool{
        let urls=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL] ?? []
        guard !urls.isEmpty else{return false}
        let a=actions!
        DispatchQueue.main.async{a.drop(urls,in:parent,local:local)}
        return true
    }
}
struct NativeProjectTree:NSViewRepresentable{
    var palette = StudioPalette.current
    @ObservedObject var session:Session
    let actions:FileActions
    let query:String
    let shared:Set<String>
    let reviewed:Set<String>
    func makeNSView(context:Context)->NSScrollView{
        let view=NSScrollView()
        let outline=ProjectOutline()
        outline.configure()
        view.drawsBackground=false;view.hasVerticalScroller=true;view.autohidesScrollers=true;view.documentView=outline
        return view
    }
    func updateNSView(_ view:NSScrollView,context:Context){
        if let outline = view.documentView as? ProjectOutline, outline.palette != palette {
            outline.palette = palette
            outline.enumerateAvailableRowViews { row, _ in row.needsDisplay = true }
        }
        (view.documentView as? ProjectOutline)?.render(actions,query:query,overlap:shared,done:reviewed)
    }
}
