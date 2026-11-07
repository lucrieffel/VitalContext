import SwiftUI

// A white rounded card with a soft shadow — the single container used across every screen,
// replacing the ad-hoc RoundedRectangle backgrounds that were scattered through the views.
struct Card<Content: View>: View {
    var padding: CGFloat = Theme.Spacing.md
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
    }
}

private struct CardSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .shadow(color: Theme.Shadow.color, radius: Theme.Shadow.radius, x: 0, y: Theme.Shadow.y)
    }
}

extension View {
    // Wraps any view in the standard card surface (fill + radius + shadow) without forcing the
    // Card container's padding/alignment — handy for rows that manage their own layout.
    func cardSurface() -> some View {
        modifier(CardSurface())
    }
}
