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
    private static let base = 10
    private static let consecutive = 15
    private static let boundary = 20
    private static let firstChar = 30
    private static let prefixBonus = 40
    private static let exactBonus = 100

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
