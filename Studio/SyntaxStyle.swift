import SwiftUI

enum SyntaxTheme: String, CaseIterable {
    case studio = "Studio", tide = "Tide", orchid = "Orchid"

    func rgb(_ tone: SourceSyntax.Tone, light: Bool) -> Int {
        // Parallel light and dark swatches keep each token's hue across modes.
        func pick(_ day: Int, _ night: Int) -> Int { light ? day : night }
        switch self {
        case .studio:
            // Indigo control flow, blue calls, jade data. Keep operators quiet.
            switch tone {
            case .keyword,.delimiter: return pick(0x6939B5,0xC6A1FF)
            case .function: return pick(0x144EB3,0x80BEFF)
            case .type: return pick(0x006463,0x72D8CF)
            case .string: return pick(0x166437,0xA4D9A0)
            case .number,.constant: return pick(0xA43B17,0xFFB583)
            case .property: return pick(0x8B2D59,0xF09ABA)
            case .variable: return pick(0x273C60,0xD0E2F9)
            default: return pick(0x435067,0xA3B1C8)
            }
        case .tide:
            // A cooler, low-chroma option for dense files.
            switch tone {
            case .keyword,.delimiter: return pick(0x005584,0x7EC8F0)
            case .string: return pick(0x00614B,0x94D9BA)
            case .number,.constant: return pick(0x865005,0xEDC885)
            case .function: return pick(0x005F65,0x67DBD4)
            case .type: return pick(0x4846A1,0xADAFFF)
            case .property: return pick(0x295392,0x9CBDF2)
            default: return pick(0x33485C,0xC6D8E3)
            }
        case .orchid:
            // Rose and amber separate language structure from data.
            switch tone {
            case .keyword,.delimiter: return pick(0xA52357,0xFF9CBF)
            case .string: return pick(0x884506,0xF2C08E)
            case .number,.constant: return pick(0x7040BA,0xC9ABFF)
            case .function: return pick(0x703C99,0xE3ACFF)
            case .type: return pick(0x175E79,0x8ACFE7)
            case .property: return pick(0x874265,0xE0A8C7)
            default: return pick(0x513E5F,0xDED0E5)
            }
        }
    }
}

struct SyntaxStyle: Equatable {
    var theme: SyntaxTheme = .studio
    var emphasis: Double = 1
    var lineFocus = true
}

@Observable final class SyntaxPreferences {
    static let shared = SyntaxPreferences()
    private let defaults: UserDefaults
    var style: SyntaxStyle {
        didSet {
            if style.theme != oldValue.theme { defaults.set(style.theme.rawValue,forKey:"studio.syntax.theme") }
            if style.emphasis != oldValue.emphasis { defaults.set(style.emphasis,forKey:"studio.syntax.emphasis") }
            if style.lineFocus != oldValue.lineFocus { defaults.set(style.lineFocus,forKey:"studio.syntax.lineFocus") }
        }
    }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let theme=SyntaxTheme(rawValue:defaults.string(forKey:"studio.syntax.theme") ?? "") ?? .studio
        let emphasis=defaults.object(forKey:"studio.syntax.emphasis") as? Double ?? 1
        let focus=defaults.object(forKey:"studio.syntax.lineFocus") as? Bool ?? true
        style=SyntaxStyle(theme:theme,emphasis:min(1,max(0,emphasis)),lineFocus:focus)
    }
}
