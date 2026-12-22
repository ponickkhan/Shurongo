import AppKit
import Darwin

// A separate process stays visible while the parent exits. Never accept an executable path from release metadata.
@main struct ShurongoUpdater {
    @MainActor static func main() {
        let args = CommandLine.arguments
        guard args.count == 5,let signature = Data(base64Encoded:args[4]),signature.count == 64,let pid = Int32(args[1]),pid > 1,let target = ReleaseVersion(args[2]) else { return }
        let app = URL(fileURLWithPath:args[0]).standardizedFileURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        guard let bundle = Bundle(url:app),bundle.bundleIdentifier == "local.shurongo.workspace",
              let tag = bundle.object(forInfoDictionaryKey:"ShurongoReleaseTag") as? String,
              let key = bundle.object(forInfoDictionaryKey:"ShurongoUpdateKey") as? String,
              Data(base64Encoded:key)?.count == 32,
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
            let folder = URL(fileURLWithPath:args[3]).standardizedFileURL
            do {
                for _ in 0..<300 {
                    if kill(pid,0) == -1 && errno == ESRCH { break }
                    try await Task.sleep(for:.milliseconds(100))
                }
                guard kill(pid,0) == -1 && errno == ESRCH else { throw UpgradeError("Shurongo is still open. No update was installed.") }
                try await SignedAppUpdate.install(app:app,folder:folder,current:current,target:target,key:key,signature:signature) {
                    title.stringValue = "Reopening Shurongo…"
                    // Never activate a preview or an old instance with the same bundle ID.
                    let configuration = NSWorkspace.OpenConfiguration()
                    configuration.createsNewApplicationInstance = true
                    configuration.allowsRunningApplicationSubstitution = false
                    let launched = try await NSWorkspace.shared.openApplication(at:app,configuration:configuration)
                    guard launched.processIdentifier != pid, !launched.isTerminated,
                          launched.bundleURL?.resolvingSymlinksInPath().path == app.resolvingSymlinksInPath().path else {
                        throw UpgradeError("The updated copy of Shurongo did not open.")
                    }
                }
            } catch {
                // Release the outgoing directory before offering to reopen a restored app.
                try? FileHandle.standardInput.close()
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
