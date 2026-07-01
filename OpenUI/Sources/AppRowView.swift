import OpenKit
import SwiftUI

struct AppRowView: View {
    let app: AppEntry
    let query: String
    let alias: String?
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            AppIconView(url: app.url)
                .frame(width: 22, height: 22)
            HStack(spacing: 6) {
                SearchHighlightText(text: app.name, query: query)
                    .lineLimit(1)
                if let alias {
                    Text("(\(alias))")
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Text("Application")
                .foregroundStyle(.secondary)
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
        AppRowView(app: .previewSamples[0], query: "saf", alias: nil, isSelected: true)
        AppRowView(app: .previewSamples[1], query: "saf", alias: nil, isSelected: false)
        AppRowView(app: .previewSamples[2], query: "", alias: "music", isSelected: false)
    }
    .padding(8)
    .frame(width: 520)
    .background(.black)
}
#endif
