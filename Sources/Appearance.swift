import Foundation
import Observation

enum WorkspaceTheme:String,CaseIterable {
    case midnight = "Midnight", clean = "Clean", graphite = "Graphite", lagoon = "Lagoon"
}

@Observable final class Appearance {
    enum Mode:String,CaseIterable { case automatic = "Auto", light = "Light", dark = "Dark" }
    static let shared = Appearance()
    static let didChange = Notification.Name("ShurongoAppearanceDidChange")

    private let defaults:UserDefaults
    private(set) var mode:Mode
    private(set) var darkTheme:WorkspaceTheme
    private var systemDark = false

    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        let previous = defaults.string(forKey:"workspace.theme").flatMap(WorkspaceTheme.init(rawValue:))
        let dark = defaults.string(forKey:"workspace.darkTheme").flatMap(WorkspaceTheme.init(rawValue:)) ?? previous
        darkTheme = dark == .clean ? .midnight : dark ?? .midnight
        // Preserve a manually chosen palette on upgrade. Fresh installations follow macOS.
        mode = defaults.string(forKey:"workspace.appearance").flatMap(Mode.init(rawValue:))
            ?? previous.map { $0 == .clean ? .light : .dark } ?? .automatic
    }

    var theme:WorkspaceTheme {
        switch mode {
        case .automatic: return systemDark ? darkTheme : .clean
        case .light: return .clean
        case .dark: return darkTheme
        }
    }
    func systemChanged(dark:Bool) {
        guard systemDark != dark else { return }
        let old = theme
        systemDark = dark
        notifyIfChanged(from:old)
    }
    func setMode(_ choice:Mode) {
        let old = theme
        mode = choice
        persist(from:old)
    }
    func select(_ palette:WorkspaceTheme) {
        let old = theme
        if palette != .clean { darkTheme = palette }
        mode = palette == .clean ? .light : .dark
        persist(from:old)
    }
    private func persist(from old:WorkspaceTheme) {
        defaults.set(mode.rawValue,forKey:"workspace.appearance")
        defaults.set(darkTheme.rawValue,forKey:"workspace.darkTheme")
        defaults.set(theme.rawValue,forKey:"workspace.theme")
        notifyIfChanged(from:old)
    }
    private func notifyIfChanged(from old:WorkspaceTheme) {
        if theme != old { NotificationCenter.default.post(name:Self.didChange,object:self) }
    }
}
