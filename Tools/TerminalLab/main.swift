import AppKit
import MetalKit

// Core Text rasterizes a small mask atlas once. The GPU combines that atlas
// with the current libghostty viewport. No shell or SSH connection is opened.
let shader = """
#include <metal_stdlib>
using namespace metal;
float3 rgb(uint v) { return float3(v >> 16, (v >> 8) & 255, v & 255) / 255.0; }
kernel void drawGrid(device const uint4 *grid [[buffer(0)]],
                     constant uint2 &size [[buffer(1)]],
                     texture2d<float, access::read> masks [[texture(0)]],
                     texture2d<float, access::write> out [[texture(1)]],
                     uint2 xy [[thread_position_in_grid]]) {
    if (xy.x >= out.get_width() || xy.y >= out.get_height()) return;
    constexpr uint2 cell(18,36);
    uint2 pos = xy / cell;
    float3 color = rgb(0x10141a);
    if (all(pos < size)) {
        uint4 data = grid[pos.y * size.x + pos.x];
        uint2 origin = uint2(data.x % 16, data.x / 16) * cell;
        float alpha = masks.read(origin + xy % cell).r;
        color = mix(rgb(data.z), rgb(data.y), alpha);
    }
    out.write(float4(color,1), xy);
}
"""

func atlas(_ device:MTLDevice) -> MTLTexture {
    let w = 18*16, h = 36*9
    let ctx = CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:w,
                        space:CGColorSpaceCreateDeviceGray(),bitmapInfo:CGImageAlphaInfo.none.rawValue)!
    let font = NSFont(name:"HackNerdFontMono-Regular",size:28) ?? NSFont.monospacedSystemFont(ofSize:28,weight:.regular)
    for n in 33...129 where n != 127 {
        let x = CGFloat(n%16*18), y = CGFloat(h-(n/16+1)*36)
        ctx.saveGState()
        ctx.clip(to:CGRect(x:x,y:y,width:18,height:36))
        if n >= 128 {
            let left = n == 128 ? x : x+18
            ctx.setFillColor(gray:1,alpha:1)
            ctx.move(to:CGPoint(x:left,y:y))
            ctx.addLine(to:CGPoint(x:n == 128 ? x+18 : x,y:y+18))
            ctx.addLine(to:CGPoint(x:left,y:y+36))
            ctx.fillPath()
        } else {
            let text = NSAttributedString(string:String(UnicodeScalar(n)!),attributes:[.font:font,.foregroundColor:NSColor.white])
            ctx.textPosition = CGPoint(x:x+0.5,y:y+8)
            CTLineDraw(CTLineCreateWithAttributedString(text),ctx)
        }
        ctx.restoreGState()
    }
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.r8Unorm,width:w,height:h,mipmapped:false)
    let result = device.makeTexture(descriptor:d)!
    result.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:ctx.data!,bytesPerRow:w)
    return result
}

final class Renderer {
    let grid = lab_create(120,32)!
    let queue:MTLCommandQueue
    let font:MTLTexture
    let pipeline:MTLComputePipelineState
    private(set) var cols = 120, rows = 32
    init(_ device:MTLDevice) throws {
        precondition(MemoryLayout<LabCell>.stride == 16)
        queue = device.makeCommandQueue()!
        font = atlas(device)
        let library = try device.makeLibrary(source:shader,options:nil)
        pipeline = try device.makeComputePipelineState(function:library.makeFunction(name:"drawGrid")!)
    }
    deinit { lab_destroy(grid) }
    func write(_ data:Data) {
        data.withUnsafeBytes { lab_write(grid,$0.bindMemory(to:UInt8.self).baseAddress,$0.count) }
    }
    func resize(_ x:Int,_ y:Int) {
        let w = min(max(3,x),512), h = min(max(2,y),250)
        guard w != cols || h != rows else {return}
        precondition(lab_resize(grid,UInt16(w),UInt16(h)))
        cols = w; rows = h
    }
    func snapshot() -> MTLBuffer {
        let n = cols*rows
        let b = queue.device.makeBuffer(length:n*16,options:.storageModeShared)!
        precondition(lab_snapshot(grid,b.contents().bindMemory(to:LabCell.self,capacity:n),n))
        return b
    }
    func paint(_ target:MTLTexture, present:CAMetalDrawable? = nil) {
        let frame = queue.makeCommandBuffer()!
        let enc = frame.makeComputeCommandEncoder()!
        enc.setComputePipelineState(pipeline)
        enc.setBuffer(snapshot(),offset:0,index:0)
        var size = SIMD2(UInt32(cols),UInt32(rows))
        enc.setBytes(&size,length:8,index:1)
        enc.setTexture(font,index:0);enc.setTexture(target,index:1)
        enc.dispatchThreadgroups(MTLSize(width:(target.width+15)/16,height:(target.height+15)/16,depth:1),
                                 threadsPerThreadgroup:MTLSize(width:16,height:16,depth:1))
        enc.endEncoding()
        if let present { frame.present(present) }
        frame.commit()
        if present == nil {
            frame.waitUntilCompleted()
            precondition(frame.status == .completed)
        }
    }
}

let logLine = "\u{1b}[36m21:03:17\u{1b}[0m GET  /api/status   \u{1b}[32m200\u{1b}[0m  13.5ms  worker-01  event:request_complete\r\n"
let prompt = "\u{1b}[48;2;113;180;247;38;2;17;29;38m ~/Projects/store \u{1b}[48;2;106;206;159;38;2;17;29;38m main \u{1b}[0;38;2;106;206;159m\u{e0b0}\u{1b}[0m\r\n> "
func benchmark(_ device:MTLDevice) throws {
    let r = try Renderer(device)
    let w = 18*r.cols, h = 36*r.rows
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.rgba8Unorm,width:w,height:h,mipmapped:false)
    d.usage = [.shaderWrite,.shaderRead]; d.storageMode = .shared
    let target = device.makeTexture(descriptor:d)!
    r.write(Data("\u{1b}[38;2;10;20;30mA\u{1b}[0mB".utf8))
    let initial = r.snapshot()
    let p = initial.contents().bindMemory(to:LabCell.self,capacity:r.cols*r.rows)
    precondition(p[0].glyph == 65 && p[0].fg == 0x0a141e && p[1].glyph == 66 && p[2].bg == 0x669ffd)
    r.paint(target)
    var pixels = [UInt8](repeating:0,count:36*18*4)
    target.getBytes(&pixels,bytesPerRow:18*4,from:MTLRegionMake2D(36,0,18,36),mipmapLevel:0)
    precondition(Array(pixels.prefix(4)) == [102,159,253,255])
    target.getBytes(&pixels,bytesPerRow:18*4,from:MTLRegionMake2D(18,0,18,36),mipmapLevel:0)
    precondition(pixels.enumerated().contains { $0.offset%4 == 0 && $0.element>150 })
    let block = Data(String(repeating:logLine,count:640).utf8)
    func time(_ work:()->Void) -> Double {
        let start = ProcessInfo.processInfo.systemUptime
        work()
        return (ProcessInfo.processInfo.systemUptime-start)*1000
    }
    var parse = [Double](),draw = [Double](),scroll = [Double](),resize = [Double]()
    for i in 0..<14 {
        autoreleasepool {
            let t = time { for _ in 0..<48 { r.write(block) } }
            let f = time { r.paint(target) }
            if i>1 {parse.append(t);draw.append(f)}
        }
    }
    r.write(Data(prompt.utf8))
    func glyph(_ offset:Int) -> UInt32 {
        let snap = r.snapshot()
        return snap.contents().load(fromByteOffset:offset*16,as:UInt32.self)
    }
    precondition(glyph((r.rows-1)*r.cols) == 62)
    for _ in 0..<30 {
        scroll.append(time { precondition(lab_scroll(r.grid,-1)); r.paint(target) })
    }
    precondition(glyph((r.rows-1)*r.cols) == 50)
    precondition(lab_scroll(r.grid,30))
    for i in 0..<20 {
        resize.append(time { r.resize(i%2 == 0 ? 96 : 120,32); r.paint(target) })
    }
    precondition(glyph((r.rows-1)*r.cols) == 62)
    print("PASS RGB, text, cursor, scrollback and reflow on",device.name,w,"x",h)
    for (name,a) in [("parse 30720 lines",parse),("viewport + GPU",draw),("scroll + GPU",scroll),("resize + GPU",resize)] {
        let b = a.sorted()
        print(name,String(format:"median %.2f ms, p95 %.2f ms",(b[b.count/2]+b[(b.count-1)/2])/2,b[Int(ceil(0.95*Double(b.count)))-1]))
    }
}

final class Sample:MTKView {
    var renderer:Renderer!
    private(set) var frames = 0
    override var acceptsFirstResponder:Bool { true }
    override func draw(_ dirtyRect:NSRect) {
        guard let r = renderer,let drawable = currentDrawable else {return}
        let texture = drawable.texture
        r.resize(texture.width/18,texture.height/36)
        r.paint(texture,present:drawable)
        frames += 1
    }
    override func scrollWheel(with event:NSEvent) {
        let y = event.scrollingDeltaY
        guard y != 0 else {return}
        _ = lab_scroll(renderer.grid,-Int32(y>0 ? ceil(y/3) : floor(y/3)))
        needsDisplay = true
    }
    override func keyDown(with event:NSEvent) {
        guard !event.modifierFlags.contains(.command),let c = event.characters else {super.keyDown(with:event);return}
        _ = lab_scroll(renderer.grid,5000)
        if c == "\r" {renderer.write(Data(("\r\n"+prompt).utf8))}
        else if c == "\u{7f}" {renderer.write(Data("\u{8} \u{8}".utf8))}
        else if c.utf8.allSatisfy({(32...126).contains($0)}) {renderer.write(Data(c.utf8))}
        needsDisplay = true
    }
}

guard let device = MTLCreateSystemDefaultDevice() else {print("Metal unavailable");exit(1)}
let checkWindow = CommandLine.arguments.contains("--check-window")
if checkWindow || CommandLine.arguments.contains("--preview") {
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let rect = NSRect(x:0,y:0,width:1050,height:540)
    let view = Sample(frame:rect,device:device)
    view.isPaused = true;view.enableSetNeedsDisplay = true;view.framebufferOnly = false
    view.renderer = try Renderer(device)
    view.renderer.write(Data((String(repeating:logLine,count:400)+prompt).utf8))
    let w = NSWindow(contentRect:rect,styleMask:[.closable,.resizable,.titled],backing:.buffered,defer:false)
    w.title = "Shurongo • Metal test • Local echo only, no shell"
    w.contentView = view; w.center(); w.makeKeyAndOrderFront(nil); w.makeFirstResponder(view)
    _ = NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:w,queue:.main) {_ in exit(0)}
    if checkWindow {
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            let initial = view.frames
            precondition(initial > 0)
            w.setContentSize(NSSize(width:860,height:465))
            view.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
                timestamp:0,windowNumber:w.windowNumber,context:nil,characters:"a",
                charactersIgnoringModifiers:"a",isARepeat:false,keyCode:0)!)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
                let r = view.renderer!
                precondition(view.frames > initial)
                let cells = r.snapshot()
                precondition(cells.contents().load(fromByteOffset:((r.rows-1)*r.cols+2)*16,as:UInt32.self) == 97)
                print("PASS window, resize and local echo",view.frames,"frames")
                exit(0)
            }
        }
    }
    app.run()
} else {
    try benchmark(device)
}
