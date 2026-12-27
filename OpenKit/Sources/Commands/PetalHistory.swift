import Foundation

/// Reads the transcriptions that Petal keeps in the Documents folder.
struct PetalHistory {
    static let app = URL(filePath: "/Applications/Petal.app")
    private static let maximumEntries = 500

    var directory = URL.documentsDirectory.appending(path: "petal/history")

    private struct Day: Decodable {
        let entries: [Entry]
    }

    private struct Entry: Decodable {
        struct Variant: Decodable {
            let mode: String
            let transcriptRelativePath: String?
        }

        let id: String
        let timestamp: Timestamp
        let variants: [Variant]?
        let transcriptRelativePath: String?
        let transcript: String?

        var path: String? {
            let variants = variants ?? []
            let preferred = ["smart", "verbatim", "original"].lazy.compactMap { mode in variants.first { $0.mode == mode } }.first
            return (preferred ?? variants.first)?.transcriptRelativePath ?? transcriptRelativePath
        }
    }

    /// Petal has written dates as text, and as seconds since 1970 or 2001.
    private struct Timestamp: Decodable {
        let date: Date

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let number = try? container.decode(Double.self) {
                date = number > 1_000_000_000_000 ? Date(timeIntervalSince1970: number / 1000)
                    : number < 1_000_000_000 ? Date(timeIntervalSinceReferenceDate: number)
                    : Date(timeIntervalSince1970: number)
                return
            }
            let text = try container.decode(String.self)
            date = (try? Date(text, strategy: .iso8601))
                ?? (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))) ?? .distantPast
        }
    }

    func latest() -> String? { transcripts().first { _ in true }?.text }

    func entries() -> [AppEntry] {
        transcripts().prefix(Self.maximumEntries).map { item in
            let title = item.text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            return AppEntry(
                id: .init(rawValue: "transcript:\(item.id)"), name: String(title.prefix(200)), bundleID: nil,
                url: Self.app, version: nil,
                snippet: .init(
                    kind: .clipboard, text: item.text,
                    sourceName: "Petal", sourceURL: Self.app,
                    note: item.date.formatted(.relative(presentation: .named))
                )
            )
        }
    }

    /// Newest first, reading each file only when it is reached.
    private func transcripts() -> some Sequence<(id: String, date: Date, text: String)> {
        let file = directory.appending(path: "history.json")
        let days = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Day].self, from: $0) } ?? []
        return days.flatMap(\.entries)
            .sorted { $0.timestamp.date > $1.timestamp.date }
            .lazy
            .compactMap { entry in
                guard let text = text(of: entry)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
                return (entry.id, entry.timestamp.date, text)
            }
    }

    private func text(of entry: Entry) -> String? {
        if let path = entry.path {
            let file = directory.appending(path: path).standardizedFileURL
            if file.path.hasPrefix(directory.standardizedFileURL.path + "/"), let text = try? String(contentsOf: file, encoding: .utf8) {
                return text
            }
        }
        return entry.transcript
    }
}
