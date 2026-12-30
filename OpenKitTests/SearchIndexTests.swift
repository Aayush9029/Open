import Foundation
import Testing
@testable import OpenKit

@Suite struct SearchIndexTests {
    /// The precomputed scorer must never drift from the reference matcher.
    @Test func candidateScoresMatchTheReferenceMatcher() {
        let names = ["Safari", "Google Chrome", "VisualCode", "iTerm", "a_b-c.d/e", "Café Été", "ÉCLAIR", "Straße", "日本語 App", "e\u{301}dit", "K", "X", "", "A\r\nB"]
        let queries = ["", " ", "s", "SAF", " gc ", "vc", "é", "E\u{301}", "ss", "本", "a b", "abcde", "\u{212A}", "x", "safari", "b"]
        for name in names {
            let candidate = FuzzyCandidate(name)
            for query in queries {
                #expect(candidate.score(FuzzyQuery(query)) == FuzzyMatcher.match(query: query, in: name)?.score, "\(query) in \(name)")
            }
        }
    }

    @Test func emojiPrefixesPreserveWordScoresAndTieOrder() {
        let entries = ["Red heart", "Heart", "Red hearts", "Café", "旗 日本", "A b", "Fire", "Red"].enumerated().map { i, name in
            AppEntry(
                id: .init(rawValue: "emoji:\(i)"), name: name, bundleID: nil, url: URL(string: "emoji:")!, version: nil,
                snippet: .init(kind: .emoji, text: String(i), keywords: i == 0 ? "love red red" : "fire")
            )
        }
        var cache = SearchCache()
        for query in ["r", "re", "red", "red h", "red heart", "red", "HEART", "fire", "a b", "cafe", "日", "本", "love", "?!"] {
            let results = cache.results(query: query, baseVersion: 0, menuVersion: 1, sharedVersion: 0, now: .distantPast) {
                .init(apps: [], commands: [], settings: [], menuItems: entries, aliases: [:], hidden: [], stats: [:])
            }
            let needle = WordQuery(query)
            let expected = entries.compactMap { entry -> (AppEntry.ID, Int)? in
                let candidate = WordCandidate(emoji: entry.name, keywords: entry.snippet?.keywords ?? "")
                return candidate.score(needle).map { (entry.id, $0) }
            }.sorted { $0.1 > $1.1 }
            #expect(results.map(\.id) == expected.map(\.0))
        }
    }
}
