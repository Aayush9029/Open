import Foundation

/// Solves what is typed in the search field, such as `12*(3+4)` or `15% of 80`.
enum Calculator {
    /// `nil` for anything that isn't a complete calculation, so plain numbers and words stay a search.
    static func entry(for query: String) -> AppEntry? {
        guard let first = query.first(where: { $0 != " " }), first.isNumber || "(-.√".contains(first), let value = evaluate(query) else { return nil }
        let result = value.formatted(.number.grouping(.never).precision(.significantDigits(1...12)).locale(Locale(identifier: "en_US")))
        return .item(id: "calculator", name: result, ScopeItem(
            action: .copy(result), iconURL: URL(filePath: "/System/Applications/Calculator.app"),
            detail: "\(query.trimmingCharacters(in: .whitespaces)) ="
        ))
    }

    static func evaluate(_ text: String) -> Double? {
        var parser = Parser(text.lowercased().replacing("% of", with: "%*").replacing(" ", with: ""))
        guard let value = parser.sum(), parser.isAtEnd, parser.hasOperator, value.isFinite else { return nil }
        return value
    }

    private struct Parser {
        private let characters: [Character]
        private var position = 0
        private var depth = 0
        private(set) var hasOperator = false

        init(_ text: String) { characters = Array(text) }

        var isAtEnd: Bool { position == characters.count }

        private mutating func take(_ options: String) -> Character? {
            guard position < characters.count, options.contains(characters[position]) else { return nil }
            defer { position += 1 }
            return characters[position]
        }

        mutating func sum() -> Double? {
            guard var value = product() else { return nil }
            while let sign = take("+-−") {
                guard let next = product() else { return nil }
                hasOperator = true
                value += sign == "+" ? next : -next
            }
            return value
        }

        private mutating func product() -> Double? {
            guard var value = signed() else { return nil }
            while let sign = take("*×x/÷") {
                guard let next = signed() else { return nil }
                hasOperator = true
                value = "/÷".contains(sign) ? value / next : value * next
            }
            return value
        }

        private mutating func signed() -> Double? {
            // Each level of nesting uses the stack, so a long run of signs or brackets must end.
            depth += 1
            defer { depth -= 1 }
            guard depth < 100 else { return nil }
            if take("-−") != nil { return signed().map { -$0 } }
            guard let base = percent() else { return nil }
            guard take("^") != nil else { return base }
            hasOperator = true
            return signed().map { pow(base, $0) }
        }

        private mutating func percent() -> Double? {
            guard var value = primary() else { return nil }
            while take("%") != nil {
                hasOperator = true
                value /= 100
            }
            return value
        }

        private mutating func primary() -> Double? {
            if take("√") != nil {
                hasOperator = true
                return primary().map { $0.squareRoot() }
            }
            if take("(") != nil {
                guard let value = sum(), take(")") != nil else { return nil }
                return value
            }
            let start = position
            while take("0123456789.,") != nil {}
            return Double(String(characters[start..<position]).replacing(",", with: ""))
        }
    }
}
