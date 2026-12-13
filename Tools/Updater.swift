import AppKit
import Darwin

// A separate process stays visible while the parent exits. Never accept an executable path from release metadata.
@main struct ShurongoUpdater {
    @MainActor static func main() {
        let args = CommandLine.arguments
        guard args.count == 5,let pid = Int32(args[1]),pid > 1,let target = ReleaseVersion(args[2]) else { return }
        let app = URL(fileURLWithPath:args[0]).standardizedFileURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url:app),bundle.bundleIdentifier == "local.shurongo.workspace",
              let tag = bundle.object(forInfoDictionaryKey:"ShurongoReleaseTag") as? String,
              let current = ReleaseVersion(tag),target > current else { return }
        let ui = NSApplication.shared
        ui.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:130),styleMask:[.titled],backing:.buffered,defer:false)
        window.title = "Shurongo"
        let title = NSTextField(labelWithString:"Installing Shurongo "+target.label)
        title.font = .systemFont(ofSize:16,weight:.semibold)
        let progress = NSProgressIndicator()
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        let hint = NSTextField(labelWithString:"Shurongo will reopen when the update is ready.")
        hint.textColor = .secondaryLabelColor
        let stack = NSStackView(views:[title,progress,hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.frame = NSRect(x:24,y:20,width:352,height:90)
        progress.widthAnchor.constraint(equalToConstant:352).isActive = true
        window.contentView?.addSubview(stack)
        window.center()
        window.makeKeyAndOrderFront(nil)
        ui.activate(ignoringOtherApps:true)
        Task { @MainActor in
            let folder = URL(fileURLWithPath:args[4]).standardizedFileURL
            let staged = folder.appendingPathComponent("Shurongo.app")
            var swapped = false
            do {
                for _ in 0..<300 {
                    if kill(pid,0) == -1 && errno == ESRCH { break }
                    try await Task.sleep(for:.milliseconds(100))
                }
                guard kill(pid,0) == -1 && errno == ESRCH else { throw UpgradeError("Shurongo is still open. No update was installed.") }
                let runner = UpgradeProcess()
                if !args[3].isEmpty {
                    let prefix = args[3]
                    guard ["/opt/homebrew","/usr/local"].contains(prefix),
                          BrewUpdate.linked(app:app,version:current,root:URL(fileURLWithPath:prefix)) else {
                        throw UpgradeError("Homebrew no longer manages this copy.")
                    }
                    try await Task.detached {
                        let tool = prefix+"/bin/brew"
                        let info = try runner.run(tool,["info","--json=v2","--cask","ponickkhan/tap/shurongo"],failure:"Couldn’t read the Homebrew tap.")
                        guard ReleaseProof.caskMatches(info,version:target) else { throw UpgradeError("The tap changed. Please check for updates again.") }
                        try runner.run(tool,["upgrade","--cask","ponickkhan/tap/shurongo"],failure:"Homebrew couldn’t install the update. Check folder permissions and retry.")
                    }.value
                } else {
                    guard folder.deletingLastPathComponent().path == app.deletingLastPathComponent().path,
                          folder.lastPathComponent.hasPrefix(".shurongo-update-"),
                          let key = bundle.object(forInfoDictionaryKey:"ShurongoUpdateKey") as? String,!key.isEmpty else {
                        throw UpgradeError("Couldn’t locate the verified update.")
                    }
                    try ReleaseProof.validate(staged,version:target,key:key)
                    try runner.run("/usr/bin/codesign",["--verify","--strict","--deep",staged.path],failure:"The staged app failed verification.")
                    guard renamex_np(staged.path,app.path,UInt32(RENAME_SWAP)) == 0 else {
                        throw UpgradeError("Couldn’t replace the app. Check permissions in Applications.")
                    }
                    swapped = true
                }
                guard let info = NSDictionary(contentsOf:app.appendingPathComponent("Contents/Info.plist")),
                      info["ShurongoReleaseTag"] as? String == target.tag else {
                    throw UpgradeError("The installed version didn’t match the expected release.")
                }
                title.stringValue = "Reopening Shurongo…"
                _ = try await NSWorkspace.shared.openApplication(at:app,configuration:.init())
                if swapped { try? FileManager.default.removeItem(at:staged); try? FileManager.default.removeItem(at:folder) }
            } catch {
                if swapped { _ = renamex_np(staged.path,app.path,UInt32(RENAME_SWAP)) }
                let alert = NSAlert()
                alert.messageText = "Couldn’t finish the update"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle:"OK")
                if FileManager.default.fileExists(atPath:app.path) { alert.addButton(withTitle:"Reopen Shurongo") }
                if alert.runModal() == .alertSecondButtonReturn { NSWorkspace.shared.open(app) }
            }
            ui.terminate(nil)
        }
        ui.run()
    }
}
