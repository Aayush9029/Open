import SwiftUI

/// One row in the actions panel: icon, title, and a trailing shortcut hint.
struct ActionRow<Trailing: View>: View {
    private let title: LocalizedStringKey
    private let systemImage: String
    private let tint: Color?
    private let action: () -> Void
    private let trailing: Trailing

    init(
        _ title: LocalizedStringKey,
        systemImage: String,
        tint: Color? = nil,
        action: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.action = action
        self.trailing = trailing()
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .frame(width: 18)
                    .foregroundStyle(tint ?? .secondary)
                Text(title)
                    .foregroundStyle(tint ?? .primary)
                Spacer()
                trailing
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .contentShape(.rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }
}

#if DEBUG
#Preview("Action rows") {
    VStack(spacing: 0) {
        ActionRow("Open", systemImage: "arrow.up.forward.app", action: {}) {
            KeyCap(symbol: "return")
        }
        ActionRow("Show in Finder", systemImage: "folder", action: {}) {
            KeyChord("⌘", "R")
        }
    }
    .frame(width: 300)
    .padding()
    .background(.black)
}
#endif
