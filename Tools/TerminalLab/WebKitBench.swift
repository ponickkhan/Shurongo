import Cocoa
import WebKit
@MainActor final class Bench: NSObject, WKScriptMessageHandler {
 let c = WKWebViewConfiguration()
 var temp:URL?
 var v: WKWebView!
 var win: NSWindow!
 let measureFrames = CommandLine.arguments.contains("--frames")
 func begin() {
  c.websiteDataStore = .nonPersistent()
  c.preferences.inactiveSchedulingPolicy = .none
  c.userContentController.add(self,name:"pty")
  let size=NSRect(x:0,y:0,width:1100,height:650)
  win=NSWindow(contentRect:size,styleMask:[.titled],backing:.buffered,defer:false)
  win.title="Shurongo · synthetic renderer test"
  v=WKWebView(frame:size,configuration:c)
  win.contentView=v;win.center()
  if !measureFrames {win.orderBack(nil)}
  // Only the disposable copy exposes the emulator to the equality check.
  let fm = FileManager.default
  let src = URL(fileURLWithPath:fm.currentDirectoryPath).appendingPathComponent("Terminal")
  let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
  do {
   try fm.copyItem(at:src,to:root)
   let file = root.appendingPathComponent("session.js")
   let source = try String(contentsOf:file,encoding:.utf8)
   try source.replacingOccurrences(of:"terminal.open(screen);",with:"terminal.open(screen);window.studyTerminal=terminal;")
     .write(to:file,atomically:true,encoding:.utf8)
   temp = root
  } catch {print(error);exit(1)}
  v.loadFileURL(root.appendingPathComponent("index.html"),allowingReadAccessTo:root)
 }
 func userContentController(_ u:WKUserContentController,didReceive m:WKScriptMessage) {
  if let x=m.body as? [String:Any], x["ready"] as? Bool == true {
   Task {
    do {try await run();finish(0)} catch {print(error);finish(2)}
   }
  }
 }
 func js(_ script:String,_ a:[String:Any]=[:])async throws->Any? {
  try await withCheckedThrowingContinuation { c in v.callAsyncJavaScript(script,arguments:a,in:nil,in:.page) { result in c.resume(with:result) } }
 }
 func finish(_ code:Int32) -> Never {
  if let temp {try? FileManager.default.removeItem(at:temp)}
  exit(code)
 }
 // Run in a visible window. Sample WebKit animation callbacks, not physical
 // display refreshes. Use the same grid and output volume across runs.
 func frames(_ chunk:String) async throws {
  NSApp.activate(ignoringOtherApps:true)
  win.makeKeyAndOrderFront(nil)
  try await Task.sleep(for:.milliseconds(350))
  for _ in 0..<30 {
   if try await js("return !document.hidden") as? Bool == true {break}
   try await Task.sleep(for:.milliseconds(100))
  }
  let timings = try await js("""
  const term = window.studyTerminal;
  if (document.hidden) throw new Error('The test window must be visible');
  window.appearance({theme:'Slate',size:14,font:'Hack Nerd Font',height:1.1,
    cursor:'block',blink:false,lines:5000});
  term.resize(120,32);
  const tick = () => new Promise((resolve,reject)=>{
    const timer=setTimeout(()=>reject(new Error('Window stopped drawing')),1500);
    requestAnimationFrame(time=>{clearTimeout(timer);resolve(time);});
  });
  for (let i=0;i<12;i++) await window.display(chunk);
  for (let i=0;i<6;i++) await tick();
  const result=[];
  for (const phase of ['idle','output','history']) {
    const samples=[];
    let last=await tick();
    for(let i=0;i<120;i++){
      if (phase==='output') await window.display(chunk);
      if (phase==='history') term.scrollLines(-2);
      const stamp=await tick();
      samples.push(stamp-last); last=stamp;
    }
    samples.sort((a,b)=>a-b);
    result.push([phase,samples[59],samples[113],samples[119]]);
  }
  const b=term.buffer.active;
  if (b.baseY-b.viewportY < 200) throw new Error('Scrollback did not move');
  window.jumpToLatest();
  await tick(); await tick();
  if (b.viewportY!==b.baseY) throw new Error('Failed to return to live output');
  return JSON.stringify(result);
  """,["chunk":chunk])
  print("WebKit callback intervals in ms [phase, median, p95, max]",timings as? String ?? "unavailable")
 }
 func run() async throws {
  let test=String(repeating:"\u{1b}[36m21:03:17\u{1b}[0m GET  /api/status   \u{1b}[32m200\u{1b}[0m  13.5ms  worker-01  event:request_complete\r\n",count:640)
  let buf=Data(test.utf8)
  if measureFrames {
   let chunk = Data(buf.prefix(30 * (buf.count/640)))
   try await frames(chunk.base64EncodedString())
   return
  }
  let supported = try await js("window.typed=Uint8Array.fromBase64;window.studyTerminal.resize(120,32);return typeof Uint8Array.fromBase64 === 'function'") as? Bool ?? false
  try await Task.sleep(for:.milliseconds(330))
  print("chunk",buf.count,"bytes. Typed decoder supported", supported)
  guard supported else {print("This WebKit only supports the fallback.");return}
  var times = [false:[Double](),true:[Double]()]
  for iteration in 0..<7 {
   for fast in [false,true,true,false] {
    _ = try await js("Uint8Array.fromBase64=fast ? window.typed : undefined;window.studyTerminal.reset()",["fast":fast])
    let st = ProcessInfo.processInfo.systemUptime
    for _ in 0..<48 {
     _ = try await js("return window.display(bytes)",["bytes":buf.base64EncodedString()])
    }
    let duration = (ProcessInfo.processInfo.systemUptime-st)*1000
    let valid = try await js("""
    const b=window.studyTerminal.buffer.active;
    const rows=Array.from({length:b.length},(_,n)=>b.getLine(n).translateToString(true));
    if (!window.previous) window.previous=rows;
    return rows.every((s,i)=>s===window.previous[i]) && window.previous.length===rows.length &&
      rows.length>4900 && rows[rows.length-2].endsWith('event:request_complete');
    """)
    guard valid as? Bool == true else {print("Mismatched scrollback");finish(3)}
    if iteration > 0 {times[fast]!.append(duration)}
   }
  }
  for fast in [false,true] {
   let values = times[fast]!.sorted()
   print(fast ? "typed" : "fallback", "30720 lines, median ms", (values[5]+values[6])/2)
  }
  print("PASS equal scrollback")
  _ = try await js("Uint8Array.fromBase64=window.typed")
  var sample=[Double]()
  for _ in 0..<80 {
   let now=ProcessInfo.processInfo.systemUptime
   _=try await js("return window.display(bytes)",["bytes":"YQ=="])
   sample.append((ProcessInfo.processInfo.systemUptime-now)*1000)
  }
  print("one byte ack ms p50/p95",sample.sorted()[39],sample.sorted()[75])
 }
}
MainActor.assumeIsolated {
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
let bench=Bench()
bench.begin()
DispatchQueue.main.asyncAfter(deadline:.now()+55){bench.finish(4)}
app.run()

}
