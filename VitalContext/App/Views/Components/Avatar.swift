import SwiftUI

// A circular initials badge — green fill, white letters — used in the Home greeting and the
// History rows, echoing the reference apps' avatar style.
struct Avatar: View {
    let text: String
    var size: CGFloat = 40

    // Up to two initials derived from the source text; falls back to a glyph when empty.
    private var initials: String {
        let words = text.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "_" })
        let letters = words.prefix(2).compactMap { $0.first }
        let joined = String(letters).uppercased()
        return joined.isEmpty ? "•" : joined
    }

    var body: some View {
        Text(initials)
            .font(Theme.font(size: size * 0.38, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.Palette.accent, in: Circle())
    }
}
