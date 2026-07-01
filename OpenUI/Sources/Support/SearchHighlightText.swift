import OpenKit
import SwiftUI

struct SearchHighlightText: View {
    let text: String
    let query: String

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        guard !query.isEmpty, let match = FuzzyMatcher.match(query: query, in: text) else {
            return AttributedString(text)
        }
        let matched = Set(match.matchedIndices)
        var result = AttributedString()
        for (index, character) in text.enumerated() {
            var piece = AttributedString(String(character))
            if matched.contains(index) {
                piece.font = .body.weight(.bold)
            }
            result += piece
        }
        return result
    }
}

#if DEBUG
#Preview("Highlight") {
    VStack(alignment: .leading, spacing: 8) {
        SearchHighlightText(text: "Google Chrome", query: "gc")
        SearchHighlightText(text: "Visual Studio Code", query: "vsc")
        SearchHighlightText(text: "Safari", query: "")
    }
    .font(.title3)
    .padding()
}
#endif
