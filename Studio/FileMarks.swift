import SwiftUI

// Filename rules take priority over compound extensions, then the language.
enum FileKind {
    static func resolve(_ path: String) -> String {
        let name = (path as NSString).lastPathComponent.lowercased()
        if name.hasPrefix(".env.") { return "dotenv" }
        if name.hasPrefix("dockerfile.") { return "docker" }
        switch name {
        case "composer.json", "composer.lock": return "composer"
        case ".dockerignore", "compose.yaml", "compose.yml", "docker-compose.yaml", "docker-compose.yml", "dockerfile": return "docker"
        case ".env": return "dotenv"
        case ".editorconfig": return "editorconfig"
        case ".eslintrc", ".eslintrc.js", ".eslintrc.json", "eslint.config.js", "eslint.config.mjs", "eslint.config.ts": return "eslint"
        case ".gitattributes", ".gitignore", ".gitkeep", ".gitmodules": return "git"
        case "go.mod", "go.sum": return "go"
        case "copying", "license", "license.md", "license.txt": return "license"
        case ".npmrc", "npm-shrinkwrap.json", "package-lock.json", "package.json": return "npm"
        case "artisan": return "php"
        case "phpstan.neon", "phpstan.neon.dist": return "phpstan"
        case "phpunit.xml", "phpunit.xml.dist": return "phpunit"
        case "pnpm-lock.yaml", "pnpm-workspace.yaml": return "pnpm"
        case ".prettierrc", ".prettierrc.json", "prettier.config.js", "prettier.config.mjs": return "prettier"
        case "pipfile", "pyproject.toml", "requirements.txt": return "pythonconfig"
        case "gemfile", "gemfile.lock": return "ruby"
        case "cargo.lock", "cargo.toml": return "rust"
        case ".bash_profile", ".bashrc", ".profile", ".zshrc", "gnumakefile", "makefile": return "shell"
        case "package.resolved": return "swift"
        case "tailwind.config.js", "tailwind.config.ts": return "tailwind"
        case "tsconfig.json": return "tsconfig"
        case "vite.config.js", "vite.config.mjs", "vite.config.ts": return "vite"
        case "webpack.config.js", "webpack.config.ts": return "webpack"
        case ".yarnrc", ".yarnrc.yml", "yarn.lock": return "yarn"
        default: break
        }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count > 2, let kind = suffix(parts.suffix(2).joined(separator: ".")) { return kind }
        guard parts.count > 1, let ext = parts.last else { return "file" }
        return suffix(String(ext)) ?? "file"
    }

    private static func suffix(_ ext: String) -> String? {
        switch ext {
        case "astro": return "astro"
        case "aac", "flac", "m4a", "mp3", "ogg", "wav": return "audio"
        case "blade.php": return "blade"
        case "c": return "c"
        case "h": return "cheader"
        case "cc", "cpp", "cxx": return "cpp"
        case "hh", "hpp": return "cppheader"
        case "cs": return "csharp"
        case "css": return "css2"
        case "csv", "tsv": return "csv"
        case "dart": return "dartlang"
        case "ex", "exs": return "elixir"
        case "otf", "ttf", "woff", "woff2": return "font"
        case "go": return "go"
        case "gql", "graphql": return "graphql"
        case "htm", "html", "xhtml": return "html"
        case "avif", "bmp", "gif", "heic", "icns", "ico", "jpeg", "jpg", "png", "tiff", "webp": return "image"
        case "cfg", "conf", "ini", "properties": return "ini"
        case "java": return "java"
        case "cjs", "js", "mjs": return "js"
        case "geojson", "json", "json5", "jsonc": return "json"
        case "ipynb": return "jupyter"
        case "kt", "kts": return "kotlin"
        case "less": return "less"
        case "lua": return "lua"
        case "markdown", "md", "mdown", "mdx": return "markdown"
        case "pdf": return "pdf"
        case "pl", "pm": return "perl"
        case "php", "php3", "php4", "php5", "phps", "phtml": return "php"
        case "ps1": return "powershell"
        case "prisma": return "prisma"
        case "py", "pyi", "pyw": return "python"
        case "jsx": return "reactjs"
        case "tsx": return "reactts"
        case "rb": return "ruby"
        case "rs": return "rust"
        case "sass", "scss": return "sass"
        case "bash", "fish", "sh", "zsh": return "shell"
        case "sql": return "sql"
        case "db", "sqlite", "sqlite3": return "sqlite"
        case "svelte": return "svelte"
        case "svg", "svgz": return "svg"
        case "swift": return "swift"
        case "spec.php", "spec.py", "spec.rb", "test.php", "test.py", "test.rb", "test.swift": return "test"
        case "spec.cjs", "spec.js", "spec.jsx", "spec.mjs", "test.cjs", "test.js", "test.jsx", "test.mjs": return "testjs"
        case "spec.cts", "spec.mts", "spec.ts", "spec.tsx", "test.cts", "test.mts", "test.ts", "test.tsx": return "testts"
        case "lock", "log", "text", "txt": return "text"
        case "toml": return "toml"
        case "cts", "mts", "ts": return "typescript"
        case "d.cts", "d.mts", "d.ts": return "typescriptdef"
        case "avi", "mkv", "mov", "mp4", "webm": return "video"
        case "vue": return "vue"
        case "plist", "xml": return "xml"
        case "yaml", "yml": return "yaml"
        case "7z", "bz2", "gz", "rar", "tar", "tgz", "xz", "zip": return "zip"
        default: return nil
        }
    }
}

enum FileTint {
    case iris, sky, sage, amber, rose, quiet, accent
    var color: Color {
        let palette = StudioPalette.current
        let light = palette.light
        switch self {
        case .iris: return Color(light ? 0x6755A1 : 0xB4A5E4)
        case .sky: return Color(light ? 0x326BA2 : 0x8DB8EA)
        case .sage: return Color(light ? 0x247763 : 0x80CBB8)
        case .amber: return Color(light ? 0x956119 : 0xDBB576)
        case .rose: return Color(light ? 0xAA5050 : 0xE5998F)
        case .quiet: return muted
        case .accent: return blue
        }
    }
    static func folder(_ path: String) -> Self {
        switch (path as NSString).lastPathComponent.lowercased() {
        case "src", "source", "sources", "app", "apps", "components", "views": return .accent
        case "tests", "test", "__tests__", "spec", "specs", "scripts": return .sage
        case "config", ".config", "configs", "build", "dist", "out": return .quiet
        case "lib", "libs", "library", "packages", "vendor", "node_modules": return .iris
        case "public", "assets", "resources", "images", "img", "styles", "css": return .amber
        default: return .sky
        }
    }
}

enum FileGlyph: Equatable {
    case system(String), letters(String), elephant, folder(open: Bool)
    static func style(_ kind:String) -> (FileGlyph, FileTint) {
        switch kind {
        case "php": return (.elephant,.iris)
        case "js": return (.letters("JS"),.amber)
        case "typescript","typescriptdef": return (.letters("TS"),.sky)
        case "reactjs","reactts": return (.system("atom"),.sky)
        case "css2","sass","less": return (.system("number"),kind=="sass" ? .rose:.sky)
        case "blade": return (.system("square.stack.3d.up"),.rose)
        case "html","xml": return (.system("chevron.left.forwardslash.chevron.right"),.rose)
        case "vue": return (.letters("V"),.sage)
        case "svelte": return (.letters("S"),.rose)
        case "astro": return (.system("sparkle"),.iris)
        case "swift": return (.system("swift"),.rose)
        case "json": return (.system("curlybraces"),.amber)
        case "test","testts","testjs","phpunit": return (.system("flask"),kind=="testts" ? .sky : kind=="testjs" ? .amber : .sage)
        case "markdown": return (.system("text.alignleft"),.accent)
        case "composer","pythonconfig": return (.system("square.stack.3d.up"),.iris)
        case "npm","pnpm","yarn": return (.system("shippingbox"),.rose)
        case "docker": return (.system("cube"),.sky)
        case "dotenv": return (.system("key.horizontal"),.sage)
        case "git": return (.system("arrow.triangle.branch"),.rose)
        case "phpstan","eslint": return (.system("checkmark.seal"),.iris)
        case "prettier","editorconfig","ini","toml","yaml","tsconfig","tailwind","webpack": return (.system("slider.horizontal.3"),.quiet)
        case "vite": return (.system("bolt"),.iris)
        case "sql","sqlite","prisma": return (.system("cylinder"),.sky)
        case "csv": return (.system("tablecells"),.sage)
        case "shell","powershell": return (.system("terminal"),.sage)
        case "java": return (.system("cup.and.saucer"),.rose)
        case "kotlin": return (.letters("Kt"),.iris)
        case "cpp","cppheader": return (.letters("C++"),.sky)
        case "c","cheader": return (.letters("C"),.sky)
        case "csharp": return (.letters("C#"),.iris)
        case "ruby": return (.system("diamond"),.rose)
        case "rust": return (.system("gearshape"),.amber)
        case "elixir": return (.system("drop"),.iris)
        case "go": return (.letters("Go"),.sky)
        case "python","jupyter": return (.letters("Py"),kind=="python" ? .sky:.amber)
        case "perl": return (.letters("Pl"),.sky)
        case "lua": return (.system("moon"),.sky)
        case "dartlang": return (.system("paperplane"),.sky)
        case "graphql": return (.system("point.3.connected.trianglepath.dotted"),.iris)
        case "font": return (.letters("Aa"),.quiet)
        case "license": return (.system("checkmark.shield"),.quiet)
        case "svg": return (.system("skew"),.amber)
        case "audio": return (.system("waveform"),.iris)
        case "video": return (.system("film"),.iris)
        case "image": return (.system("photo"),.iris)
        case "text": return (.system("text.justify.left"),.quiet)
        case "pdf": return (.system("doc.richtext"),.rose)
        case "zip": return (.system("archivebox"),.amber)
        default: return (.system("doc"),.quiet)
        }
    }
}

struct SourceMark: View {
    let path: String
    var folder = false
    var expanded = false
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let (glyph, tint) = folder ? (FileGlyph.folder(open:expanded),FileTint.folder(path)) : FileGlyph.style(FileKind.resolve(path))
        let color = contrast == .increased ? ink : tint.color
        Group {
            switch glyph {
            case .system(let name):
                Image(systemName:name).font(.system(size:13,weight:contrast == .increased ? .semibold:.medium))
                    .symbolRenderingMode(.monochrome)
            case .letters(let label):
                Text(verbatim:label).font(.system(size:11.5,weight:.bold,design:.rounded))
                    .tracking(-0.35).lineLimit(1).minimumScaleFactor(0.76)
            case .folder(let open):
                SourceFolder(open:open, tint:color)
                    .animation(reduced ? nil:.smooth(duration:0.16),value:open)
            case .elephant:
                PHPMark().stroke(style:StrokeStyle(lineWidth:contrast == .increased ? 1.8:1.45,lineCap:.round,lineJoin:.round))
                    .frame(width:16,height:16)
            }
        }.foregroundStyle(color).frame(width:18,height:18).accessibilityHidden(true)
    }
}

// The front lip lowers when open. The back and tab stay registered to the row.
private struct SourceFolder: View {
    let open: Bool
    let tint: Color
    var body: some View {
        let rear = Path { p in
            p.move(to:CGPoint(x:1,y:12))
            p.addLine(to:CGPoint(x:1,y:4))
            p.addQuadCurve(to:CGPoint(x:3,y:2),control:CGPoint(x:1,y:2))
            p.addLine(to:CGPoint(x:6.2,y:2))
            p.addLine(to:CGPoint(x:8.2,y:4))
            p.addLine(to:CGPoint(x:13,y:4))
            p.addQuadCurve(to:CGPoint(x:15,y:6),control:CGPoint(x:15,y:4))
            p.addLine(to:CGPoint(x:15,y:12))
        }
        return ZStack(alignment:.bottom) {
            rear.fill(tint.opacity(0.10))
            rear.stroke(tint,style:StrokeStyle(lineWidth:1.3,lineJoin:.round))
            RoundedRectangle(cornerRadius:1.7,style:.continuous)
                .fill(tint.opacity(open ? 0.2:0.10))
                .overlay(RoundedRectangle(cornerRadius:1.7,style:.continuous).stroke(tint,lineWidth:1.3))
                .frame(width:14,height:open ? 6.5:8.5).padding(.bottom,2)
        }.frame(width:16,height:16)
    }
}

// A single-stroke profile keeps PHP distinct from HTML at 1x and Retina scales.
private struct PHPMark: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to:CGPoint(x:13,y:9))
            p.addLine(to:CGPoint(x:13,y:11))
            p.addCurve(to:CGPoint(x:15.2,y:11),control1:CGPoint(x:13,y:12.7),control2:CGPoint(x:15.2,y:12.7))
            p.addLine(to:CGPoint(x:15.2,y:7))
            p.addCurve(to:CGPoint(x:10,y:3.2),control1:CGPoint(x:15.2,y:4),control2:CGPoint(x:12.7,y:2.8))
            p.addCurve(to:CGPoint(x:1,y:8.2),control1:CGPoint(x:5,y:2.1),control2:CGPoint(x:1,y:3.7))
            for point in [(1.0,13.0),(4.4,13),(4.7,10.5),(7.4,10.5),(7.6,13),(10.5,13),(10.5,8.5)] {
                p.addLine(to:CGPoint(x:point.0,y:point.1))
            }
            p.addCurve(to:CGPoint(x:7.4,y:5.9),control1:CGPoint(x:7,y:9.9),control2:CGPoint(x:6.2,y:7))
            p.move(to:CGPoint(x:12.6,y:6.1)); p.addLine(to:CGPoint(x:12.7,y:6.1))
        }
    }
}
