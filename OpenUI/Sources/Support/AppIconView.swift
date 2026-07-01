import SwiftUI

struct AppIconView: View {
    let url: URL

    var body: some View {
        Image(nsImage: IconCache.shared.icon(for: url))
            .resizable()
            .aspectRatio(contentMode: .fit)
    }
}

#if DEBUG
#Preview("Icon") {
    AppIconView(url: URL(filePath: "/System/Applications/Music.app"))
        .frame(width: 96, height: 96)
        .padding()
}
#endif
