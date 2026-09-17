import SwiftUI

// An iMessage-style "typing" bubble: three dots that pulse while the model is working.
struct TypingIndicator: View {
    @State private var animating = false

    var body: some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Theme.Palette.secondaryText)
                        .frame(width: 7, height: 7)
                        .scaleEffect(animating ? 1 : 0.55)
                        .opacity(animating ? 1 : 0.4)
                        .animation(
                            .easeInOut(duration: 0.6)
                                .repeatForever(autoreverses: true)
                                .delay(Double(index) * 0.2),
                            value: animating
                        )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: 16))
            Spacer(minLength: 40)
        }
        .onAppear { animating = true }
    }
}
