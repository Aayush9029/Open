import SwiftUI

struct AppIconView: View {
    let url: URL

    var body: some View {
        if let icon = IconCache.shared.icon(for: url, points: 48) {
            Image(decorative: icon, scale: 2)
                .resizable()
                .aspectRatio(contentMode: .fit)
        }
    }
}

#if DEBUG
#Preview("Icon") {
    AppIconView(url: URL(filePath: "/System/Applications/Music.app"))
        .frame(width: 96, height: 96)
        .padding()
}
#endif
