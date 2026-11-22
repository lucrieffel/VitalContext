import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The single place hex codes and point sizes are allowed to live. Views reference semantic
// palette constants, Theme fonts, and the layout tokens only. (brief section 4 / DoD)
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
    // A light, warm palette: cream canvas, white cards, dark-green accent. Tuned to read as a
    // calm consumer health app rather than a dark research console.
    enum Palette {
        static let background = Color(hex: 0xF4F1E9)        // warm cream canvas
        static let surface = Color(hex: 0xFFFFFF)           // card fills
        static let surfaceElevated = Color(hex: 0xFBF9F3)   // insets inside cards / grouped rows
        static let primaryText = Color(hex: 0x1E1E1C)
        static let secondaryText = Color(hex: 0x8B8678)     // warm gray
        static let accent = Color(hex: 0x3C6B47)            // dark green
        static let accentSoft = Color(hex: 0xE8F0E6)        // soft green tint for chips / CTAs
        static let positive = Color(hex: 0x3C6B47)
        static let negative = Color(hex: 0xC0564B)
        static let warning = Color(hex: 0xC8923A)
        static let divider = Color(hex: 0xE7E1D5)
    }

    // Layout tokens so views never hardcode radii / spacing.
    enum Radius {
        static let card: CGFloat = 18
        static let field: CGFloat = 14
        static let pill: CGFloat = 999
    }

    enum Spacing {
        static let xs: CGFloat = 6
        static let sm: CGFloat = 10
        static let md: CGFloat = 16
        static let lg: CGFloat = 24
        static let xl: CGFloat = 36
    }

    // A soft card shadow — barely-there, warm-neutral.
    enum Shadow {
        static let color = Color(hex: 0x1E1E1C, alpha: 0.06)
        static let radius: CGFloat = 12
        static let y: CGFloat = 4
    }

    // Dynamic Type aware, with a 15 percent bump on iPad where the reading distance is
    // greater. This is the only file that calls .system(size:).
    static func font(size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .rounded) -> Font {
        #if canImport(UIKit)
        let multiplier: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 1.15 : 1.0
        let scaled = UIFontMetrics.default.scaledValue(for: size * multiplier)
        return .system(size: scaled, weight: weight, design: design)
        #else
        // macOS has no Dynamic Type scaling; use the iPad size for the similar reading distance.
        return .system(size: size * 1.15, weight: weight, design: design)
        #endif
    }

    // Display / body use the friendlier rounded design.
    static let largeTitle = font(size: 34, weight: .bold)
    static let title = font(size: 28, weight: .bold)
    static let headline = font(size: 20, weight: .semibold)
    static let body = font(size: 17)
    static let bodyMedium = font(size: 17, weight: .medium)
    static let callout = font(size: 15)
    static let caption = font(size: 13)

    // Aligned numbers are the whole point of the inspector, so it uses monospaced variants.
    static let mono = font(size: 14, design: .monospaced)
    static let monoCaption = font(size: 12, design: .monospaced)
}
