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
    fileprivate static let base = 10
    fileprivate static let consecutive = 15
    fileprivate static let boundary = 20
    fileprivate static let firstChar = 30
    fileprivate static let prefixBonus = 40
    fileprivate static let exactBonus = 100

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

    init(_ raw: String) {
        self.raw = raw
        let trimmed = raw.trimmingCharacters(in: .whitespaces).lowercased()
        isEmpty = trimmed.isEmpty
        ascii = trimmed.asciiBytes
    }
}

/// A candidate with its lowercase form and word boundaries precomputed. Scores are identical to
/// `FuzzyMatcher.match`, which stays the fallback for non-ASCII text.
struct FuzzyCandidate {
    private let text: String
    private let ascii: [UInt8]?
    private let positionBonus: [Int]

    init(_ text: String) {
        self.text = text
        guard let original = text.asciiBytes else {
            ascii = nil
            positionBonus = []
            return
        }
        ascii = original.map { Self.isUppercase($0) ? $0 | 0x20 : $0 }
        positionBonus = original.indices.map { index in
            guard index > 0 else { return FuzzyMatcher.firstChar }
            let previous = original[index - 1]
            let isBoundary = " -_./".utf8.contains(previous)
                || (Self.isUppercase(original[index]) && !Self.isUppercase(previous))
            return isBoundary ? FuzzyMatcher.boundary : 0
        }
    }

    func score(_ query: FuzzyQuery) -> Int? {
        guard !query.isEmpty else { return 0 }
        guard let ascii, let needle = query.ascii else {
            return FuzzyMatcher.match(query: query.raw, in: text)?.score
        }
        guard needle.count <= ascii.count else { return nil }

        var matched = 0
        var score = 0
        var previousMatch = -2
        for index in ascii.indices where ascii[index] == needle[matched] {
            score += FuzzyMatcher.base + positionBonus[index]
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

    private static func isUppercase(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }
}

private extension String {
    /// `nil` for non-ASCII text, and for carriage returns because `\r\n` is a single `Character`.
    var asciiBytes: [UInt8]? {
        let bytes = Array(utf8)
        return bytes.allSatisfy { $0 < 0x80 && $0 != 0x0D } ? bytes : nil
    }
}
