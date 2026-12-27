import Foundation
import Testing
@testable import OpenKit

@Suite struct SearchIndexTests {
    /// The precomputed scorer must never drift from the reference matcher used for highlighting.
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
}
