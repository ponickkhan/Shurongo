#if OLONGHON_LAB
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
        func matches(_ code: SecCode) -> Bool {
            let condition = """
            identifier "\(identifier)" and anchor apple generic and
            certificate 1[field.1.2.840.113635.100.6.2.6] exists and
            certificate leaf[field.1.2.840.113635.100.6.1.13] exists and
            certificate leaf[subject.OU] = "\(team)"
            """
            var requirement: SecRequirement?
            guard SecRequirementCreateWithString(condition as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
        }
    }
    let kind: Kind
    let pid: pid_t
    let uid: uid_t
    let codeHash: Data
    var label: String { "\(kind.rawValue)-\(pid)" }

    static func current() throws -> Self {
        let pid = getppid()
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var guest: SecCode?
        var signing: CFDictionary?
        var code: SecStaticCode?
        let attributes = [kSecGuestAttributePid as String: NSNumber(value: pid)] as CFDictionary
        guard pid > 1, getuid() == geteuid(), getuid() != 0,
              sysctl(&mib, 4, &info, &size, nil, 0) == 0, size == MemoryLayout<kinfo_proc>.size,
              info.kp_eproc.e_ucred.cr_uid == getuid(),
              SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
              let kind = Kind.allCases.first(where: { $0.matches(guest) }),
              SecCodeCopyStaticCode(guest, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, [], &signing) == errSecSuccess,
              let hash = (signing as? [String:Any])?[kSecCodeInfoUnique as String] as? Data,
              !hash.isEmpty, pid == getppid() else { throw LabError.client }
        return Self(kind: kind, pid: pid, uid: getuid(), codeHash: hash)
    }
}

@MainActor
enum InvestigationApproval {
    static func present(_ client: InvestigationClient, project: Project, folder: URL) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Allow \(client.kind.title) to investigate \(project.name)?"
        alert.informativeText = """
        Verified local app · Process \(client.pid)

        Share worker health, the sync error log and failed job history with \(client.kind.title). Filtered results may be sent to its AI provider.

        Disposable local SSH server only. No shell, file access, database writes or saved connections.

        Access ends after 3 reads, 3 KiB, 5 minutes or disconnect, whichever comes first.
        """
        let deny = alert.addButton(withTitle: "Deny")
        let allow = alert.addButton(withTitle: "Allow once")
        deny.keyEquivalent = "\r"
        allow.keyEquivalent = ""
        alert.window.title = "Shurongo · Investigation"
        NSApp.activate(ignoringOtherApps: true)
        let deadline = Date().addingTimeInterval(45)
        let timer = Timer(timeInterval: 0.5, repeats: true) { _ in
            if Date() >= deadline || getppid() != client.pid { NSApp.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        defer { timer.invalidate() }
        #if OLONGHON_DIALOG_TEST
        // Compiled only in the separate test bundle. Exercise real AppKit controls.
        alert.window.appearance = NSAppearance(named: .aqua)
        let click = Timer(timeInterval: 0.45, repeats: false) { _ in
            guard alert.window.isVisible else { NSApp.abortModal(); return }
            let view = alert.window.contentView!
            if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try? bitmap.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent("dialog.png"))
            }
            let test = CommandLine.arguments.last
            (test == "test-allow" ? allow : deny).performClick(nil)
        }
        RunLoop.main.add(click, forMode: .modalPanel)
        defer { click.invalidate() }
        #endif
        return alert.runModal() == .alertSecondButtonReturn && Date() < deadline
            && (try? InvestigationClient.current()) == client
    }
}
#endif
