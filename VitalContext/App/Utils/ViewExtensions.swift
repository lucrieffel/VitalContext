import SwiftUI
import UIKit

// Constrains content to a comfortable reading width on iPad and leaves iPhone full-bleed.
// Every top-level ScrollView applies this; auth forms use the narrow value. (brief section 4)
private struct ReadableWidth: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .pad {
            content.frame(maxWidth: maxWidth)
        } else {
            content
        }
    }
}

extension View {
    func iPadReadableWidth(_ maxWidth: CGFloat = 700) -> some View {
        modifier(ReadableWidth(maxWidth: maxWidth))
    }

    func iPadReadableWidthNarrow() -> some View {
        iPadReadableWidth(440)
    }
}
