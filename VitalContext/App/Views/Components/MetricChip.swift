import SwiftUI

// A small pill used for status (refused / error) and inside the Inspector. The tint drives both
// the text and a soft matching fill.
struct MetricChip: View {
    let systemImage: String
    let text: String
    var tint: Color = Theme.Palette.secondaryText

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(Theme.caption)
        .foregroundStyle(tint)
        .padding(.horizontal, Theme.Spacing.sm)
        .padding(.vertical, 5)
        .background(tint.opacity(0.12), in: Capsule(style: .continuous))
    }
}
