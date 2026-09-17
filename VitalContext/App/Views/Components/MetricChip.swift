import SwiftUI

// A small monospaced metric pill used under answers and in session headers.
struct MetricChip: View {
    let systemImage: String
    let text: String
    var tint: Color = Theme.Palette.secondaryText

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: systemImage)
            Text(text)
        }
        .font(Theme.monoCaption)
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Theme.Palette.surfaceElevated, in: Capsule())
    }
}
