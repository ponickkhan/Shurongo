// Run on the exact staged Pages directory, with no server or remote requests.
import AppKit
import WebKit

func check(_ condition:Bool,_ message:String) {
    if !condition { print("Site check failed · "+message); exit(1) }
}
let dir = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let url = dir.appendingPathComponent("index.html")
let html = try String(contentsOf:url,encoding:.utf8)
let app = NSApplication.shared
let panel = NSWindow(contentRect:NSRect(x:0,y:0,width:1440,height:960),styleMask:.borderless,backing:.buffered,defer:false)
let page = WebView(frame:panel.contentView!.bounds,frameName:nil,groupName:nil)!
// The publisher never orders this window on screen. Keep WebKit rendering
// when Terminal is in the background or the display is busy.
page.shouldUpdateWhileOffscreen = true
panel.contentView = page
func js(_ code:String) -> String { page.stringByEvaluatingJavaScript(from:code) ?? "" }
func expect(_ expression:String,_ label:String,timeout:TimeInterval = 10) {
    let start = ProcessInfo.processInfo.systemUptime
    var reported = false
    repeat {
        RunLoop.main.run(until:Date().addingTimeInterval(0.05))
        if js("String(Boolean("+expression+"))") == "true" { return }
        if !reported && ProcessInfo.processInfo.systemUptime - start >= 5 {
            print("Waiting for WebKit · "+label+" · "+js("document.readyState"))
            reported = true
        }
    } while ProcessInfo.processInfo.systemUptime - start < timeout
    let state = js("""
        JSON.stringify({state:document.readyState, width:innerWidth,
          contentWidth:document.documentElement?.scrollWidth, theme:document.documentElement?.dataset.theme,
          styles:document.styleSheets.length, script:typeof paint,
          pendingImages:Array.from(document.images).filter(i=>!i.complete).map(i=>i.dataset.shot||i.id||'image')})
        """)
    check(false,label+" timed out after \(Int(timeout))s · "+state)
}
// An offscreen view can report naturalWidth while its backing store is still blank.
func verifyPaint(_ width:Int,_ theme:String) {
    let coords = js("(()=>{const r=hero.getBoundingClientRect();return [r.left,r.top,r.width,r.height].join(',')})()")
        .split(separator:",").compactMap { Double($0) }
    check(coords.count==4,"hero bounds")
    let rep = page.bitmapImageRepForCachingDisplay(in:page.bounds)!
    let sx = Double(rep.pixelsWide)/page.bounds.width, sy = Double(rep.pixelsHigh)/page.bounds.height
    for _ in 0..<8 {
        panel.display()
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        page.cacheDisplay(in:page.bounds,to:rep)
        var colors = Set<Int>()
        // Ignore the border and the decorative traffic lights.
        for row in 6..<94 {
            for col in 4..<96 {
                let x = Int(sx*(coords[0]+coords[2]*Double(col)/100))
                let y = Int(sy*(coords[1]+coords[3]*Double(row)/100))
                guard x>=0,y>=0,x<rep.pixelsWide,y<rep.pixelsHigh,
                      let color=rep.colorAt(x:x,y:y)?.usingColorSpace(.sRGB) else { continue }
                colors.insert(Int(255*color.greenComponent))
            }
        }
        if colors.count>15 { return }
    }
    check(false,"blank hero at \(width) in "+theme)
}
// Check the actual poster files and the Retina menu and terminal captures before testing their links.
for suffix in ["", "-light"] {
    for (name, width, height) in [("studio-poster",1920,1080), ("studio-work",2920,1724), ("studio-split",2920,1724), ("studio-check",2920,1724), ("poster",1920,1080), ("studio-demo",1920,1080), ("studio",2400,1520), ("menu",788,448), ("follow",2720,1368)] {
        let path = dir.appendingPathComponent(name+suffix+".png")
        let image = try NSBitmapImageRep(data:Data(contentsOf:path))
        check(image?.pixelsWide == width && image?.pixelsHigh == height, "unexpected dimensions for "+path.lastPathComponent)
    }
}
page.mainFrame.loadHTMLString(html,baseURL:url)
expect("document.readyState==='complete' && document.styleSheets.length>0 && typeof paint==='function'","page initialization",timeout:30)
_ = js("document.querySelectorAll('img[loading]').forEach(i=>i.loading='eager')")
for mode in ["dark","light"] {
    _ = js("document.querySelector('[data-mode=\(mode)]').click()")
    let suffix = mode == "dark" ? "" : "-light"
    let expected = mode == "dark" ? "hero.src.startsWith('data:image/png;')" : "hero.src.endsWith('poster-light.png')"
    expect("document.documentElement.dataset.theme==='\(mode)' && \(expected) && hero.naturalWidth===1920 && hero.getBoundingClientRect().width>0","hero "+mode)
    expect("document.querySelector('.brand img').naturalWidth===128 && document.querySelector('.film-cover')===hero","film poster and brand "+mode)
    expect("document.querySelector('#new a[href=\"https://github.com/ponickkhan/olonghon\"]')?.offsetWidth>0","Olonghon credit "+mode)
    expect("['studio','new','workspace','tour','install'].every(id=>document.getElementById(id)?.offsetHeight>0)","homepage sections "+mode)
    expect("['agents','tour','privacy','story','install'].every(name=>document.querySelector('a[href=\"'+name+'.html\"]'))","guides "+mode)
    _ = js("window.scrollTo(0,0);document.title='pending';Promise.all(Array.from(document.images).filter(i=>i.src).map(i=>i.decode())).then(()=>document.title='decoded')")
    expect("document.title==='decoded'","image decoding "+mode)
    for width in [1440,1100,760,390,320] {
        panel.setContentSize(NSSize(width:width,height:960))
        expect("innerWidth===\(width) && document.documentElement.scrollWidth<=innerWidth && document.querySelector('h1').offsetHeight>0 && hero.offsetHeight>0","layout \(width) "+mode)
        expect("['a.download','.play'].every(s=>{const el=document.querySelector(s),r=el.getBoundingClientRect();return el.contains(document.elementFromPoint(r.left+r.width/2,r.top+r.height/2))})","click targets \(width) "+mode)
        if width == 1440 || width == 390 { verifyPaint(width,mode) }
        if width == 390 {
            _ = js("document.querySelector('.mobile-nav').click()")
            expect("document.querySelector('#navigation').offsetHeight>0 && document.querySelector('.mobile-nav').getAttribute('aria-expanded')==='true'", "mobile navigation")
            _ = js("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))")
            expect("document.querySelector('#navigation').offsetHeight===0", "mobile navigation closes")
        }
        let mobile = width <= 840 ? "true" : "false"
        expect("!!browse.offsetWidth===\(mobile) && !!document.querySelector('.features').offsetWidth!==\(mobile) && browse.options.length===11", "one workspace control at \(width)")
        if width == 390 || width == 320 {
            _ = js("browse.value='studio';browse.dispatchEvent(new Event('change'))")
            expect("preview.dataset.shot==='studio' && document.querySelector('#studio-detail').naturalWidth===1920 && document.querySelector('#studio-detail').src.endsWith('studio-demo\(suffix).png')","mobile Studio poster "+mode)
            _ = js("document.querySelector('[data-browse=\"-1\"]').click()")
            expect("preview.dataset.shot==='recovered' && browse.value==='recovered'", "previous feature wraps")
            _ = js("document.querySelector('[data-browse=\"1\"]').click()")
            expect("preview.dataset.shot==='studio' && browse.value==='studio'", "next feature wraps")
        }
        if width == 1440 || width == 320 {
            for feature in ["studio","files","monitor","history","security","recovered","follow","compose","snippets","menu","share"] {
                _ = js("document.querySelector('[data-feature=\(feature)]').click()")
                let src = "preview.src.endsWith('\(feature)\(suffix).png')"
                expect("preview.complete && preview.naturalWidth>=preview.clientWidth*2 && \(src) && preview.parentElement.href===preview.src && document.documentElement.scrollWidth<=innerWidth && document.querySelector('[data-feature][aria-pressed=true]').dataset.feature==='\(feature)'","gallery "+feature+" "+mode)
            }
            for step in ["chat","approval","audit"] {
                _ = js("document.querySelector('[data-step=\(step)]').click()")
                expect("example.complete && example.naturalWidth>0 && example.src.endsWith('\(step)\(suffix).png') && example.parentElement.href===example.src && document.documentElement.scrollWidth<=innerWidth && document.querySelectorAll('[data-step][aria-pressed=true]').length===1","agent walkthrough "+step+" "+mode)
            }
        }
    }
    for name in ["studio-split","studio-check","studio-work"] {
        _ = js("document.querySelector('[data-work=\(name)]').click()")
        expect("(()=>{const pic=document.getElementById('studio-view'), tab=document.querySelector('[data-work=\\\"\(name)\\\"]');return pic.complete && pic.naturalWidth===2920 && pic.src.endsWith('\(name)\(suffix).png') && pic.parentElement.href===pic.src && tab.getAttribute('aria-pressed')==='true' && document.getElementById('studio-caption').textContent===tab.dataset.description})()","Studio screenshot and caption "+name+mode)
    }
    expect("document.querySelector('#flow').hidden && !document.querySelector('#still').hidden", "Studio screenshot is visible")
    _ = js("document.querySelector('#show-graph').click()")
    expect("document.querySelector('#still').hidden && !document.querySelector('#flow').hidden && document.querySelectorAll('#flow .node').length===5 && document.querySelectorAll('.segmented [aria-pressed=true]').length===1", "Studio task graph")
    _ = js("document.querySelector('[data-work-film]').click()")
    expect("modal.open && !video.hidden && video.poster.endsWith('studio-poster\(suffix).png') && video.src.endsWith('studio-work\(suffix).mp4') && video.querySelector('track').getAttribute('src')==='studio-work.en.vtt'","Studio film "+mode)
    _ = js("modal.close()")
    expect("!modal.open && video.paused","pause Studio workflow")
    for selector in [".gallery-view",".stage",".studio-stage"] {
        _ = js("document.querySelector('\(selector) [data-zoom]').click()")
        expect("modal.open && enlarged.naturalWidth>0 && !enlarged.hidden","zoom "+selector)
        _ = js("modal.close()")
    }
    expect("document.querySelectorAll('.intro a').length===1 && document.querySelector('.intro a.download') && document.querySelectorAll('[data-film]').length===1 && document.querySelector('#tour [data-film] .play')","single download action and video poster")
    expect("document.querySelector('#install a[href=\"install.html#safety\"]')?.offsetWidth>0","first launch guide")
    _ = js("document.querySelector('[data-feature=studio]').click()")
    expect("preview.dataset.shot==='studio' && getComputedStyle(document.querySelector('[data-studio-film]')).visibility==='visible'","show Studio film")
    _ = js("document.querySelector('[data-studio-film]').click()")
    expect("modal.open && !video.hidden && video.poster.endsWith('studio-demo\(suffix).png') && video.src.endsWith('studio-demo\(suffix).mp4') && video.querySelector('track').getAttribute('src')==='studio-demo.en.vtt'","Studio preview "+mode)
    _ = js("modal.close()")
    expect("!modal.open && video.paused","pause Studio preview")
    _ = js("document.querySelector('#tour .play').click()")
    expect("video.querySelector('track[kind=captions][srclang=en]')?.getAttribute('src')==='tour.en.vtt'","English captions "+mode)
    expect("modal.open && !video.hidden && video.controls && !video.muted && video.poster.endsWith('poster\(suffix).png') && video.src.endsWith('tour\(suffix).mp4')","tour "+mode)
    _ = js("modal.close()")
    expect("!modal.open && video.paused","pause tour")
    print("PASS "+mode+" site at five widths, poster, guides, agent walkthrough, eleven workspace views, zoom and tour")
}
// A stale or missing light asset must leave the embedded image visible.
_ = js("document.querySelector('[data-mode=dark]').click()")
expect("hero.src.startsWith('data:image/png;') && hero.naturalWidth===1920","restore embedded poster")
_ = js("overview.light='missing-overview.png';document.querySelector('[data-mode=light]').click()")
expect("!pending.has(hero) && hero.src.startsWith('data:image/png;') && hero.naturalWidth===1920","failed theme replacement")
print("PASS missing light image retains the embedded poster")
// Even without the interactive script the main image and direct install links must render.
let fallback = html.replacingOccurrences(of:"(?s)<script>.*?</script>",with:"",options:.regularExpression)
page.mainFrame.loadHTMLString(fallback,baseURL:url)
expect("document.readyState==='complete' && typeof paint==='undefined' && document.querySelector('.hero-art img').naturalWidth===1920 && document.querySelector('a.download').href.endsWith('.dmg') && document.querySelector('a.download').offsetWidth>0 && document.querySelector('#tour [data-film]').href.endsWith('tour.mp4')","static fallback",timeout:30)
print("PASS static install link and embedded screenshot")

for name in ["agents","tour","privacy","story","install"] {
    let guide = dir.appendingPathComponent(name+".html")
    let content = try String(contentsOf:guide,encoding:.utf8)
    let instrumented = content.replacingOccurrences(of:"<head>",with:"<head><script>window.guideErrors=[];window.addEventListener('error',e=>window.guideErrors.push(e.message))</script>")
    page.mainFrame.loadHTMLString(instrumented,baseURL:guide)
    expect("document.readyState==='complete' && typeof paint==='function' && document.querySelector('.article h1')?.offsetWidth>0","guide "+name)
    if name == "tour" {
        for mode in ["light", "dark"] {
            _ = js("document.querySelector('[data-mode=\(mode)]').click()")
            let suffix = mode == "light" ? "-light" : ""
            expect("!cover.hidden && cover.querySelector('img').naturalWidth===1920 && cover.querySelector('img').src===player.poster && player.poster.endsWith('poster\(suffix).png') && player.src.endsWith('tour\(suffix).mp4')", "chapter player and poster "+mode)
        }
    }
    for width in [320,1440] {
        panel.setContentSize(NSSize(width:width,height:960))
        if name == "tour" {
            expect("document.querySelectorAll('.chapters [data-start]').length===10 && document.querySelectorAll('[data-seek]').length===10 && Array.from(document.querySelectorAll('[data-seek]')).every((button,i)=>button.dataset.seek===chapters[i].dataset.start) && Array.from(document.querySelectorAll('.chapters a')).every(a=>a.offsetWidth>0) && document.querySelector('#tour-player track[srclang=en]')", "tour chapters and captions at \(width)")
        }
        expect("innerWidth===\(width) && document.documentElement.scrollWidth<=innerWidth && Array.from(document.querySelectorAll('img[src]')).every(i=>i.naturalWidth>0)","guide "+name+" at \(width)")
    }
    check(js("String(window.guideErrors?.length)") == "0","script errors on "+name+" "+js("JSON.stringify(window.guideErrors)"))
}
print("PASS mobile and desktop guides without script errors")
