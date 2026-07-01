import AppKit
import SwiftUI

@MainActor
final class IconCache {
    static let shared = IconCache()
    private var cache: [String: NSImage] = [:]

    func icon(for url: URL) -> NSImage {
        if let cached = cache[url.path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[url.path] = image
        return image
    }
}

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
