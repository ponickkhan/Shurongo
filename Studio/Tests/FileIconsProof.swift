import AppKit
import SwiftUI

@main
struct FileIconsProof {
    @MainActor
    static func main() throws {
        _ = NSApplication.shared
        for (path, kind) in [
            "src/Order.php": "php", "routes/index.blade.php": "blade",
            "Cart.TSX": "reactts", "orders.test.tsx": "testts", "cart.spec.mjs": "testjs",
            "checkout.test.php": "test", "lib/types.d.ts": "typescriptdef",
            "docs/README.md": "markdown", ".env.production": "dotenv",
            "composer.lock": "composer", "package.json": "npm", "app.mjs": "js",
            "Dockerfile.dev": "docker", "go.mod": "go", "theme.css": "css2"
        ] {
            precondition(FileKind.resolve(path)==kind,path)
        }
        precondition(FileKind.resolve("orders/noext")=="file")
        precondition(FileKind.resolve("orders.unknown")=="file")
        precondition(FileTint.folder("lib/Sources") == .accent)
        precondition(FileTint.folder("lib/Tests") == .sage)
        let paths = "index.astro song.wav index.blade.php file.c file.h file.cpp file.hpp file.cs main.dart art.svg style.css table.csv file.d.ts Dockerfile .env go.mod test.jsx query.graphql test.html theme.ini file.java app.js x.tsx tsconfig.json file.json file.kt text.md package.json README.pdf index.php test.py test.rb test.rs test.sh test.sql test.swift test.spec.js test.spec.ts test.test.php test.txt test.vue yarn.lock file.zip file.avi file.png file.ttf index.xml x.ipynb config.yaml file.ex .gitignore index.lua file.scss LICENSE a.pl a.ps1 vite.config.js phpstan.neon composer.json a.sqlite3 a.svelte a.unknown".split(separator:" ").map(String.init)
        var renders = 0
        let dark = StudioPalette.current
        let light = StudioPalette(light:true,canvas:0xf6f7fa,bar:0xf0f2f6,rail:0xe9ecf2,panel:0xffffff,subtle:0xe9edf4,highlight:0xdfe5f5,text:0x181e2a,quiet:0x555f71,link:0x3149a4)
        for palette in [dark, light] {
            palette.apply()
            for path in paths + ["src","tests"] {
                let folder = path=="src" || path=="tests"
                if !folder,case .system(let name) = FileGlyph.style(FileKind.resolve(path)).0 {
                    precondition(NSImage(systemSymbolName:name,accessibilityDescription:nil) != nil,name)
                }
                for scale:CGFloat in [1,2] {
                    let view=SourceMark(path:path,folder:folder,expanded:path=="src")
                    let renderer=ImageRenderer(content:view.environment(\.colorScheme,palette.light ? .light:.dark))
                    renderer.scale=scale
                    // Render the real SwiftUI view directly into a CPU bitmap. The
                    // image convenience API can initialize Metal on headless Macs.
                    let side = Int(18 * scale)
                    guard let bitmap = CGContext(data:nil,width:side,height:side,bitsPerComponent:8,
                                                 bytesPerRow:4*side,space:CGColorSpaceCreateDeviceRGB(),
                                                 bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue),
                          let data=bitmap.data else {fatalError(path)}
                    bitmap.scaleBy(x:scale,y:scale)
                    renderer.render(rasterizationScale:scale) { size, draw in
                        precondition(size == CGSize(width:18,height:18), "Unexpected size " + path)
                        draw(bitmap)
                    }
                    let bytes=data.assumingMemoryBound(to:UInt8.self)
                    let covered=stride(from:3,to:4*side*side,by:4).filter{bytes[$0]>48}.count
                    precondition(covered >= 10,"Empty glyph "+path)
                    renders+=1
                }
            }
        }
        print("PASS",renders,"native file and folder renders, 1x/2x, light/dark, filename and compound extension rules")
    }
}
