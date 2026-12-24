import Foundation
import Observation

enum WorkspaceTheme:String,CaseIterable {
    case clean = "Clean", paper = "Paper", midnight = "Midnight", graphite = "Graphite", lagoon = "Lagoon", ember = "Ember"
    case carbon = "Carbon", porcelain = "Porcelain"
    var usesStudioLayout:Bool { self == .carbon || self == .porcelain }
    var isLight:Bool { self == .clean || self == .paper || self == .porcelain }
}

@Observable final class Appearance {
    enum Mode:String,CaseIterable { case automatic = "Auto", light = "Light", dark = "Dark" }
    static let shared = Appearance()
    static let didChange = Notification.Name("ShurongoAppearanceDidChange")

    private let defaults:UserDefaults
    private(set) var mode:Mode
    private(set) var lightTheme:WorkspaceTheme
    private(set) var darkTheme:WorkspaceTheme
    private var systemDark = false

    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        let previous = defaults.string(forKey:"workspace.theme").flatMap(WorkspaceTheme.init(rawValue:))
        let dark = defaults.string(forKey:"workspace.darkTheme").flatMap(WorkspaceTheme.init(rawValue:)) ?? previous
        let light = defaults.string(forKey:"workspace.lightTheme").flatMap(WorkspaceTheme.init(rawValue:)) ?? previous
        lightTheme = light.flatMap { $0.isLight ? $0 : nil } ?? .clean
        darkTheme = dark.flatMap { $0.isLight ? nil : $0 } ?? .midnight
        // Preserve a manually chosen palette on upgrade. Fresh installations follow macOS.
        mode = defaults.string(forKey:"workspace.appearance").flatMap(Mode.init(rawValue:))
            ?? previous.map { $0.isLight ? .light : .dark } ?? .automatic
    }

    var theme:WorkspaceTheme {
        switch mode {
        case .automatic: return systemDark ? darkTheme : lightTheme
        case .light: return lightTheme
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
        if palette.isLight { lightTheme = palette } else { darkTheme = palette }
        mode = palette.isLight ? .light : .dark
        persist(from:old)
    }
    private func persist(from old:WorkspaceTheme) {
        defaults.set(mode.rawValue,forKey:"workspace.appearance")
        defaults.set(lightTheme.rawValue,forKey:"workspace.lightTheme")
        defaults.set(darkTheme.rawValue,forKey:"workspace.darkTheme")
        defaults.set(theme.rawValue,forKey:"workspace.theme")
        notifyIfChanged(from:old)
    }
    private func notifyIfChanged(from old:WorkspaceTheme) {
        if theme != old { NotificationCenter.default.post(name:Self.didChange,object:self) }
    }
}
