import SwiftUI
import AppKit
import Security
import SwiftTerm

// Provider marks and signing requirements match Shurongo AgentDesign and InvestigationApproval.
struct ClientMark: View {
    let kind: String
    var size: CGFloat = 22
    var body: some View { TerminalClientGlyph(kind:kind, size:size, ink:.primary) }
}

struct ClientIdentity{
    let provider:String
        var identifier: String { provider=="Claude Code" ? "com.anthropic.claude-code" : "codex" }
        var team: String { provider=="Claude Code" ? "Q6L2SF6YDW" : "2DC432GLL2" }
        func requirement() -> SecRequirement? {
            let condition = """
            identifier "\(identifier)" and anchor apple generic and
            certificate 1[field.1.2.840.113635.100.6.2.6] exists and
            certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
            certificate leaf[subject.OU] = "\(team)"
            """
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(condition as CFString, [], &requirement) == errSecSuccess else { return nil }
            return requirement
        }
}
enum ProviderStatus:String{
    case unknown="Check sign-in",checking="Checking…",ready="Signed in",login="Sign in",missing="Not installed",unsafe="Unverified app",retry="Check again"
}
func approvedClient(_ name:String)->URL?{
    guard agentNames.contains(name),let path=program(name) else{return nil}
    let url=URL(fileURLWithPath:path).resolvingSymlinksInPath()
    var code:SecStaticCode?
    guard let req=ClientIdentity(provider:name).requirement(),
          SecStaticCodeCreateWithPath(url as CFURL,[],&code)==errSecSuccess,let code,
          SecStaticCodeCheckValidity(code,[],req)==errSecSuccess else{return nil}
    return url
}
func providerStatus(_ name:String)->ProviderStatus{
    guard program(name) != nil else{return .missing}
    guard let exe=approvedClient(name) else{return .unsafe}
    let proc=Process()
    proc.executableURL=exe
    proc.arguments=name=="Codex" ? ["login","status"]:["auth","status"]
    proc.standardInput=FileHandle.nullDevice
    proc.standardOutput=FileHandle.nullDevice
    proc.standardError=FileHandle.nullDevice
    proc.currentDirectoryURL=URL(fileURLWithPath:"/")
    proc.environment=["HOME":home,"PATH":"/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin","USER":NSUserName(),"SHELL":"/bin/zsh","LANG":"en_US.UTF-8","TMPDIR":NSTemporaryDirectory()]
    do{try proc.run()}catch{return .retry}
    for _ in 0..<100{
        if !proc.isRunning{return proc.terminationStatus==0 ? .ready : proc.terminationStatus==1 ? .login:.retry}
        usleep(80000)
    }
    if proc.isRunning{proc.terminate()}
    return .retry
}
extension Hub{
    func status(_ name:String)->ProviderStatus{accounts[name] ?? (program(name)==nil ? .missing:.unknown)}
    func refreshAccount(_ name:String,force:Bool=false){
        guard agentNames.contains(name),status(name) != .checking,force || accounts[name]==nil else{return}
        if testing{accounts[name]=testingAccount;return}
        accounts[name] = .checking
        Task{
            let value=await Task.detached(priority:.userInitiated){providerStatus(name)}.value
            accounts[name]=value
        }
    }
    func connected(_ name:String)->Bool{!agentNames.contains(name) || status(name) == .ready}
}
struct AccountControl:View{
    @EnvironmentObject var hub:Hub
    let name:String
    @State var showing=false
    var body:some View{
        let state=hub.status(name)
        Button{showing=true}label:{
            HStack(spacing:5){
                if state == .checking{ProgressView().controlSize(.mini)}
                else{symbol(state == .ready ? "checkmark.circle.fill":"person.crop.circle",12).foregroundStyle(state == .ready ? teal:gold)}
                Text(state.rawValue).font(.system(size:12,weight:.medium))
            }.foregroundStyle(state == .ready ? muted:ink).frame(height:27).contentShape(Rectangle())
        }.buttonStyle(.plain).help("Manage "+name+" sign-in")
        .task(id:name){hub.refreshAccount(name)}
        .sheet(isPresented:$showing){AccountSheet(name:name).environmentObject(hub)}
    }
}
struct AccountSheet:View{
    @EnvironmentObject var hub:Hub
    @Environment(\.dismiss) var dismiss
    let name:String
    @State var console:SafeTerm?
    @State var ended=false
    var state:ProviderStatus{hub.status(name)}
    var guidance:String{
        switch state{
        case .ready:return "Studio uses the existing \(name) sign-in on this Mac. You can return to your draft."
        case .missing,.unsafe:return "Install the official signed \(name) command-line app, then check again. Studio looks in ~/.local/bin, /opt/homebrew/bin and /usr/local/bin."
        case .checking:return "Checking the installed app on this Mac…"
        case .retry:return "The sign-in check didn’t finish. Check again or restart sign-in."
        default:return "Continue with \(name) to sign in. Your provider may open a browser. Complete the steps there, then return here. Never paste passwords or access tokens into chat."
        }
    }
    var body:some View{
        VStack(alignment:.leading,spacing:15){
            HStack{ClientMark(kind:name);Text(name).font(.title2.bold());Spacer();Text(state.rawValue).foregroundStyle(state == .ready ? teal:muted)}
            Text(guidance).lineSpacing(3).fixedSize(horizontal:false,vertical:true)
            if let console,!ended{
                TermSurface(v:console).frame(height:215).padding(8).background(paper,in:RoundedRectangle(cornerRadius:8))
                Text("Finish in the provider window or follow the instructions above.").font(.callout).foregroundStyle(muted)
            }
            if ended && state == .login{Text("Sign-in wasn’t completed. Your draft is still here.").foregroundStyle(gold)}
            rule()
            HStack{
                Button("Check again"){hub.refreshAccount(name,force:true)}.disabled(state == .checking)
                Spacer()
                Button(state == .ready ? "Done":"Close"){dismiss()}.keyboardShortcut(.cancelAction)
                if (state == .login || state == .retry || state == .unknown) && (console==nil || ended){
                    Button("Sign in with "+name){start()}.buttonStyle(.borderedProminent)
                }
            }
        }.padding(22).frame(width:560).background(paper)
        .onDisappear{if let c=console,c.process.running{c.terminate()}}
        .task(id:console.map{ObjectIdentifier($0)}) {
            guard let c=console else{return}
            while c.process.running && !Task.isCancelled{try? await Task.sleep(nanoseconds:400_000_000)}
            if !Task.isCancelled{ended=true;hub.refreshAccount(name,force:true)}
        }
    }
    func start(){
        guard !testing,let tool=approvedClient(name) else{hub.refreshAccount(name,force:true);return}
        let term=SafeTerm(frame:NSRect(x:0,y:0,width:510,height:215))
        term.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        term.applyPalette(.current)
        term.startProcess(executable:tool.path,args:name=="Codex" ? ["login"]:["auth","login"],
                          environment:["HOME="+home,"PATH=/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin","USER="+NSUserName(),"SHELL=/bin/zsh","LANG=en_US.UTF-8","TMPDIR="+NSTemporaryDirectory(),"TERM=xterm-256color"],currentDirectory:"/")
        ended=false;console=term
    }
}
