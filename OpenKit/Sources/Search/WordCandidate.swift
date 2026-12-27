import Foundation

struct WordQuery {
    let bytes: [UInt8]
    let charMask: UInt64

    init(_ text: String) {
        let bytes = WordCandidate.words(text)
        self.bytes = bytes
        self.charMask = WordCandidate.mask(bytes)
    }
}

/// Matches everything except apps, and only where a word starts with the query. Fuzzy matching
/// hundreds of settings and menu items would bury apps under accidental hits.
struct WordCandidate {
    static let paneMinimumLength = 2
    /// Two letters match dozens of obscure settings, which would push apps down.
    static let sectionMinimumLength = 3
    /// An app wins against a pane that matches equally well.
    static let paneWeight = 0.95
    /// Low enough that a setting starting with the query stays below an app with a matching word.
    static let sectionWeight = 0.5
    /// Above settings, because the menu belongs to the app in use.
    static let menuItemWeight = 0.8
    static let keywordWeight = 0.5
    /// A command found by a synonym still beats a setting that happens to share the word.
    static let commandKeywordWeight = 0.8

    private let title: [UInt8]
    private let keywords: [UInt8]
    private let charMask: UInt64
    private let minimumLength: Int
    private let weight: Double
    private var isEmoji = false
    /// Command names start with a verb, so "dark" is as good a start of "Toggle Dark Mode" as "toggle".
    private var isCommand = false

    init(name: String, setting: AppEntry.Setting) {
        let title = Self.words(name)
        let keywords = Self.words(setting.keywords)
        self.title = title
        self.keywords = keywords
        self.charMask = Self.mask(title) | Self.mask(keywords)
        minimumLength = setting.isPane ? Self.paneMinimumLength : Self.sectionMinimumLength
        weight = setting.isPane ? Self.paneWeight : Self.sectionWeight
    }

    init(name: String, menuItem: AppEntry.MenuItem) {
        let title = Self.words(name)
        let keywords = Self.words(menuItem.path.joined(separator: " "))
        self.title = title
        self.keywords = keywords
        self.charMask = Self.mask(title) | Self.mask(keywords)
        minimumLength = Self.sectionMinimumLength
        weight = Self.menuItemWeight
    }

    init(name: String, command: Command) {
        let title = Self.words(name)
        let keywords = Self.words(command.keywords)
        self.title = title
        self.keywords = keywords
        self.charMask = Self.mask(title) | Self.mask(keywords)
        isCommand = true
        minimumLength = Self.paneMinimumLength
        weight = Self.paneWeight
    }

    init(emoji name: String, keywords words: String) {
        isEmoji = true
        var t = Self.words(name)
        if !t.isEmpty { t.append(0x20) }
        var k = Self.words(words)
        if !k.isEmpty { k.append(0x20) }
        title = t
        keywords = k
        charMask = Self.mask(t) | Self.mask(k)
        minimumLength = 1
        weight = 1
    }

    /// Lowercased words, each preceded by a space, so a word start is a plain byte search.
    static func words(_ text: String) -> [UInt8] {
        var asciiResult: [UInt8]?
        text.utf8.withContiguousStorageIfAvailable { src in
            let n = src.count
            guard let base = src.baseAddress else {
                asciiResult = []
                return
            }
            var orAll: UInt8 = 0
            for i in 0..<n { orAll |= base[i] }
            guard orAll < 0x80 else { return }
            var out: [UInt8] = []
            out.reserveCapacity(n + 1)
            var inWord = false
            for i in 0..<n {
                let raw = base[i]
                let isUpper = (raw &- 0x41) < 26
                let isLower = (raw &- 0x61) < 26
                let isDigit = (raw &- 0x30) < 10
                if isUpper || isLower || isDigit {
                    if !inWord {
                        out.append(0x20)
                        inWord = true
                    }
                    out.append(isUpper ? (raw | 0x20) : raw)
                } else {
                    inWord = false
                }
            }
            asciiResult = out
        }
        if let asciiResult { return asciiResult }
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let words = folded.split { !$0.isLetter && !$0.isNumber }
        return words.flatMap { [0x20] + Array($0.utf8) }
    }

    static func mask(_ bytes: [UInt8]) -> UInt64 {
        var m: UInt64 = 0
        for b in bytes { m |= 1 &<< UInt64(b & 63) }
        return m
    }

    func score(_ query: WordQuery) -> Int? {
        let needle = query.bytes
        let count = needle.count - 1
        guard count >= minimumLength, (charMask & query.charMask) == query.charMask else { return nil }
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
        let needleCount = needle.count
        if let titleOffset = Self.find(needle, in: title) {
            if title.count == needleCount + 1 { return 100 }
            if Self.hasWholeWord(needle, in: title, firstOffset: titleOffset) { return 80 }
            if let kwOffset = Self.find(needle, in: keywords),
               Self.hasWholeWord(needle, in: keywords, firstOffset: kwOffset) { return 70 }
            return 40
        }
        if let kwOffset = Self.find(needle, in: keywords) {
            return Self.hasWholeWord(needle, in: keywords, firstOffset: kwOffset) ? 70 : 30
        }
        return nil
    }

    private static func hasWholeWord(_ needle: [UInt8], in padded: [UInt8], firstOffset: Int) -> Bool {
        let needleCount = needle.count
        if padded[firstOffset + needleCount] == 0x20 { return true }
        var start = firstOffset + 1
        let limit = padded.count - needleCount - 1
        while start <= limit {
            guard let rel = find(needle, in: padded, from: start) else { return false }
            let pos = start + rel
            if padded[pos + needleCount] == 0x20 { return true }
            start = pos + 1
        }
        return false
    }

    static func scoreFlat(
        base: UnsafeRawPointer,
        titleOffset: Int,
        titleLen: Int,
        kwOffset: Int,
        kwLen: Int,
        isCommand: Bool,
        isEmoji: Bool,
        weight: Double,
        needle: UnsafeRawPointer,
        needleLen: Int
    ) -> Int? {
        if isEmoji {
            let titlePtr = base.advanced(by: titleOffset)
            if titleLen >= needleLen, let match = memmem(titlePtr, titleLen, needle, needleLen) {
                if titleLen == needleLen + 1 { return 100 }
                let offset = UnsafeRawPointer(match) - titlePtr
                if hasWholeWordRaw(needle: needle, needleLen: needleLen, padded: titlePtr, paddedLen: titleLen, firstOffset: offset) {
                    return 80
                }
                let kwPtr = base.advanced(by: kwOffset)
                if kwLen >= needleLen, let kwMatch = memmem(kwPtr, kwLen, needle, needleLen) {
                    let kwOff = UnsafeRawPointer(kwMatch) - kwPtr
                    if hasWholeWordRaw(needle: needle, needleLen: needleLen, padded: kwPtr, paddedLen: kwLen, firstOffset: kwOff) {
                        return 70
                    }
                }
                return 40
            }
            let kwPtr = base.advanced(by: kwOffset)
            if kwLen >= needleLen, let kwMatch = memmem(kwPtr, kwLen, needle, needleLen) {
                let kwOff = UnsafeRawPointer(kwMatch) - kwPtr
                return hasWholeWordRaw(needle: needle, needleLen: needleLen, padded: kwPtr, paddedLen: kwLen, firstOffset: kwOff) ? 70 : 30
            }
            return nil
        }

        let count = needleLen - 1
        let run = count * FuzzyMatcher.base + (count - 1) * FuzzyMatcher.consecutive
        let titlePtr = base.advanced(by: titleOffset)
        if titleLen >= needleLen, let match = memmem(titlePtr, titleLen, needle, needleLen) {
            let offset = UnsafeRawPointer(match) - titlePtr
            var score = run - (titleLen - needleLen) / 4
            if offset > 0 {
                score += isCommand ? FuzzyMatcher.firstChar + FuzzyMatcher.prefixBonus : FuzzyMatcher.boundary
            } else {
                score += FuzzyMatcher.firstChar
                score += titleLen == needleLen ? FuzzyMatcher.exactBonus : FuzzyMatcher.prefixBonus
            }
            return Int(Double(max(score, 1)) * weight)
        }
        let kwPtr = base.advanced(by: kwOffset)
        guard kwLen >= needleLen, memmem(kwPtr, kwLen, needle, needleLen) != nil else { return nil }
        return Int(Double(run) * (isCommand ? Self.commandKeywordWeight : Self.keywordWeight))
    }

    private static func hasWholeWordRaw(
        needle: UnsafeRawPointer,
        needleLen: Int,
        padded: UnsafeRawPointer,
        paddedLen: Int,
        firstOffset: Int
    ) -> Bool {
        let bytes = padded.assumingMemoryBound(to: UInt8.self)
        if bytes[firstOffset + needleLen] == 0x20 { return true }
        var start = firstOffset + 1
        let limit = paddedLen - needleLen - 1
        while start <= limit {
            guard let match = memmem(padded.advanced(by: start), paddedLen - start, needle, needleLen) else { return false }
            let pos = UnsafeRawPointer(match) - padded
            if bytes[pos + needleLen] == 0x20 { return true }
            start = pos + 1
        }
        return false
    }

    static func find(_ needle: [UInt8], in haystack: [UInt8], from offset: Int = 0) -> Int? {
        let remaining = haystack.count - offset
        guard !needle.isEmpty, needle.count <= remaining else { return nil }
        return haystack.withUnsafeBytes { haystack in
            needle.withUnsafeBytes { needle in
                guard let start = haystack.baseAddress?.advanced(by: offset), let pattern = needle.baseAddress,
                      let match = memmem(start, remaining, pattern, needle.count) else { return nil }
                return UnsafeRawPointer(match) - start
            }
        }
    }
}
