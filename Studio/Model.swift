import AppKit
import SwiftUI
import SwiftTerm
import CryptoKit
import ScreenCaptureKit

let files = FileManager.default
let args = CommandLine.arguments
#if STUDIO_PREVIEW
let testing = args.contains("--studio-verify")
let studioFolder = "Shurongo Workspace Preview/Studio"
#else
let testing = false
let studioFolder = "Shurongo/Studio"
#endif
let root = testing ? files.temporaryDirectory.appendingPathComponent("studio-test-" + UUID().uuidString) :
    files.urls(for: .applicationSupportDirectory, in:.userDomainMask)[0].appendingPathComponent(studioFolder)
let stateFile=root.appendingPathComponent("workspace.json")
let clients=["Terminal","Codex","Claude Code"]
let home=files.homeDirectoryForCurrentUser.path
func program(_ label:String)->String? {
    if label=="Terminal" {return ShellProfile.preferred.executable}
    let name=label=="Codex" ? "codex":"claude"
    return [home+"/.local/bin", "/opt/homebrew/bin","/usr/local/bin"].map{$0+"/"+name}.first(where:files.isExecutableFile)
}
struct Descriptor:Codable { var id,title,branch,origin:String;var client:String? }
struct Entry:Codable,Hashable {var time=Date(); var path,action:String}
struct Saved:Codable {
    var info:Descriptor
    var selected:String
    var reviewed=[String:String]()
    var gone=Set<String>()
    var activity=[Entry]()
    var after:String?
    var points:[Snapshot]?
    var messages:[Exchange]?
    var chatProvider:String?
    var brief:String?
    var group:String?
    var stage:String?
    var upstream:[String]?
    var unit:WorkUnit?
    var flow:Flow?
    var choices:[String:Selection]?
    var mode:ChatMode?
    var threads:[String:String]?
    var proposals:[FileProposal]?
    var archived=false
    var pinned=false
    var collection:String?
    var important:Bool?
    var customTitle:String?
    var since=false
    var editor:EditorLayout?
}
struct Workspace:Codable {var focus:String;var sessions:[Saved];var baseline:[String:String];var books:[String:ReviewBook]?;var settings:Settings?}
enum Issue:LocalizedError {case message(String);var errorDescription:String? { if case .message(let s)=self{return s};return nil}}
func run(_ exe:String,_ a:[String],_ cwd:URL?=nil,provider:Bool=false)throws->Data {
    let p=Process(),out=Pipe()
    p.executableURL=URL(fileURLWithPath:exe)
    p.currentDirectoryURL=cwd
    p.environment=["SHURONGO_STUDIO_RUNTIME":tools.runtime,"PATH":tools.gitDirectory+":/usr/bin:/bin","GIT_EXEC_PATH":tools.gitDirectory,"HOME":root.path,"GIT_CONFIG_GLOBAL":"/dev/null","GIT_CONFIG_NOSYSTEM":"1","GIT_OPTIONAL_LOCKS":"0","LC_ALL":"en_US.UTF-8"]
    if provider{p.environment=providerEnvironment()}
    p.arguments=a;p.standardOutput=out;p.standardError=testing ? FileHandle.standardError : FileHandle.nullDevice
    try p.run()
    let data=out.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
    guard p.terminationStatus==0 else {if a.first=="integration" || a.first=="runner"{throw Issue.message("Isolated runner unavailable or stopped. Check Docker Desktop, the project’s verification image and Olonghon verification. No host fallback.")};throw Issue.message("Studio couldn’t open the project. Check the folder permissions and available storage.")}
    return data
}
func fixture(_ title:String?=nil)throws->Data {
    let path="fixture"
    return try run(tools.runtime,[path,root.path]+(title.map{["new",$0]} ?? []))
}
func supportedText(_ url:URL)->Bool{
    let allowed=["markdown","mdown","rst","csv","xml","ini","conf","c","h","cpp","cs","kt","dart","scss","less","rb","php","phtml","htm","cjs","jsx","java","vue","svelte","mjs","zsh","bash","lua","ex","exs","graphql","proto","py","md","json","txt","ts","tsx","js","css","html","toml","swift","rs","go","yml","yaml","sh","sql"]
    return allowed.contains(url.pathExtension.lowercased()) || url.pathExtension.isEmpty && url.lastPathComponent != "task-status"
}
func readFiles(_ directory:URL)->[String:String] {
    let folder=directory.resolvingSymlinksInPath()
    var result=[String:String](), bytes=0, count=0
    let skip=["vendor","node_modules","dist","build","__pycache__",".git",".venv"]
    guard let it=files.enumerator(atPath:folder.path) else{return [:]}
    for case let relative as String in it {
        count+=1
        if count>1500 {break}
        let url=folder.appendingPathComponent(relative)
        if skip.contains(url.lastPathComponent) || url.lastPathComponent.hasPrefix("."){it.skipDescendants();continue}
        guard supportedText(url),let v=try? url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]),v.isSymbolicLink != true,v.isRegularFile==true,let size=v.fileSize,size<=65536,bytes+size<=1048576,let string=try? String(contentsOf:url,encoding:.utf8) else{continue}
        bytes+=size
        result[relative]=string
    }
    return result
}
func history(_ folder:URL)->[String] {
    guard files.fileExists(atPath:folder.appendingPathComponent(".git").path) else{return []}
    guard let data=try? run(tools.git,["--no-pager","-c","core.fsmonitor=false","log","-5","--no-show-signature","--format=%h  %s"],folder) else{return []}
    return String(decoding:data,as:UTF8.self).split(separator:"\n").map(String.init)
}
struct Line {
    var old:Int?
    var new:Int?
    var sign:String
    var text:String
}
func lines(_ a:String?,_ b:String?)->[Line] {
    func split(_ s:String?)->[String]{
        guard let s,!s.isEmpty else{return []}
        return s.split(separator:"\n",omittingEmptySubsequences:false).map(String.init)
    }
    let x=split(a),y=split(b)
    var removed=Set<Int>(),added=Set<Int>()
    if x.count+y.count>2000 {
        removed=Set(x.indices);added=Set(y.indices)
    }else{
        for d in y.difference(from:x) {
            switch d {case .remove(let i,_,_):removed.insert(i);case .insert(let i,_,_):added.insert(i)}
        }
    }
    var result=[Line](),i=0,j=0
    while i<x.count || j<y.count {
        if removed.contains(i){result.append(Line(old:i+1,sign:"−",text:x[i]));i+=1}
        else if added.contains(j){result.append(Line(new:j+1,sign:"+",text:y[j]));j+=1}
        else if i<x.count && j<y.count {result.append(Line(old:i+1,new:j+1,sign:"",text:y[j]));i+=1;j+=1}
        else{break}
    }
    if result.last?.text=="" && (result.last?.sign=="" || x.isEmpty || y.isEmpty) {result.removeLast()}
    return result
}
final class SafeTerm: LocalProcessTerminalView {
    private var appliedPalette: StudioPalette?
    func applyTerminalPreferences(){
        let prefs=UserDefaults.standard
        let size=CGFloat(min(32,max(10,prefs.object(forKey:"terminalSize") as? Int ?? 14)))
        let configured=prefs.string(forKey:"terminalFont") ?? "Automatic"
        let face=["Automatic","Hack Nerd Font"].contains(configured) ? "HackNerdFontMono-Regular":configured
        let font=NSFont(name:face,size:size) ?? NSFont(name:"Menlo",size:size) ?? .monospacedSystemFont(ofSize:size,weight:.regular)
        if self.font != font { self.font=font }
        let spacing=CGFloat(min(2,max(1,prefs.object(forKey:"terminalHeight") as? Double ?? 1.2)))
        if lineSpacing != spacing {lineSpacing=spacing}
        let blink=prefs.object(forKey:"terminalBlink") as? Bool ?? true
        switch prefs.string(forKey:"terminalCursor"){
        case "bar":setCursorStyle(blink ? .blinkBar:.steadyBar)
        case "underline":setCursorStyle(blink ? .blinkUnderline:.steadyUnderline)
        default:setCursorStyle(blink ? .blinkBlock:.steadyBlock)
        }
    }
    func applyPalette(_ palette: StudioPalette) {
        guard appliedPalette != palette else { return }
        if appliedPalette?.light != palette.light { applyShurongoANSI(light: palette.light) }
        appliedPalette = palette
        nativeBackgroundColor = NSColor(SwiftUI.Color(palette.canvas))
        nativeForegroundColor = NSColor(SwiftUI.Color(palette.text))
        caretColor = NSColor(SwiftUI.Color(palette.link))
        selectedTextBackgroundColor = NSColor(SwiftUI.Color(palette.light ? 0xc8dbff : 0x375276))
        needsDisplay = true
    }
    override func requestOpenLink(source:TerminalView,request:TerminalLinkRequest){}
    override func requestOpenLink(source:TerminalView,link:String,params:[String:String]){}
    func endSession(){
        // Interactive zsh ignores TERM. Hang up only our own live PTY leader.
        let pid=process.shellPid
        if pid>1,process.running,process.childfd>=0,tcgetpgrp(process.childfd)==pid,getpgid(pid)==pid{
            _=Darwin.kill(pid,SIGHUP)
        }
        terminate()
    }
    override func paste(_ sender:Any) {
        guard let text=NSPasteboard.general.string(forType:.string), !text.isEmpty else{return}
        if text.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) {
            let w=NSAlert();w.messageText="This paste could run a command"
            w.informativeText="Paste one line at a time without control characters in Studio."
            w.runModal();return
        }
        super.paste(sender)
    }
}
@MainActor final class Session: NSObject,ObservableObject,LocalProcessTerminalViewDelegate,Identifiable {
    let id:String
    let dir:URL
    let base:[String:String]
    @Published var saved:Saved
    @Published var live:[String:String]
    @Published var log:[String]
    @Published var layout=EditorLayout()
    @Published var drafts=[String:EditorDraft]()
    @Published var lastAgentEdits=[String:String]()
    @Published var navigation:NavigationRequest?
    @Published var jump:EditorJump?
    @Published var reviewMode=false
    var editorToken=UUID()
    var editorSync:Task<Void,Never>?
    var positions=[String:FilePosition]()
    @Published var activity=false
    @Published var attachments=[Attachment]()
    @Published var fileWarning=""
    @Published var question=""
    @Published var allowEdits=false
    @Published var proposalID:UUID?
    @Published var showProposal=true
    @Published var progress=""
    @Published var partial=""
    @Published var speaking=false
    @Published var unread=false
    @Published var pinnedWindow:SCContentFilter?
    @Published var takingFrame=false
    var frameID:UUID?
    @Published var links=[StudioLink]()
    @Published var toolSheet=false
    @Published var reviewImage:Data?
    var activeLink:StudioLink?
    var planning=false
    var turnProcess:Process?
    @Published var request:ToolRequest?
    private var decision:Bool?
    func decide(_ id:UUID,_ allowed:Bool){
        guard request?.id==id,decision==nil else{return}
        decision=allowed
    }
    func waitForDecision(_ prompt:ToolRequest)async->Bool{
        guard request==nil else{return false}
        request=prompt;decision=nil
        let deadline=Date().addingTimeInterval(600)
        defer{request=nil;decision=nil}
        while !cancelled && !Task.isCancelled && Date()<deadline{
            if let decision{return decision}
            try? await Task.sleep(nanoseconds:80_000_000)
        }
        return false
    }
    var cancelled=false
    struct Shell:Identifiable{
        let id=UUID()
        let view:SafeTerm
        let name:String
        var label:String
        var badge:String
        var running=true
    }
    @Published var shells=[Shell]()
    @Published var selectedShell:UUID?
    var profileKey:String {ShellProfile.projectKey(dir.deletingLastPathComponent())}
    var defaultProfile:ShellProfile {ShellProfile.preferred(in:dir.deletingLastPathComponent())}
    var online:Bool{shells.contains{$0.running}}
    var agentShell:Shell?{shells.first{$0.running && agentNames.contains($0.name)}}
    @Published var tree=true
    @Published var inventory=Inventory()
    @Published var trashReceipt:TrashReceipt?
    @Published var cursor=""
    @Published var revealID=0
    var generation=0
    lazy var work=FileWork(dir)
    var terminal:SafeTerm?{shells.first{$0.id==selectedShell}?.view}
    func activateShell(_ id:UUID?){
        selectedShell=id;activity=false
        DispatchQueue.main.async{[weak self] in
            guard let self,self.selectedShell==id,let v=self.terminal else{return}
            v.window?.makeFirstResponder(v)
        }
    }
    func moveShell(_ id:UUID,by distance:Int){
        guard let index=shells.firstIndex(where:{$0.id==id}) else{return}
        let target=min(shells.count-1,max(0,index+distance))
        guard target != index else{return}
        var reordered=shells
        let shell=reordered.remove(at:index)
        reordered.insert(shell,at:target)
        shells=reordered
    }
    func renameShell(_ id:UUID,to value:String){
        guard let i=shells.firstIndex(where:{$0.id==id}) else{return}
        let label=String(value.trimmingCharacters(in:.whitespacesAndNewlines).prefix(40))
        guard !label.isEmpty else{return}
        shells[i].label=label
    }
    func closeShell(_ id:UUID){
        guard let index=shells.firstIndex(where:{$0.id==id}) else{return}
        let item=shells.remove(at:index)
        if item.running{item.view.endSession()}
        if selectedShell==id{activateShell(shells.isEmpty ? nil:shells[min(index,shells.count-1)].id)}
        record("Closed "+item.label,"");onChange?()
    }
    func stopShells(){for item in shells where item.running{item.view.endSession()}}
    var onChange:(()->Void)?
    @Published var currentBranch=""
    @Published var head=""
    private(set) var changed=[String]()
    func refreshChanges(){
        changed=Set(base.keys).union(live.keys).filter{live[$0] != base[$0]}.sorted()
    }
    var unseen:[String]{Set(changed).union(saved.reviewed.keys).union(saved.gone).filter{before($0,true) != live[$0]}.sorted()}
    var visible:[String]{changed}
    var file:String{layout.current?.path ?? ""}
    var client:String{saved.info.client ?? "Terminal"}
    var dirty:Bool{!drafts.isEmpty}
    var conflict:Bool{drafts.contains{$0.value.conflicts(with:live[$0.key])}}
    var status:String{request != nil ? "Approval":speaking ? "Answering":online ? "Live":saved.stage ?? (terminal==nil ? "Idle":"Exited")}
    init(_ saved:Saved,_ base:[String:String],_ directory:URL,local:URL?=nil) {
        self.id=saved.info.id;self.saved=saved;self.base=base
        let folder=local ?? directory.appendingPathComponent(saved.info.id)
        dir=folder;live=readFiles(folder);log=history(folder)
        super.init();refreshChanges();restoreEditors()
    }
    func before(_ name:String,_ since:Bool)->String? {
        if since && saved.gone.contains(name){return nil}
        return since ? saved.reviewed[name] ?? base[name] : base[name]
    }
    func reviewed(_ name:String)->Bool{(saved.reviewed[name] != nil || saved.gone.contains(name)) && live[name] == before(name,true)}
    func record(_ action:String,_ name:String){
        saved.activity.insert(Entry(path:name,action:action),at:0)
        if saved.activity.count>100{saved.activity.removeLast()}
    }
    func update(_ snapshot:[String:String]){
        guard snapshot != live else{return}
        let old=live
        live=snapshot;refreshChanges()
        for path in Set(snapshot.keys).union(old.keys).sorted() where old[path] != snapshot[path] {
            record(snapshot[path]==nil ? "Removed":old[path]==nil ? "Created":"Edited",path)
        }
        onChange?()
    }
    func setReview() {
        guard !dirty && !conflict else{return}
        let name=file
        guard readFiles(dir)[name]==live[name] else{return}
        if reviewed(name) {
            saved.reviewed[name]=nil;saved.gone.remove(name);record("Reopened",name)
        }else{
            if let s=live[name]{saved.reviewed[name]=s;saved.gone.remove(name)}
            else{saved.gone.insert(name);saved.reviewed[name]=nil}
            record("Reviewed",name)
        }
        onChange?()
    }
    func start(_ name:String,brief:String?=nil,profile requested:ShellProfile?=nil){
        let profile = name=="Terminal" ? (requested ?? defaultProfile) : .zsh
        guard name=="Terminal" || !online,let exe=(name=="Terminal" ? profile.executable:approvedClient(name)?.path) else{return}
        if agentNames.contains(name){checkpoint("Before starting "+name,automatic:true)}
        if shells.isEmpty{saved.info.client=name}
        // A new tab inherits the visible panel geometry before the first prompt.
        let size=terminal.flatMap { $0.window == nil ? nil : $0.bounds.size } ?? NSSize(width:900,height:210)
        let v=SafeTerm(frame:NSRect(origin:.zero,size:size))
        v.minimumContrastRatio=4.5
        v.applyTerminalPreferences()
        v.applyPalette(.current)
        v.processDelegate=self
        let baseName = name=="Terminal" ? (profile == .personal ? "My Zsh" : profile.name) : name
        var label=baseName, ordinal=1
        while shells.contains(where:{$0.label==label}) {
            ordinal+=1
            label=baseName+" "+String(ordinal)
        }
        let shell=Shell(view:v,name:name,label:label,badge:name == "Terminal" ? profile.badge:name)
        shells.append(shell);selectedShell=shell.id;activity=false
        var env=["SHURONGO_STUDIO_RUNTIME="+tools.runtime,"HOME="+home,"USER="+NSUserName(),"LANG=en_US.UTF-8","TERM=xterm-256color","COLORTERM=truecolor","PATH="+(tools.git as NSString).deletingLastPathComponent+":"+home+"/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin","SHELL="+(name=="Terminal" ? exe:"/bin/zsh"),"TMPDIR="+NSTemporaryDirectory(),"HISTFILE=/dev/null","PROMPT=%F{cyan}%1~%f %F{green}❯%f ","PYTHONDONTWRITEBYTECODE=1"]
        if name=="Terminal",profile == .personal {
            // A real login shell owns its prompt, history and startup files. The
            // clean profiles and agents below keep their separate environments.
            env.removeAll{$0.hasPrefix("HISTFILE=") || $0.hasPrefix("PROMPT=")}
            env.append("TERM_PROGRAM=Shurongo")
            v.startProcess(executable:exe,args:profile.arguments,environment:env,currentDirectory:dir.path)
        } else if name=="Terminal" {
            if profile.name=="bash" {
                env.append("PS1=\\W $ ")
                // Bash was explicitly selected. Don't prompt to change the Mac's login shell.
                env.append("BASH_SILENCE_DEPRECATION_WARNING=1")
            }
            // Pass executable and arguments separately from the fixed startup command.
            let args=["-f","-c","git --no-optional-locks -c core.fsmonitor=false status --short; exec \"$@\"","studio",exe]+profile.arguments
            v.startProcess(executable:"/bin/zsh",args:args,environment:env,currentDirectory:dir.path)
        } else {
            v.startProcess(executable:exe,args:brief.map{[$0]} ?? [],environment:env,currentDirectory:dir.path)
        }
        record("Started "+name,"");onChange?()
    }
    func processTerminated(source:TerminalView,exitCode:Int32?){
        if let i=shells.firstIndex(where:{$0.view === source}){shells[i].running=false;record("Exited "+shells[i].label,"");onChange?()}
    }
    func processFailedToStart(source:TerminalView,error:LocalProcessError){if let i=shells.firstIndex(where:{$0.view === source}){shells[i].running=false;record("Launch failed","");onChange?()}}
    func sizeChanged(source:LocalProcessTerminalView,newCols:Int,newRows:Int){}
    func setTerminalTitle(source:LocalProcessTerminalView,title:String){}
    func hostCurrentDirectoryUpdate(source:TerminalView,directory:String?){}
}
