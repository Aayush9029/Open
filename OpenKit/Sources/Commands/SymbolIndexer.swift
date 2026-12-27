import Foundation

/// Reads the names and search words of the SF Symbols on this Mac.
enum SymbolIndexer {
    static func scan() -> [AppEntry] {
        let resources = URL(filePath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
        let names = plist(resources.appending(path: "symbol_order.plist")) as? [String] ?? []
        let words = plist(resources.appending(path: "symbol_search.plist")) as? [String: [String]] ?? [:]
        return names.map { name in
            AppEntry(
                id: .init(rawValue: "symbol:\(name)"), name: name, bundleID: nil, url: AppEntry.clipURL, version: nil,
                snippet: .init(kind: .symbol, text: name, keywords: words[name]?.joined(separator: " ") ?? "")
            )
        }
    }

    private static func plist(_ url: URL) -> Any? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
    }
}
