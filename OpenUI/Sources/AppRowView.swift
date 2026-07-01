import OpenKit
import SwiftUI

struct AppRowView: View {
    let app: AppEntry
    let query: String
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            AppIconView(url: app.url)
                .frame(width: 26, height: 26)
            SearchHighlightText(text: app.name, query: query)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSelected ? Color.accentColor : Color.clear)
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .clipShape(.rect(cornerRadius: 8))
        .contentShape(.rect)
    }
}
