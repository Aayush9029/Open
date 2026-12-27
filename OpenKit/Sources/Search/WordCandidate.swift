import Foundation

/// Matches settings and menu items only where a word starts with the query. Fuzzy matching hundreds
/// of them would bury apps under accidental hits.
struct WordCandidate {
    private static let paneMinimumLength = 2
    /// Two letters match dozens of obscure settings, which would push apps down.
    private static let sectionMinimumLength = 3
    /// An app wins against a pane that matches equally well.
    private static let paneWeight = 0.95
    private static let sectionWeight = 0.7
    /// Above settings, because the menu belongs to the app in use.
    private static let menuItemWeight = 0.8
    private static let keywordWeight = 0.5

    private let title: [UInt8]
    private let keywords: [UInt8]
    private let isPane: Bool
    private let weight: Double

    init(name: String, setting: AppEntry.Setting) {
        title = Self.words(name)
        keywords = Self.words(setting.keywords)
        isPane = setting.isPane
        weight = isPane ? Self.paneWeight : Self.sectionWeight
    }

    init(name: String, menuItem: AppEntry.MenuItem) {
        title = Self.words(name)
        keywords = Self.words(menuItem.path.joined(separator: " "))
        isPane = false
        weight = Self.menuItemWeight
    }

    /// Lowercased words, each preceded by a space, so a word start is a plain byte search.
    static func words(_ text: String) -> [UInt8] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }
        return words.flatMap { [0x20] + Array($0.utf8) }
    }

    func score(_ needle: [UInt8]) -> Int? {
        let count = needle.count - 1
        guard count >= (isPane ? Self.paneMinimumLength : Self.sectionMinimumLength) else { return nil }
        let run = count * FuzzyMatcher.base + (count - 1) * FuzzyMatcher.consecutive

        if let offset = Self.find(needle, in: title) {
            var score = run - (title.count - needle.count) / 4
            if offset > 0 {
                score += FuzzyMatcher.boundary
            } else {
                score += FuzzyMatcher.firstChar
                score += title.count == needle.count ? FuzzyMatcher.exactBonus : FuzzyMatcher.prefixBonus
            }
            return Int(Double(max(score, 1)) * weight)
        }
        guard Self.find(needle, in: keywords) != nil else { return nil }
        return Int(Double(run) * Self.keywordWeight)
    }

    private static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
        guard needle.count <= haystack.count else { return nil }
        return haystack.withUnsafeBytes { haystack in
            needle.withUnsafeBytes { needle in
                guard let start = haystack.baseAddress, let pattern = needle.baseAddress,
                      let match = memmem(start, haystack.count, pattern, needle.count) else { return nil }
                return UnsafeRawPointer(match) - start
            }
        }
    }
}
