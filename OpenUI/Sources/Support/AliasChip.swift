import SwiftUI

/// A capsule chip showing one user-defined alias next to an app row.
struct AliasChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.white.opacity(0.1), in: .capsule)
    }
}

#if DEBUG
#Preview("Alias chips") {
    HStack(spacing: 4) {
        AliasChip(text: "music")
        AliasChip(text: "tunes")
    }
    .padding()
    .background(.black)
}
#endif
