#if OLONGHON_LAB || OLONGHON_WORKSPACE
import AppKit
import Security
import Darwin

// The direct parent must be a running, signed CLI. Reject shells, wrappers,
// launchd adoption and changes of executable. MCP clientInfo is untrusted.
struct InvestigationClient: Equatable {
    enum Kind: String, CaseIterable {
        case claude, codex
        var title: String { self == .claude ? "Claude Code" : "Codex" }
        var identifier: String { self == .claude ? "com.anthropic.claude-code" : "codex" }
        var team: String { self == .claude ? "Q6L2SF6YDW" : "2DC432GLL2" }
        func requirement() -> SecRequirement? {
            let condition = """
            identifier "\(identifier)" and anchor apple generic and
            certificate 1[field.1.2.840.113635.100.6.2.6] exists and
            certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
            certificate leaf[subject.OU] = "\(team)"
            """
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(condition as CFString, [], &requirement) == errSecSuccess else { return nil }
            return requirement
        }
        func matches(_ code: SecCode) -> Bool {
            guard let requirement = requirement() else { return false }
            return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
    }
    let kind: Kind
    let pid: pid_t
    let uid: uid_t
    let codeHash: Data
    var label: String { "\(kind.rawValue)-\(pid)" }

    let relay: pid_t?
    func revalidate() throws -> Bool {
        if let relay {
            guard try Self.process(relay).kp_eproc.e_ppid == pid else { return false }
            return try Self.verify(pid, relay:relay) == self
        }
        return try Self.current() == self
    }
    static func current() throws -> Self {
        let parent = getppid()
        let client = try verify(parent, relay:nil)
        guard getppid() == parent else { throw LabError.client }
        return client
    }
    static func process(_ pid:pid_t) throws -> kinfo_proc {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard pid > 1, getuid() == geteuid(), getuid() != 0,
              sysctl(&mib, 4, &info, &size, nil, 0) == 0, size == MemoryLayout<kinfo_proc>.size,
              info.kp_eproc.e_ucred.cr_uid == getuid() else { throw LabError.client }
        return info
    }
    static func verify(_ pid:pid_t, relay:pid_t?) throws -> Self {
        let _ = try process(pid)
        var guest: SecCode?
        var signing: CFDictionary?
        var code: SecStaticCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
              let kind = Kind.allCases.first(where: { $0.matches(guest) }),
              SecCodeCopyStaticCode(guest, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, [], &signing) == errSecSuccess,
              let hash = (signing as? [String:Any])?[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty else { throw LabError.client }
        return Self(kind: kind, pid: pid, uid: getuid(), codeHash: hash, relay:relay)
    }
}

@MainActor
enum InvestigationApproval {
    static func present(_ client: InvestigationClient, project: Project, folder: URL, details: String? = nil, recovery: Bool = false, tool:String? = nil, actionLabel:String? = nil) -> Bool {
        let alert = NSAlert()
        #if OLONGHON_WORKSPACE
        if let url = Bundle.main.url(forResource:"Olonghon",withExtension:"svg"),
           let icon = NSImage(contentsOf:url) { alert.icon = icon }
        #endif
        alert.messageText = recovery ? "Allow \(client.kind.title) to restart the lab worker?" : "Allow \(client.kind.title) to read the local lab?"
        alert.informativeText = """
        \(project.name) · Verified \(client.kind.title) (PID \(client.pid))

        Worker health, sync error log and job history only. Filtered results may go to the AI provider.

        Up to 3 reads, 3 KiB or 5 minutes. Access ends on disconnect. No shell, files, writes or saved connections.
        """
        if let details {
            alert.informativeText = "\(project.name) · Verified \(client.kind.title)\n\n" + details
        }
        if let tool { alert.messageText = "Allow \(client.kind.title) to call \(tool)?" }
        if let actionLabel { alert.messageText = actionLabel+" with "+client.kind.title+"?" }
        let deny = alert.addButton(withTitle: "Deny")
        let allow = alert.addButton(withTitle: recovery ? "Restart once" : "Allow once")
        deny.keyEquivalent = "\r"
        allow.keyEquivalent = ""
        alert.window.title = "Shurongo · Agent access"
        NSApp.activate(ignoringOtherApps: true)
        let deadline = Date().addingTimeInterval(45)
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            if Date() >= deadline || (try? client.revalidate()) != true { NSApp.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        #if OLONGHON_DIALOG_TEST
        // Compiled only in the separate test bundle. Exercise real AppKit controls.
        alert.window.appearance = NSAppearance(named: .aqua)
            #if OLONGHON_WORKSPACE
            WorkspaceTest.prompts += 1
            let test = (ChatHost.testRoot.map { FileManager.default.fileExists(atPath:$0.appendingPathComponent("decline").path) } ?? WorkspaceTest.deny) ? "test-deny" : "test-allow"
            let capture = ChatHost.testRoot?.appendingPathComponent("chat-approval.png") ?? (WorkspaceTest.trial.name == "tools-ask" ? WorkspaceTest.output.appendingPathComponent("tools-approval.png") : WorkspaceTest.trial.name == "dynamic-pair" ? WorkspaceTest.output.appendingPathComponent("dynamic-approval.png") : recovery ? WorkspaceTest.output.appendingPathComponent("restart-approval.png") : WorkspaceTest.trial.name == "extra" ? WorkspaceTest.output.appendingPathComponent("approval.png") : nil)
            #else
            let test = CommandLine.arguments.last
            #endif
        #if OLONGHON_WORKSPACE
        let delay = ChatHost.testRoot.map { FileManager.default.fileExists(atPath:$0.appendingPathComponent("pause").path) } == true ? 10.0 : 0.45
        #else
        let delay = 0.45
        #endif
        let click = Timer(timeInterval: delay, repeats: false) { _ in
            guard alert.window.isVisible else { NSApp.abortModal(); return }
            let view = alert.window.contentView!
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                let png = bitmap.representation(using: .png, properties: [:])
                try? png?.write(to: folder.appendingPathComponent("dialog.png"))
                #if OLONGHON_WORKSPACE
                // The window material is composited separately by AppKit.
                if let capture, let context = NSGraphicsContext(bitmapImageRep:bitmap) {
                    NSGraphicsContext.saveGraphicsState()
                    NSGraphicsContext.current = context
                    NSColor.white.setFill()
                    view.bounds.fill(using:.destinationOver)
                    NSGraphicsContext.restoreGraphicsState()
                    try? bitmap.representation(using:.png,properties:[:])?.write(to:capture)
                }
                #endif
            }
            (test == "test-allow" ? allow : deny).performClick(nil)
        }
        RunLoop.main.add(click, forMode: .modalPanel)
        defer { click.invalidate() }
        #endif
        return alert.runModal() == .alertSecondButtonReturn && Date() < deadline
            && (try? client.revalidate()) == true
    }
}
#endif
