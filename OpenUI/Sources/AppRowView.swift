import OpenKit
import SwiftUI

struct AppRowView: View {
    let app: AppEntry
    let query: String
    let alias: String?
    let aliases: [String]
    var shortcutHint: String?
    let isSelected: Bool

    /// The matched alias leads so results never look arbitrary; up to three chips total.
    private var chipAliases: [String] {
        guard let alias else { return Array(aliases.prefix(3)) }
        return Array(([alias] + aliases.filter { $0 != alias }).prefix(3))
    }

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(url: app.url)
                .frame(width: 22, height: 22)
            SearchHighlightText(text: app.name, query: query)
                .lineLimit(1)
            Spacer(minLength: 12)
            HStack(spacing: 4) {
                ForEach(chipAliases, id: \.self) { chip in
                    Text(chip)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.white.opacity(0.1), in: .capsule)
                }
            }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.white.opacity(0.14) : Color.clear, in: .rect(cornerRadius: 10))
        .overlay(alignment: .trailing) {
            if let shortcutHint {
                ShortcutHintOverlay(hint: shortcutHint)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .clipShape(.rect(cornerRadius: 10))
        .contentShape(.rect)
    }
}

/// `⌘ n` badge riding the row's trailing edge, fading the content beneath it out with a
/// left-to-right progressive frost so it reads as a floating overlay, not a column.
private struct ShortcutHintOverlay: View {
    let hint: String

    private let badgeWidth: CGFloat = 52

    var body: some View {
        HStack(spacing: 4) {
            Text("⌘")
            Text(hint)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(.white.opacity(0.16), in: .rect(cornerRadius: 6))
        .shadow(color: .black.opacity(0.35), radius: 5, y: 1)
        .padding(.trailing, 10)
        .frame(width: badgeWidth * 4, alignment: .trailing)
        .background {
            Rectangle()
                .fill(.ultraThinMaterial)
                .mask {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.85), .black],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
        }
    }
}

#if DEBUG
#Preview("Rows") {
    VStack(spacing: 2) {
        AppRowView(app: .previewSamples[0], query: "saf", alias: nil, aliases: [], shortcutHint: "1", isSelected: true)
        AppRowView(app: .previewSamples[1], query: "saf", alias: nil, aliases: [], shortcutHint: "2", isSelected: false)
        AppRowView(app: .previewSamples[2], query: "", alias: nil, aliases: ["music"], isSelected: false)
    }
    .padding(8)
    .frame(width: 520)
    .background(.black)
}
#endif
