import SwiftUI

/// A row of key caps for a multi-key shortcut, e.g. `⌘ K`.
struct KeyChord: View {
    private let keys: [String]

    init(_ keys: String...) {
        self.keys = keys
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(keys, id: \.self) { key in
                KeyCap(text: key)
            }
        }
    }
}

#if DEBUG
#Preview("Key chords") {
    VStack(spacing: 8) {
        KeyChord("⌘", "K")
        KeyChord("⌘", "R")
    }
    .padding()
    .background(.black)
}
#endif
