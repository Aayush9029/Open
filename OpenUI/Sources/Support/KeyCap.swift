import SwiftUI

/// A small keyboard-key chip, e.g. `⌘` or the return glyph, used in the action capsule.
struct KeyCap: View {
    var text: String?
    var symbol: String?

    init(text: String) {
        self.text = text
    }

    init(symbol: String) {
        self.symbol = symbol
    }

    var body: some View {
        content
            .font(.system(size: 11, weight: .medium))
            .frame(minWidth: 16, minHeight: 16)
            .padding(.horizontal, 3)
            .background(.white.opacity(0.16), in: .rect(cornerRadius: 4))
    }

    @ViewBuilder private var content: some View {
        if let symbol {
            Image(systemName: symbol)
        } else if let text {
            Text(text)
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
