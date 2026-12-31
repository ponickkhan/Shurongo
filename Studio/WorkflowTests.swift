import Foundation
import AppKit
import PDFKit

@MainActor func workflowTests(_ hub:Hub,_ tasks:[Session])async throws{
    func expect(_ ok:Bool,_ name:String)throws{
        guard ok else{throw Issue.message("FAIL "+name)}
        print("PASS "+name);fflush(stdout)
    }
    func attempt(_ node:Step,_ n:Int)->[Step]{Array(repeating:node,count:n)}
    let base=tasks[0].dir
    let text=try Attachment.load(base.appendingPathComponent("src/checkout.py"))
    let imageURL=root.appendingPathComponent("sample.png")
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:10,pixelsHigh:10,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    try bitmap.representation(using:.png,properties:[:])!.write(to:imageURL)
    let picture=try Attachment.load(imageURL)
    let file=root.appendingPathComponent("sample.pdf")
    let pdf=CGContext(file as CFURL,mediaBox:nil,nil)!
    pdf.beginPDFPage(nil)
    let attr=NSAttributedString(string:"Demo PDF",attributes:[.font:NSFont.systemFont(ofSize:12)])
    pdf.textPosition=CGPoint(x:10,y:20);CTLineDraw(CTLineCreateWithAttributedString(attr),pdf)
    pdf.endPDFPage();pdf.closePDF()
    let extracted=try Attachment.load(file)
    try expect(extracted.text?.contains("Demo PDF")==true && picture.image && text.text != nil,"PDF text, screenshot and source imported")
    let hidden=root.appendingPathComponent(".env")
    try Data("redacted".utf8).write(to:hidden)
    let alias=root.appendingPathComponent("link.txt")
    try files.createSymbolicLink(at:alias,withDestinationURL:hidden)
    try expect((try? Attachment.load(hidden))==nil && (try? Attachment.load(alias))==nil && (try? Attachment.adding(text,to:[text]))==nil,"hidden, linked and duplicate files rejected")
    let large=root.appendingPathComponent("large.txt")
    try Data(repeating:65,count:65537).write(to:large)
    try expect((try? Attachment.load(large))==nil,"oversize text refused without truncation")
    for name in agentNames{
        let adapter=try ReplyFiles(),proc=Process()
        try adapter.wire(proc,name,"Please explain",false,[text,picture,extracted])
        let content=try String(contentsOf:adapter.dir.appendingPathComponent("input"),encoding:.utf8)
        try expect(content.contains("order_total") && content.contains("Demo PDF") && !content.contains(base.path) && !(proc.arguments ?? []).contains("Please explain"),name+" input contains file text, no original path or prompt in arguments")
        if name=="Codex"{
            let argv=proc.arguments!
            let path=argv[argv.firstIndex(of:"--image")!+1]
            let original=try Data(contentsOf:URL(fileURLWithPath:path))
            try expect(original==picture.data,"Codex image bytes intact")
        }else{
            let json=try JSONSerialization.jsonObject(with:Data(content.utf8)) as! [String:Any]
            let blocks=(json["message"] as! [String:Any])["content"] as! [[String:Any]]
            let source=blocks[1]["source"] as! [String:String]
            try Data("{\"type\":\"result\",\"result\":\"Image received\"}\n".utf8).write(to:adapter.dir.appendingPathComponent("result"))
            try expect(Data(base64Encoded:source["data"]!)==picture.data && adapter.answer()=="Image received","Claude image bytes and structured reply")
        }
    }
    let s=tasks[0]
    hub.accounts["Codex"] = .login
    s.saved.chatProvider="Codex";s.attachments=[text];s.question="Offline test"
    try expect(!hub.connected("Codex") && !s.speaking && s.attachments.count==1,"signed-out state preserves draft")
    hub.testingAccount = .ready
    hub.refreshAccount("Codex",force:true)
    try expect(hub.connected("Codex") && s.question=="Offline test","simulated sign-in recovery preserves draft")
    hub.send(s,simulate:true)
    for _ in 0..<50 where hub.chatting{try await Task.sleep(nanoseconds:100_000_000)}
    let snapshot=String(decoding:try JSONEncoder().encode(s.messages),as:UTF8.self)
    try expect(s.attachments.isEmpty && snapshot.contains("checkout.py") && !snapshot.contains("order_total") && !s.prior("Codex").contains("checkout.py"),"file bytes excluded from local transcript and follow-up context")
    let swarm=Step.swarm("Assess the order workflow")
    hub.dispatch(swarm.map(\.prompt),client:"Codex",flow:.swarm,steps:swarm)
    for _ in 0..<300 where hub.inBatch{try await Task.sleep(nanoseconds:100_000_000)}
    let group=hub.batch
    try expect(group.count==4 && group.last?.saved.info.title=="Recommendation","swarm dispatched four fresh sessions from setup")
    let reports=hub.fixtureContexts[group[3].id] ?? ""
    try expect(group.allSatisfy{$0.saved.stage=="Complete"} && reports.components(separatedBy:"First answer").count==4 && hub.active==group[3],"three specialist outputs reach the synthesis step")
    let graph=[Step(prompt:"A"),Step(prompt:"B"),Step(prompt:"C",needs:[0,1]),Step(prompt:"D",needs:[2]),Step(prompt:"E",needs:[1])]
    try expect(!Step.valid([Step(prompt:"cycle",needs:[0])]) && Step.valid(graph),"invalid or cyclic graph rejected")
    for task in tasks{task.saved.flow = .graph;task.saved.chatProvider="Claude Code";task.saved.messages=[]}
    await hub.orchestrate(tasks,steps:graph,attachments:[],simulate:true,failAt:0)
    try expect(tasks.map{$0.saved.stage ?? ""}==["Failed","Complete","Blocked","Blocked","Complete"] && tasks[2].messages.isEmpty && tasks[3].messages.isEmpty,"failed parent blocks only descendants, independent path finishes")
    hub.stopping=false
    hub.accounts["Claude Code"] = .ready
    hub.dispatch(graph.map(\.prompt),client:"Claude Code",flow:.graph,steps:graph)
    for _ in 0..<300 where hub.inBatch{try await Task.sleep(nanoseconds:100_000_000)}
    try expect(hub.batch.count==5 && hub.batch.allSatisfy{$0.saved.stage=="Complete"} && hub.batch[2].saved.upstream?.count==2,"five graph steps dispatched with two-parent handoff")
    let parallel=Array(graph.prefix(2))
    hub.dispatch(parallel.map(\.prompt),client:"Codex",flow:.parallel,steps:parallel)
    for _ in 0..<300 where hub.inBatch{try await Task.sleep(nanoseconds:100_000_000)}
    try expect(hub.batch.count==2 && hub.batch.allSatisfy{$0.saved.stage=="Complete"},"independent task dispatch")
    for name in agentNames{
        let health=await Task.detached{providerStatus(name)}.value
        print(name+" · local status only · "+health.rawValue)
    }
}
