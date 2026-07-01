import CustomDump
import Testing
@testable import OpenKit

@Suite struct FuzzyMatcherTests {
    // Rank a set of candidate names by fuzzy score, dropping non-matches.
    private func ranked(_ query: String, _ candidates: [String]) -> [String] {
        candidates
            .compactMap { name in FuzzyMatcher.match(query: query, in: name).map { (name, $0.score) } }
            .sorted { $0.1 > $1.1 }
            .map(\.0)
    }

    @Test func matchesSubsequence() {
        #expect(FuzzyMatcher.match(query: "gc", in: "Google Chrome") != nil)
    }

    @Test func rejectsWhenNotASubsequence() {
        #expect(FuzzyMatcher.match(query: "zzz", in: "Google Chrome") == nil)
    }

    @Test func requiresCharactersInOrder() {
        // "ba" is not a subsequence of "Ab" (a comes before b)
        #expect(FuzzyMatcher.match(query: "ba", in: "Ab") == nil)
        #expect(FuzzyMatcher.match(query: "ab", in: "Ab") != nil)
    }

    @Test func isCaseInsensitive() {
        #expect(FuzzyMatcher.match(query: "SAFARI", in: "safari") != nil)
        #expect(FuzzyMatcher.match(query: "safari", in: "SAFARI") != nil)
    }

    @Test func trimsWhitespaceInQuery() {
        let trimmed = FuzzyMatcher.match(query: "  saf ", in: "Safari")
        let plain = FuzzyMatcher.match(query: "saf", in: "Safari")
        #expect(trimmed?.score == plain?.score)
    }

    @Test func emptyQueryMatchesEverythingWithNoHighlights() {
        let match = FuzzyMatcher.match(query: "", in: "Anything")
        #expect(match?.score == 0)
        expectNoDifference(match?.matchedIndices, [])
    }

    @Test func reportsMatchedIndicesForHighlighting() throws {
        let match = try #require(FuzzyMatcher.match(query: "sf", in: "Safari"))
        expectNoDifference(match.matchedIndices, [0, 2])
    }

    @Test func reportsContiguousIndicesForPrefix() throws {
        let match = try #require(FuzzyMatcher.match(query: "saf", in: "Safari"))
        expectNoDifference(match.matchedIndices, [0, 1, 2])
    }

    @Test func exactMatchOutscoresPrefixMatch() throws {
        let exact = try #require(FuzzyMatcher.match(query: "safari", in: "Safari"))
        let prefix = try #require(FuzzyMatcher.match(query: "saf", in: "Safari"))
        #expect(exact.score > prefix.score)
    }

    @Test func prefixOutscoresInteriorMatch() throws {
        let prefix = try #require(FuzzyMatcher.match(query: "term", in: "Terminal"))
        let interior = try #require(FuzzyMatcher.match(query: "term", in: "iTerm"))
        #expect(prefix.score > interior.score)
    }

    @Test func wordBoundaryOutscoresMidWord() throws {
        // "gc": G at start + C after a space, vs g and c both mid-word.
        let boundary = try #require(FuzzyMatcher.match(query: "gc", in: "Google Chrome"))
        let midWord = try #require(FuzzyMatcher.match(query: "gc", in: "Logic Pro"))
        #expect(boundary.score > midWord.score)
    }

    @Test(arguments: [
        "Visual-Studio",
        "Visual_Studio",
        "Visual.Studio",
        "Visual/Studio",
        "Visual Studio",
    ])
    func separatorsCountAsBoundaries(_ name: String) throws {
        // "vs": v at start, s right after the separator — should beat a scattered match.
        let separated = try #require(FuzzyMatcher.match(query: "vs", in: name))
        let scattered = try #require(FuzzyMatcher.match(query: "vs", in: "Adventures"))
        #expect(separated.score > scattered.score)
    }

    @Test func camelCaseCountsAsBoundary() throws {
        let camel = try #require(FuzzyMatcher.match(query: "vc", in: "VisualCode"))
        let flat = try #require(FuzzyMatcher.match(query: "vc", in: "Vivacious"))
        #expect(camel.score > flat.score)
    }

    @Test func consecutiveRunBeatsGaps() throws {
        let run = try #require(FuzzyMatcher.match(query: "app", in: "Apple"))
        let gappy = try #require(FuzzyMatcher.match(query: "app", in: "A Pretty Place"))
        #expect(run.score > gappy.score)
    }

    @Test func ranksRealisticAppSetByQuality() {
        expectNoDifference(
            ranked("term", ["iTerm", "Terminal", "Grammarly"]),
            ["Terminal", "iTerm"]
        )
    }

    @Test func filtersOutNonMatchesWhileRanking() {
        expectNoDifference(
            ranked("gc", ["Grand Theft Auto", "Google Chrome", "Discord"]),
            ["Google Chrome"]
        )
    }
}
