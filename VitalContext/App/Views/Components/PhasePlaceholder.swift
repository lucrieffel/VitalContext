import SwiftUI

// A friendly empty-state shown when a feature isn't available in the current build.
struct PhasePlaceholder: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        ScrollView {
            VStack(spacing: Theme.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(Theme.title)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(Theme.Palette.accent, in: Circle())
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
