import SwiftUI
import UIKit

// The single place hex codes and point sizes are allowed to live. Views reference semantic
// palette constants and Theme fonts only. (brief section 4 / DoD)
extension Color {
    init(hex: UInt, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }
}

enum Theme {
    enum Palette {
        static let background = Color(hex: 0x0B0C10)
        static let surface = Color(hex: 0x16181D)
        static let surfaceElevated = Color(hex: 0x1F222A)
        static let primaryText = Color(hex: 0xF2F3F5)
        static let secondaryText = Color(hex: 0x9AA0AA)
        static let accent = Color(hex: 0x4C8DFF)
        static let positive = Color(hex: 0x3FB950)
        static let negative = Color(hex: 0xF85149)
        static let warning = Color(hex: 0xE3B341)
        static let divider = Color(hex: 0x2A2E37)
    }

    // Dynamic Type aware, with a 15 percent bump on iPad where the reading distance is
    // greater. This is the only file that calls .system(size:).
    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        let multiplier: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 1.15 : 1.0
        let scaled = UIFontMetrics.default.scaledValue(for: size * multiplier)
        return .system(size: scaled, weight: weight, design: design)
    }

    static let title = font(size: 28, weight: .bold)
    static let headline = font(size: 20, weight: .semibold)
    static let body = font(size: 17)
    static let callout = font(size: 15)
    static let caption = font(size: 13)

    // Aligned numbers are the whole point of the inspector, so it uses monospaced variants.
    static let mono = font(size: 14, design: .monospaced)
    static let monoCaption = font(size: 12, design: .monospaced)
}
