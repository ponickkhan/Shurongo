import SwiftUI

/// Studio uses only helpers sealed into Shurongo. Never probe a developer-tools stub.
struct Toolchain {
    let contents: URL
    var gitDirectory:String { contents.appendingPathComponent("Helpers").path }
    var git:String { gitDirectory+"/git" }
    var runtime:String { contents.appendingPathComponent("MacOS/studio-runtime").path }
    var available:Bool {
        [git,runtime,gitDirectory+"/git-remote-https",contents.appendingPathComponent("MacOS/studio-index").path]
            .allSatisfy { files.isExecutableFile(atPath:$0) }
    }
}
let tools=Toolchain(contents:Bundle.main.bundleURL.appendingPathComponent("Contents"))

struct NeedsTools:View {
    var body:some View {
        ContentUnavailableView("Incomplete Shurongo installation",systemImage:"shippingbox",
            description:Text("A bundled Studio component is missing. Reinstall Shurongo to restore it. Your projects are kept separately."))
    }
}
extension Hub {
    func bootstrap(){
        missingTools = !tools.available
        if !missingTools {start()}
    }
}
