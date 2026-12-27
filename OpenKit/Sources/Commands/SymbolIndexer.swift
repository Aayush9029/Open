import Foundation

/// Reads the names and search words of the SF Symbols on this Mac.
enum SymbolIndexer {
    static func scan() -> [AppEntry] {
        let resources = URL(filePath: "/System/Library/CoreServices/CoreGlyphs.bundle/Contents/Resources")
        let names = plist(resources.appending(path: "symbol_order.plist")) as? [String] ?? []
        let words = plist(resources.appending(path: "symbol_search.plist")) as? [String: [String]] ?? [:]
        let shown = names.filter { !isVariant($0) }
        // Hundreds of numbers would otherwise fill the first screens.
        let isNumber: (String) -> Bool = { $0.first?.isNumber == true }
        return (shown.filter { !isNumber($0) } + shown.filter(isNumber)).map { name in
            AppEntry(
                id: .init(rawValue: "symbol:\(name)"), name: name, bundleID: nil, url: AppEntry.clipURL, version: nil,
                snippet: .init(kind: .symbol, text: name, keywords: words[name]?.joined(separator: " ") ?? "")
            )
        }
    }

    /// The system picks the variant of a script or direction itself.
    private static func isVariant(_ name: String) -> Bool {
        name.split(separator: ".").last.map { variants.contains(String($0)) } ?? false
    }

    private static let variants: Set<String> = [
        "ar", "bn", "el", "gu", "he", "hi", "ja", "kn", "ko", "ml", "mni", "mr", "my", "or", "pa", "rtl", "ru", "sat", "si",
        "ta", "te", "th", "zh",
    ]

    private static func plist(_ url: URL) -> Any? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
    }
}
