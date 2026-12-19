#if OLONGHON_WORKSPACE && OLONGHON_DIALOG_TEST
import AppKit

// The test build is a separate bundle. It will only run the explicit matrix.
@MainActor enum WorkspaceTest {
    static weak var revokeButton: NSButton?
    static weak var tabs: Tabs?
    static var started = false
    static var index = 0
    static var failures = 0
    static let cases:[(InvestigationClient.Kind,String)] = [
        (.claude,"Completed"),(.codex,"Completed"),(.claude,"Revoked"),(.codex,"Revoked"),
        (.claude,"Denied"),(.codex,"Denied")
    ]
    static var deny:Bool { cases[index].1 == "Denied" }
    static var expected:String { cases[index].1 }
    static var output:URL!
    static var clicked = false
    static var rows = [InvestigationRecord]()
    static func begin(_ switcher:ProjectSwitcher) {
        guard !started else { return }
        started = true
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--workspace-test",
              switcher.active.projectID == WorkspaceInvestigation.sampleID else { exit(2) }
        output = URL(fileURLWithPath:CommandLine.arguments[2])
        tabs = switcher.active
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { next() }
    }
    static func capture(_ name:String) {
        guard let view = tabs?.window?.contentView ?? NSApp.windows.first(where:{$0.isVisible && $0.frame.width > 800})?.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name+".png"))
    }
    static func next() {
        guard let tabs else { exit(3) }
        if index >= cases.count {
            guard let data = UserDefaults.standard.data(forKey:WorkspaceInvestigation.storeKey),
                  let saved = try? JSONDecoder().decode([InvestigationRecord].self,from:data),
                  saved.prefix(rows.count).map(\.id) == rows.reversed().map(\.id) else { exit(4) }
            NotificationCenter.default.post(name:Notification.Name("test.openHistory"),object:nil)
            DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                guard let view = tabs.window?.attachedSheet?.contentView,
                      let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { exit(5) }
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try? bitmap.representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent("history.png"))
                print("History verified",rows.count,"sessions")
                fflush(stdout)
                exit(failures == 0 ? 0 : 1)
            }
            return
        }
        UserDefaults.standard.set(cases[index].0.rawValue,forKey:"olonghon.preferredClient")
        if index == 0 { capture("overview") }
        clicked = false
        print("Starting",cases[index].0.title,expected)
        fflush(stdout)
        WorkspaceInvestigation.shared.start(cases[index].0,in:tabs)
    }
    static func didRead() {
        let model = WorkspaceInvestigation.shared
        guard model.reads.count == 1 else { return }
        if index < 2 { capture("active") }
        if expected == "Revoked", let button = revokeButton, button.window != nil,
           button.isEnabled && model.state == "Read-only access active" {
            button.performClick(nil)
            clicked = true
        }
    }
    static func finished(_ row:InvestigationRecord, closed:Bool, cleaned:Bool) {
        let mode = expected
        var ok = row.outcome == mode && row.project == WorkspaceInvestigation.sampleID && row.client == cases[index].0.title
        switch mode {
        case "Completed": ok = ok && row.auditClosed == true && closed && cleaned && row.delivered == 3 && row.reads.count == 3
        case "Revoked": ok = ok && row.auditClosed == true && clicked && closed && cleaned && row.reads.count == 1 && row.delivered == 0 && row.bytes == 0
        default: ok = ok && !closed && !cleaned && row.reads.isEmpty && row.delivered == 0
        }
        if !ok { failures += 1 }
        print(ok ? "PASS" : "FAIL",row.client,row.outcome,"SSH",row.reads,"authorized",row.delivered,"bytes",row.bytes,"closed",closed,"cleaned",cleaned,"clicked",clicked)
        fflush(stdout)
        rows.append(row)
        try? JSONEncoder().encode(rows).write(to:output.appendingPathComponent("sessions.json"),options:.atomic)
        index += 1
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) {
            if index == 1 { capture("completed") }
            if index == 4 { capture("revoked") }
            if index == 6 { capture("denied") }
            next()
        }
    }
}
#endif
