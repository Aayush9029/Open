import SwiftUI

/// A small keyboard-key chip, e.g. `⌘` or the return glyph, used in the action capsule.
struct KeyCap: View {
    private enum Glyph {
        case text(String)
        case symbol(String)
    }

    private let glyph: Glyph

    init(text: String) {
        glyph = .text(text)
    }

    init(symbol: String) {
        glyph = .symbol(symbol)
    }

    var body: some View {
        glyphView
            .font(.subheadline.weight(.medium))
            .frame(minWidth: 16, minHeight: 16)
            .padding(.horizontal, 3)
            .background(.quaternary, in: .rect(cornerRadius: 4))
    }

    @ViewBuilder private var glyphView: some View {
        switch glyph {
        case let .text(text):
            Text(text)
        case let .symbol(name):
            Image(systemName: name)
        }
    }
}

#if DEBUG
#Preview("Key caps") {
    HStack(spacing: 6) {
        KeyCap(symbol: "return")
        KeyCap(text: "⌘")
        KeyCap(text: "K")
    }
    .padding()
    .background(.black)
}
#endif
