import OpenKit
import SwiftUI

struct AppRowView: View {
    let app: AppEntry
    let query: String
    let alias: String?
    let aliases: [String]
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
        .contentShape(.rect)
    }
}

#if DEBUG
#Preview("Rows") {
    VStack(spacing: 2) {
        AppRowView(app: .previewSamples[0], query: "saf", alias: nil, aliases: [], isSelected: true)
        AppRowView(app: .previewSamples[1], query: "saf", alias: nil, aliases: [], isSelected: false)
        AppRowView(app: .previewSamples[2], query: "", alias: nil, aliases: ["music"], isSelected: false)
    }
    .padding(8)
    .frame(width: 520)
    .background(.black)
}
#endif
