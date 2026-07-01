import OpenKit
import SwiftUI

struct SearchHighlightText: View {
    let text: String
    let query: String

    var body: some View {
        Text(highlighted)
    }

    /// Bolds matched characters via presentation intent so they inherit the caller's font
    /// instead of pinning a hardcoded one.
    private var highlighted: AttributedString {
        var result = AttributedString(text)
        guard !query.isEmpty, let match = FuzzyMatcher.match(query: query, in: text) else {
            return result
        }
        for index in match.matchedIndices {
            let start = result.index(result.startIndex, offsetByCharacters: index)
            let end = result.index(start, offsetByCharacters: 1)
            result[start..<end].inlinePresentationIntent = .stronglyEmphasized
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
