import Foundation

@main struct AppearanceSmoke {
    static func main() {
        let suite = "appearance.tests."+UUID().uuidString
        let store = UserDefaults(suiteName:suite)!
        defer { store.removePersistentDomain(forName:suite) }
        let app = Appearance(defaults:store)
        precondition(app.mode == .automatic && app.theme == .clean)
        app.systemChanged(dark:true)
        precondition(app.theme == .midnight)
        app.select(.lagoon)
        app.systemChanged(dark:false)
        precondition(app.theme == .lagoon && app.mode == .dark)
        app.setMode(.light)
        app.systemChanged(dark:true)
        precondition(app.theme == .clean && app.mode == .light)
        let reopened = Appearance(defaults:store)
        reopened.setMode(.dark)
        precondition(reopened.theme == .lagoon)
        reopened.setMode(.automatic)
        let auto = Appearance(defaults:store)
        precondition(auto.mode == .automatic && auto.theme == .clean)
        auto.systemChanged(dark:true)
        precondition(auto.theme == .lagoon)
        auto.systemChanged(dark:false)
        precondition(auto.theme == .clean && auto.darkTheme == .lagoon)
        print("PASS automatic appearance, fixed overrides, dark palette and relaunch")
        for theme in WorkspaceTheme.allCases {
            store.removePersistentDomain(forName:suite)
            store.set(theme.rawValue,forKey:"workspace.theme")
            let legacy = Appearance(defaults:store)
            legacy.systemChanged(dark:theme.isLight)
            precondition(legacy.theme == theme && legacy.mode != .automatic)
            legacy.setMode(.automatic)
            legacy.systemChanged(dark:true)
            precondition(legacy.theme == (theme.isLight ? .midnight : theme))
        }
        print("PASS existing theme migration for all workspace palettes")
        let custom = Appearance(defaults:store)
        custom.select(.paper)
        custom.select(.ember)
        custom.setMode(.automatic)
        let follow = Appearance(defaults:store)
        precondition(follow.theme == .paper && follow.mode == .automatic)
        follow.systemChanged(dark:true)
        precondition(follow.theme == .ember)
        follow.systemChanged(dark:false)
        precondition(follow.theme == .paper)
        store.set("Paper",forKey:"workspace.darkTheme")
        store.set("Graphite",forKey:"workspace.lightTheme")
        let repaired = Appearance(defaults:store)
        precondition(repaired.darkTheme == .midnight && repaired.lightTheme == .clean)
        print("PASS independent day and night choices, relaunch and mismatched palette fallback")
    }
}
