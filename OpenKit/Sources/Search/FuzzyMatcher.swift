import Foundation

public struct FuzzyMatch: Equatable, Sendable {
    public let score: Int
    public let matchedIndices: [Int]

    public init(score: Int, matchedIndices: [Int]) {
        self.score = score
        self.matchedIndices = matchedIndices
    }
}

/// Subsequence fuzzy matcher (Raycast/Alfred-style). Every query character must appear
/// in order within the candidate; the score rewards matches at word boundaries,
/// consecutive runs, and prefixes so the ranking feels intentional.
public enum FuzzyMatcher {
    static let base = 10
    static let consecutive = 15
    static let boundary = 20
    static let firstChar = 30
    static let prefixBonus = 40
    static let exactBonus = 100

    public static func match(query rawQuery: String, in candidate: String) -> FuzzyMatch? {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return FuzzyMatch(score: 0, matchedIndices: []) }

        let candidateChars = Array(candidate)
        let lowerCandidate = candidateChars.map(lowercased)
        let lowerQuery = Array(query.lowercased())

        var queryIndex = 0
        var matchedIndices: [Int] = []
        var score = 0
        var previousMatch = -2

        for (index, character) in lowerCandidate.enumerated() {
            guard queryIndex < lowerQuery.count else { break }
            guard character == lowerQuery[queryIndex] else { continue }

            score += base
            if index == previousMatch + 1 { score += consecutive }
            if index == 0 {
                score += firstChar
            } else if isBoundary(at: index, in: candidateChars) {
                score += boundary
            }

            matchedIndices.append(index)
            previousMatch = index
            queryIndex += 1
        }

        guard queryIndex == lowerQuery.count else { return nil }

        score -= max(0, candidateChars.count - matchedIndices.count) / 4

        let lowerFull = candidate.lowercased()
        let lowerQueryString = query.lowercased()
        if lowerFull == lowerQueryString {
            score += exactBonus
        } else if lowerFull.hasPrefix(lowerQueryString) {
            score += prefixBonus
        }

        return FuzzyMatch(score: score, matchedIndices: matchedIndices)
    }

    private static func isBoundary(at index: Int, in characters: [Character]) -> Bool {
        let previous = characters[index - 1]
        if previous == " " || previous == "-" || previous == "_" || previous == "." || previous == "/" {
            return true
        }
        let current = characters[index]
        return current.isUppercase && !previous.isUppercase
    }

    private static func lowercased(_ character: Character) -> Character {
        character.lowercased().first ?? character
    }
}

/// A query normalized once and reused against every candidate.
struct FuzzyQuery {
    let raw: String
    let isEmpty: Bool
    /// Lowercased bytes, or `nil` when the query needs full Unicode matching.
    let ascii: [UInt8]?
    let charMask: UInt64

    init(_ raw: String) {
        self.raw = raw
        var fastASCII: [UInt8]?
        var fastMask: UInt64 = 0
        raw.utf8.withContiguousStorageIfAvailable { src in
            guard let base = src.baseAddress else {
                fastASCII = []
                return
            }
            let n = src.count
            var orAll: UInt8 = 0
            for i in 0..<n {
                let b = base[i]
                if b == 0x0D { return }
                orAll |= b
            }
            guard orAll < 0x80 else { return }
            var lo = 0
            var hi = n
            while lo < hi, base[lo] == 0x20 || base[lo] == 0x09 { lo += 1 }
            while hi > lo, base[hi - 1] == 0x20 || base[hi - 1] == 0x09 { hi -= 1 }
            let count = hi - lo
            var mask: UInt64 = 0
            let out = [UInt8](unsafeUninitializedCapacity: count) { dest, initCount in
                if count > 0, let d = dest.baseAddress {
                    for i in 0..<count {
                        let r = base[lo + i]
                        let b = (r &- 0x41) < 26 ? (r | 0x20) : r
                        d[i] = b
                        mask |= 1 &<< UInt64(b & 63)
                    }
                }
                initCount = count
            }
            fastASCII = out
            fastMask = mask
        }
        if let fastASCII {
            isEmpty = fastASCII.isEmpty
            ascii = fastASCII
            charMask = fastMask
        } else {
            let trimmed = raw.trimmingCharacters(in: .whitespaces).lowercased()
            isEmpty = trimmed.isEmpty
            let bytes = trimmed.asciiBytes
            ascii = bytes
            if let bytes {
                var m: UInt64 = 0
                for b in bytes { m |= 1 &<< UInt64(b & 63) }
                charMask = m
            } else {
                charMask = 0
            }
        }
    }
}

/// A candidate with its lowercase form and word boundaries precomputed. Scores are identical to
/// `FuzzyMatcher.match`, which stays the fallback for non-ASCII text.
struct FuzzyCandidate {
    let text: String
    let ascii: [UInt8]?
    let positionBonus: [UInt8]
    let charMask: UInt64

    init(_ text: String) {
        self.text = text
        guard let original = text.asciiBytes else {
            ascii = nil
            positionBonus = []
            charMask = UInt64.max
            return
        }
        var lower: [UInt8] = []
        lower.reserveCapacity(original.count)
        var bonus: [UInt8] = []
        bonus.reserveCapacity(original.count)
        var mask: UInt64 = 0
        for index in original.indices {
            let raw = original[index]
            let isUpper = Self.isUppercase(raw)
            let b = isUpper ? (raw | 0x20) : raw
            lower.append(b)
            mask |= 1 &<< UInt64(b & 63)
            if index == 0 {
                bonus.append(UInt8(FuzzyMatcher.firstChar))
            } else {
                let previous = original[index - 1]
                let isBoundary = previous == 0x20 || previous == 0x2D || previous == 0x5F || previous == 0x2E || previous == 0x2F
                    || (isUpper && !Self.isUppercase(previous))
                bonus.append(isBoundary ? UInt8(FuzzyMatcher.boundary) : 0)
            }
        }
        ascii = lower
        positionBonus = bonus
        charMask = mask
    }

    func score(_ query: FuzzyQuery) -> Int? {
        guard !query.isEmpty else { return 0 }
        guard let ascii, let needle = query.ascii else {
            return FuzzyMatcher.match(query: query.raw, in: text)?.score
        }
        guard needle.count <= ascii.count, (charMask & query.charMask) == query.charMask else { return nil }

        var matched = 0
        var score = 0
        var previousMatch = -2
        for index in ascii.indices where ascii[index] == needle[matched] {
            score += FuzzyMatcher.base + Int(positionBonus[index])
            if index == previousMatch + 1 { score += FuzzyMatcher.consecutive }
            previousMatch = index
            matched += 1
            if matched == needle.count { break }
        }
        guard matched == needle.count else { return nil }

        score -= (ascii.count - matched) / 4
        if ascii.starts(with: needle) {
            score += ascii.count == needle.count ? FuzzyMatcher.exactBonus : FuzzyMatcher.prefixBonus
        }
        return score
    }

    static func scoreASCII(
        bytes: UnsafePointer<UInt8>,
        bonus: UnsafePointer<UInt8>,
        count: Int,
        needle: UnsafePointer<UInt8>,
        needleCount: Int
    ) -> Int? {
        guard needleCount <= count else { return nil }
        var matched = 0
        var score = 0
        var previousMatch = -2
        var target = needle[0]
        var index = 0
        while index < count {
            if bytes[index] == target {
                score += FuzzyMatcher.base + Int(bonus[index])
                if index == previousMatch + 1 { score += FuzzyMatcher.consecutive }
                previousMatch = index
                matched += 1
                if matched == needleCount { break }
                target = needle[matched]
            }
            index += 1
        }
        guard matched == needleCount else { return nil }

        score -= (count - matched) / 4
        var isPrefix = true
        var i = 0
        while i < needleCount {
            if bytes[i] != needle[i] {
                isPrefix = false
                break
            }
            i += 1
        }
        if isPrefix {
            score += count == needleCount ? FuzzyMatcher.exactBonus : FuzzyMatcher.prefixBonus
        }
        return score
    }

    private static func isUppercase(_ byte: UInt8) -> Bool {
        (byte &- 0x41) < 26
    }
}

private extension String {
    /// `nil` for non-ASCII text, and for carriage returns because `\r\n` is a single `Character`.
    var asciiBytes: [UInt8]? {
        var result: [UInt8]?
        utf8.withContiguousStorageIfAvailable { src in
            guard let base = src.baseAddress else {
                result = []
                return
            }
            let n = src.count
            var orAll: UInt8 = 0
            for i in 0..<n {
                let b = base[i]
                if b == 0x0D { return }
                orAll |= b
            }
            guard orAll < 0x80 else { return }
            result = Array(src)
        }
        if let result { return result }
        let bytes = Array(utf8)
        return bytes.allSatisfy { $0 < 0x80 && $0 != 0x0D } ? bytes : nil
    }
}
