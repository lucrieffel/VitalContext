import SwiftUI

// Temporary empty-state shown in the tabs until their real screens arrive. Removed as each
// tab is built out in Phases 4 and 6.
struct PhasePlaceholder: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(Theme.title)
                    .foregroundStyle(Theme.Palette.accent)
                Text(title)
                    .font(Theme.headline)
                    .foregroundStyle(Theme.Palette.primaryText)
                Text(detail)
                    .font(Theme.callout)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 80)
            .padding()
            .iPadReadableWidth()
            .frame(maxWidth: .infinity)
        }
        .background(Theme.Palette.background)
    }
}
