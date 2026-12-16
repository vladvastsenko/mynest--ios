import SwiftUI

enum NestAppearance: String, CaseIterable {
    case system, light, dark, ocean, sand, lavender

    static func effective(_ saved: String, premium: Bool) -> NestAppearance {
        guard let choice = NestAppearance(rawValue: saved) else { return .system }
        return choice.premiumOnly && !premium ? .system : choice
    }

    var premiumOnly: Bool { [.ocean, .sand, .lavender].contains(self) }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .dark: return .dark
        default: return .light
        }
    }

    func colors(systemDark: Bool) -> (background: Color, panel: Color, accent: Color, text: Color) {
        switch self {
        case .ocean: return (rgb(0xEDF5FA), .white, rgb(0x285F85), rgb(0x163B52))
        case .sand: return (rgb(0xFFF3DF), .white, rgb(0x895A2B), rgb(0x59402A))
        case .lavender: return (rgb(0xF5EFFA), .white, rgb(0x725091), rgb(0x403052))
        default:
            if self == .dark || (self == .system && systemDark) {
                return (rgb(0x202923), rgb(0x29342D), rgb(0xA8CBB4), rgb(0xEBF0EC))
            }
            return (rgb(0xF7F4ED), .white, rgb(0x466F59), rgb(0x30493C))
        }
    }

    func label(locale: Locale) -> String {
        if premiumOnly { return NestText.value("theme_" + rawValue, locale: locale, table: "NestAppearance") }
        return NestText.value(rawValue, locale: locale)
    }

    private func rgb(_ hex: UInt32) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 255) / 255,
              green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: 1)
    }
}
