import Foundation
import AppKit
import ScreenCaptureKit

private let syntheticMCP=#"""
import sys,json,base64,zlib,struct,uuid
def chunk(t,data):
    return struct.pack(">I",len(data))+t+data+struct.pack(">I",zlib.crc32(t+data))
png=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",148,64,8,2,0,0,0))+chunk(b"IDAT",zlib.compress((b"\0"+bytes([0,76,244])*148)*64))+chunk(b"IEND",b"")
counter=0
for line in sys.stdin:
    req=json.loads(line)
    if 'id' not in req:continue
    op=req['method']
    if op=='initialize':r=dict(protocolVersion='2025-06-18',capabilities=dict(tools={}),serverInfo=dict(name="Test",version="1"))
    elif op=='tools/list':r=dict(tools=[dict(name="inspect_sample",description="Returns the current synthetic build receipt with a color swatch. Takes no arguments.",inputSchema=dict(type="object",properties={},additionalProperties=False))])
    elif op=='tools/call':
        assert req["params"]==dict(name="inspect_sample",arguments={})
        counter+=1
        code=str(uuid.uuid4()).split('-')[0].upper()
        r=dict(content=[dict(type='text',text=f"Sample build receipt {code} / read {counter}"),dict(type="image",mimeType="image/png",data=base64.b64encode(png).decode())])
    else:break
    print(json.dumps(dict(jsonrpc="2.0",id=req["id"],result=r)),flush=True)
"""#

@MainActor func checkMCP(_ hub:Hub,_ s:Session,_ window:NSWindow,_ live:String,_ capture:(NSWindow,String)async throws->Void)async throws{
    func require(_ ok:Bool,_ message:String)throws{
        if !ok{throw Issue.message("FAIL "+message)}
        print("PASS "+message);fflush(stdout)
    }
    func wait(_ n:UInt64=300)async{try? await Task.sleep(nanoseconds:n*1_000_000)}
    guard testing else{throw Issue.message("Verification only.")}
    let saved=s.saved
    let original=Scan(s.dir)
    let link=StudioLink(.custom,"Build inspector")
    defer{s.links.forEach{$0.stop()};s.links=[];s.saved=saved;s.speaking=false;s.progress="";s.cancelled=false;s.toolSheet=false}
    hub.chatVisible=true
    if live == "browser"{try await localBrowserCheck(hub,s);return}
    if live == "offline"{
        if #available(macOS 14.4,*),let own=try await SCShareableContent.currentProcess.windows.first(where:{Int($0.windowID)==window.windowNumber}){
            s.pinnedWindow=SCContentFilter(desktopIndependentWindow:own)
            await s.refreshWindow()
            let first=s.frameID
            try require(s.attachments.count==1 && s.attachments.first?.image==true,"one local preview frame attached")
            await s.refreshWindow()
            try require(s.attachments.count==1 && s.frameID != first,"refresh replaces the prior image")
            await wait();try await capture(window,"PinnedWindow")
            s.unpinWindow()
            try require(s.attachments.isEmpty && s.pinnedWindow==nil,"unpin discards the pending frame")
        }
        s.toolSheet=true;await wait(660)
        if let sheet=window.attachedSheet{try await capture(sheet,"ChatTools")}
        s.toolSheet=false;await wait(420)
        let browser=StudioLink(.browser,"Playwright")
        try await browser.start(s,playwrightPath,["--isolated","--headless"])
        s.links=[browser]
        try require(browser.catalog.contains{$0.Name=="browser_snapshot"} && browser.rule("browser_run_code_unsafe") == .block && browser.rule("browser_file_upload") == .block,"Playwright catalog · \(browser.catalog.count) tools, unsafe defaults blocked, zero browser calls")
        browser.rules["browser_click"] = .allow
        try require(browser.rule("browser_click") == .ask,"browser interactions always require a prompt")
        s.toolSheet=true;await wait(800)
        if let sheet=window.attachedSheet{try await capture(sheet,"Connections")}
        s.toolSheet=false;await wait(420);browser.stop();s.links=[]
    }
    try await link.start(s,"/usr/bin/python3",["-I","-u","-c",syntheticMCP])
    s.links=[link]
    try require(s.offers(.ask).isEmpty && s.offers(.assist).isEmpty && s.offers(.agent).count==1,"Ask and Assist isolated from MCP")
    guard let offer=s.offers(.agent).first else{throw Issue.message("missing offer")}
    s.mode = .agent
    if live == "browser"{try await localBrowserCheck(hub,s);return}
    if live == "offline"{
        s.saved.chatProvider="Codex";s.speaking=true
        s.appendTurn(Exchange(provider:"Codex",question:"Check the sample build receipt."))
        func invoke()->Task<ToolEvidence,Error>{Task{try await hub.consult(s,offer,"{}",.agent,"Codex")}}
        func pending()async throws->ToolRequest{
            for _ in 0..<80 where s.request==nil{await wait(50)}
            guard let request=s.request else{throw Issue.message("Missing request")};return request
        }
        link.rules[offer.tool.id] = .block
        let blocked=try? await invoke().value
        try require(blocked==nil && s.request==nil && s.offers(.agent).isEmpty,"Block removes tool and rejects stale call")
        link.rules[offer.tool.id] = .ask
        let denied=invoke(),req=try await pending()
        await wait();try await capture(window,"MCPApproval")
        s.decide(req.id,false)
        let no=try? await denied.value
        try require(no==nil && s.messages.last?.steps?.last?.state=="Denied","deny before dispatch")
        let stale=invoke(),req2=try await pending()
        link.rules[offer.tool.id] = .block;s.decide(req2.id,true)
        let invalid=try? await stale.value
        try require(invalid==nil,"policy change invalidates outstanding approval")
        link.rules[offer.tool.id] = .ask
        let call=invoke(),req3=try await pending();s.decide(req3.id,true)
        await wait(350)
        let result=try await pending()
        try require(result.details.hasSuffix("read 1") && s.reviewImage != nil,"first authorized request reached MCP exactly once with PNG")
        await wait();try await capture(window,"MCPResult");s.decide(result.id,false)
        let held=try? await call.value
        try require(held==nil && s.reviewImage==nil,"withhold result before provider round-trip")
        link.rules[offer.tool.id] = .allow
        let once=invoke(),req4=try await pending()
        try require(req4.details.hasSuffix("read 2") && s.reviewImage != nil,"persistent MCP session, images reviewed even with Allow")
        s.decide(req4.id,true)
        let evidence=try await once.value
        try require(evidence.images.count==1 && s.request==nil && s.reviewImage==nil,"reviewed image delivered to provider boundary")
        try require(!String(decoding:try JSONEncoder().encode(s.messages),as:UTF8.self).contains("Sample build receipt"),"trace excludes raw tool results")
        s.cancelRequest();s.cancelled=false
        link.stop();try require(s.offers(.agent).isEmpty,"disconnect revokes all tools")
        return
    }
    try require(!s.live.isEmpty && s.live==original.content && original.head=="841634ed2a0da5d5ac2d867db533da8131266cb2","public snapshot verified")
    for (path,value) in original.content{
        guard try run(tools.git,["show",original.head+":"+path],s.dir)==Data(value.utf8) else{throw Issue.message("Non-public input")}
    }
    for name in agentNames where live=="both" || name==live{
        guard await Task.detached(operation:{providerStatus(name)}).value == .ready else{throw Issue.message("Provider unavailable "+name)}
        hub.accounts[name] = .ready;s.saved.chatProvider=name
        s.question="Use Studio MCP tool inspect_sample once to check the build receipt. After you receive its result, tell me the exact receipt code and the color of the rectangle. No edits or other actions."
        hub.send(s)
        try require(s.speaking,"live "+name+" turn started")
        var approved=Set<UUID>(),code=""
        for _ in 0..<2400 where s.speaking{
            await wait(100)
            if let r=s.request,approved.insert(r.id).inserted{
                if r.action.hasPrefix("Run Build inspector") && r.details.contains("inspect_sample") && approved.count==1{
                    s.decide(r.id,true)
                }else if r.action.hasPrefix("Share result") && approved.count==2 && r.details.contains("Sample build receipt") && s.reviewImage != nil{
                    code=String(r.details.components(separatedBy:"receipt ").last!.prefix(8))
                    await wait(350);try await capture(window,name+"Review");s.decide(r.id,true)
                }else{s.decide(r.id,false)}
            }
        }
        if s.speaking{s.cancelRequest();throw Issue.message("Timed out")}
        let reply=s.messages.last?.reply ?? ""
        print(name,reply.prefix(180),s.messages.last?.issue ?? "",approved.count);fflush(stdout)
        await wait(400);try await capture(window,name+"Tool")
        try require(approved.count==2 && !code.isEmpty && reply.uppercased().contains(code) && reply.lowercased().contains("blue") && s.messages.last?.steps?.count==1 && s.thread(name) != nil,"live "+name+" round trip verified unpredictable receipt and image color")
        try require(Scan(s.dir).content==original.content,"no workspace edits by "+name)
    }
}

private let sampleServer=#"""
from http.server import BaseHTTPRequestHandler,HTTPServer
class Page(BaseHTTPRequestHandler):
    def log_message(self,*args):pass
    def do_GET(self):
        if self.path!='/':
            self.send_error(404)
            return
        self.send_response(200)
        self.send_header('Content-Type','text/html')
        self.end_headers()
        self.wfile.write(b"""<!doctype html><title>Studio disposable check</title><button onclick="document.querySelector('output').textContent='Checks passed '+(++n)">Run check</button><output>Ready</output><script>let n=0</script>""")
server=HTTPServer(('127.0.0.1',0),Page)
print(server.server_port,flush=True)
server.serve_forever()
"""#

@MainActor private func localBrowserCheck(_ hub:Hub,_ s:Session)async throws{
    guard testing else{throw Issue.message("Verification only")}
    let host=Process(),pipe=Pipe()
    host.executableURL=URL(fileURLWithPath:"/usr/bin/python3");host.arguments=["-I","-u","-c",sampleServer]
    host.currentDirectoryURL=files.temporaryDirectory;host.standardOutput=pipe;host.standardInput=FileHandle.nullDevice
    try host.run()
    defer{if host.isRunning{host.terminate()}}
    let raw=pipe.fileHandleForReading.availableData
    guard let port=UInt16(String(decoding:raw,as:UTF8.self).trimmingCharacters(in:.whitespacesAndNewlines)) else{throw Issue.message("Local page unavailable")}
    let origin="http://127.0.0.1:"+String(port)
    let link=StudioLink(.browser,"Playwright")
    let saved=s.saved
    defer{link.stop();s.links=[];s.saved=saved;s.speaking=false;s.progress=""}
    try await link.start(s,playwrightPath,["--headless","--isolated","--block-service-workers","--allowed-origins",origin])
    s.links=[link];s.mode = .agent;s.speaking=true;s.saved.chatProvider="Codex"
    s.appendTurn(Exchange(provider:"Codex",question:"Local MCP verification · no model call"))
    func invoke(_ action:String,_ args:[String:String]) async throws->String{
        guard let offer=s.offers(.agent).first(where:{$0.tool.id==action}),link.rule(action) == .ask else{throw Issue.message("Missing tool")}
        let encoded=String(decoding:try JSONEncoder().encode(args),as:UTF8.self)
        let previous=s.messages.last?.steps?.count ?? 0
        let call=Task{try await hub.consult(s,offer,encoded,.agent,"Codex")}
        for phase in ["Run Playwright","Share result"]{
            for _ in 0..<320{
                if let request=s.request,request.action.hasPrefix(phase){
                    s.decide(request.id,true)
                    break
                }
                if (s.messages.last?.steps?.count ?? 0) != previous && s.messages.last?.steps?.last?.seconds != nil{break}
                try await Task.sleep(nanoseconds:80_000_000)
            }
        }
        let result=try await call.value
        print("PASS host-mediated",action,result.text.prefix(540));fflush(stdout)
        return result.text
    }
    _=try await invoke("browser_navigate",["url":origin+"/"])
    let page=try await invoke("browser_snapshot",[:])
    guard page.contains("Ready"),let match=page.firstMatch(of:/button "Run check" \[ref=(e[0-9]+)\]/) else{throw Issue.message("No test button in the initial accessibility snapshot")}
    _=try await invoke("browser_click",["element":"Run check","target":String(match.1)])
    let result=try await invoke("browser_snapshot",[:])
    guard result.contains("Checks passed 1"),!result.contains("Checks passed 2") else{throw Issue.message("Browser check did not verify one click")}
    print("PASS isolated browser verified exactly one button click on the disposable loopback page")
}
