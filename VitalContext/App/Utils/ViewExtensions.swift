import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Constrains content to a comfortable reading width on iPad and leaves iPhone full-bleed.
// Every top-level ScrollView applies this; auth forms use the narrow value. (brief section 4)
// The Mac counts as wide: its windows have iPad-like reading distance and width.
private var isWideIdiom: Bool {
    #if canImport(UIKit)
    UIDevice.current.userInterfaceIdiom == .pad
    #else
    true
    #endif
}

private struct ReadableWidth: ViewModifier {
    let maxWidth: CGFloat

    func body(content: Content) -> some View {
        if isWideIdiom {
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

// iOS-only modifiers, applied on iOS and skipped on the Mac build, so views need no #if.
extension View {
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    // Email field: email keyboard, no auto-capitalisation (iOS); no autocorrect on both.
    func emailEntry() -> some View {
        #if os(iOS)
        keyboardType(.emailAddress)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        #else
        autocorrectionDisabled()
        #endif
    }
}

extension ToolbarItemPlacement {
    // The trailing nav-bar slot on iOS; the primary toolbar slot on the Mac.
    static var trailingBar: ToolbarItemPlacement {
        #if os(iOS)
        .topBarTrailing
        #else
        .primaryAction
        #endif
    }
}
