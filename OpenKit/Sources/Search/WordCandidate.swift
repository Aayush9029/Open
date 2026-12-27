import Foundation

/// Matches everything except apps, and only where a word starts with the query. Fuzzy matching
/// hundreds of settings and menu items would bury apps under accidental hits.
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
    /// A command found by a synonym still beats a setting that happens to share the word.
    private static let commandKeywordWeight = 0.8

    private let title: [UInt8]
    private let keywords: [UInt8]
    private let minimumLength: Int
    private let weight: Double
    private var isEmoji = false
    /// Command names start with a verb, so "dark" is as good a start of "Toggle Dark Mode" as "toggle".
    private var isCommand = false

    init(name: String, setting: AppEntry.Setting) {
        title = Self.words(name)
        keywords = Self.words(setting.keywords)
        minimumLength = setting.isPane ? Self.paneMinimumLength : Self.sectionMinimumLength
        weight = setting.isPane ? Self.paneWeight : Self.sectionWeight
    }

    init(name: String, menuItem: AppEntry.MenuItem) {
        title = Self.words(name)
        keywords = Self.words(menuItem.path.joined(separator: " "))
        minimumLength = Self.sectionMinimumLength
        weight = Self.menuItemWeight
    }

    init(name: String, command: Command) {
        title = Self.words(name)
        keywords = Self.words(command.keywords)
        isCommand = true
        minimumLength = Self.paneMinimumLength
        weight = Self.paneWeight
    }

    init(emoji name: String, keywords words: String) {
        isEmoji = true
        title = Self.words(name)
        keywords = Self.words(words)
        minimumLength = 1
        weight = 1
    }

    /// Lowercased words, each preceded by a space, so a word start is a plain byte search.
    static func words(_ text: String) -> [UInt8] {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }
        return words.flatMap { [0x20] + Array($0.utf8) }
    }

    func score(_ needle: [UInt8]) -> Int? {
        let count = needle.count - 1
        guard count >= minimumLength else { return nil }
        if isEmoji { return emojiScore(needle) }
        let run = count * FuzzyMatcher.base + (count - 1) * FuzzyMatcher.consecutive

        if let offset = Self.find(needle, in: title) {
            var score = run - (title.count - needle.count) / 4
            if offset > 0 {
                score += isCommand ? FuzzyMatcher.firstChar + FuzzyMatcher.prefixBonus : FuzzyMatcher.boundary
            } else {
                score += FuzzyMatcher.firstChar
                score += title.count == needle.count ? FuzzyMatcher.exactBonus : FuzzyMatcher.prefixBonus
            }
            return Int(Double(max(score, 1)) * weight)
        }
        guard Self.find(needle, in: keywords) != nil else { return nil }
        return Int(Double(run) * (isCommand ? Self.commandKeywordWeight : Self.keywordWeight))
    }

    /// Whole words come first, so "lol" finds a laughing face before a lollipop. Equal matches keep
    /// the order of the system picker.
    private func emojiScore(_ needle: [UInt8]) -> Int? {
        let word = needle + [0x20]
        if title == needle { return 100 }
        if Self.find(word, in: title + [0x20]) != nil { return 80 }
        if Self.find(word, in: keywords + [0x20]) != nil { return 70 }
        if Self.find(needle, in: title) != nil { return 40 }
        return Self.find(needle, in: keywords) == nil ? nil : 30
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8]) -> Int? {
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
