import CryptoKit
import Foundation
import SQLite3

/// The text copied in the last week, in a private SQLite file. Opening the list reads all of it at
/// once and searches it in memory, so no keystroke waits for the disk.
public actor ClipboardStore {
    static let shared = ClipboardStore(url: .openSupportDirectory.appending(component: "clipboard.sqlite"))

    static let lifetime: TimeInterval = 7 * 24 * 60 * 60
    static let maximumLength = 1_000_000
    /// Enough to recognize and find a text. The rest is read only when it is pasted.
    static let previewLength = 4000
    private static let maximumRows = 20_000
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private let url: URL
    private var connection: OpaquePointer?

    public init(url: URL) { self.url = url }

    isolated deinit { sqlite3_close_v2(connection) }

    public func add(_ text: String, sourceName: String?, sourceURL: URL?, at now: Date) {
        guard text.utf8.count <= Self.maximumLength, text.contains(where: { !$0.isWhitespace }) else { return }
        // Copying the same text again moves it to the top and restarts its week.
        run(
            """
            INSERT INTO clips (hash, text, copied, source, path) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT (hash) DO UPDATE SET copied = excluded.copied, source = excluded.source, path = excluded.path
            """
        ) { statement in
            let hash = Array(SHA256.hash(data: Data(text.utf8)))
            sqlite3_bind_blob(statement, 1, hash, Int32(hash.count), Self.transient)
            Self.bind(text, to: 2, in: statement)
            sqlite3_bind_double(statement, 3, now.timeIntervalSince1970)
            Self.bind(sourceName, to: 4, in: statement)
            Self.bind(sourceURL?.path, to: 5, in: statement)
        }
        removeExpired(at: now)
    }

    func removeExpired(at now: Date) {
        let cutoff = now.timeIntervalSince1970 - Self.lifetime
        var hasExpired = false
        run("SELECT 1 FROM clips WHERE copied <= ? LIMIT 1") {
            sqlite3_bind_double($0, 1, cutoff)
        } row: { _ in
            hasExpired = true
        }
        guard hasExpired else { return }
        run("DELETE FROM clips WHERE copied <= ?") { sqlite3_bind_double($0, 1, cutoff) }
    }

    func removeAll() { run("DELETE FROM clips") }

    /// Newest first.
    public func entries(at now: Date) -> [AppEntry] {
        removeExpired(at: now)
        var entries: [AppEntry] = []
        var urls: [String: URL] = [:]
        run("""
            SELECT id, CASE WHEN octet_length(text) <= \(Self.previewLength) THEN text ELSE substr(text, 1, \(Self.previewLength)) END, source, path
            FROM clips ORDER BY copied DESC LIMIT \(Self.maximumRows)
            """) { _ in } row: { row in
            let id = sqlite3_column_int64(row, 0)
            let text = Self.string(row, 1) ?? ""
            let sourceName = Self.string(row, 2)
            let sourceURL: URL? = if let path = Self.string(row, 3) {
                if let cached = urls[path] {
                    cached
                } else {
                    {
                        let url = URL(filePath: path)
                        urls[path] = url
                        return url
                    }()
                }
            } else {
                nil
            }
            entries.append(AppEntry(
                id: .init(rawValue: "clip:\(id)"), name: Self.title(text), bundleID: nil, url: AppEntry.clipURL, version: nil,
                snippet: .init(
                    kind: .clipboard, text: text, sourceName: sourceName,
                    sourceURL: sourceURL, storedID: id
                )
            ))
        }
        return entries
    }

    public func fullText(_ id: Int64) -> String? {
        var text: String?
        run("SELECT text FROM clips WHERE id = ?") { sqlite3_bind_int64($0, 1, id) } row: { text = Self.string($0, 0) }
        return text
    }

    /// The start of the text on one line, without reading all of a long one.
    private static func title(_ text: String) -> String {
        var result: String?
        text.utf8.withContiguousStorageIfAvailable { buffer in
            var isASCII = true
            let limit = min(buffer.count, 400)
            var i = 0
            while i < limit {
                let byte = buffer[i]
                if byte >= 0x80 || byte == 0x0D {
                    isASCII = false
                    break
                }
                i += 1
            }
            guard isASCII else { return }
            result = String(unsafeUninitializedCapacity: min(200, limit)) { dest in
                var out = 0
                var pendingSpace = false
                for idx in 0..<limit {
                    let byte = buffer[idx]
                    if byte == 0x20 || (byte >= 0x09 && byte <= 0x0C) {
                        if out > 0 { pendingSpace = true }
                    } else {
                        if pendingSpace {
                            if out < 200 {
                                dest[out] = 0x20
                                out += 1
                            }
                            pendingSpace = false
                            if out >= 200 { break }
                        }
                        dest[out] = byte
                        out += 1
                        if out >= 200 { break }
                    }
                }
                return out
            }
        }
        if let result { return result }
        return String(text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(200))
    }

    // MARK: SQLite

    private func open() -> OpaquePointer? {
        if let connection { return connection }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Created first, so the file is never readable by other users.
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
        }
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var file = url
        try? file.setResourceValues(values)

        guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE, nil) == SQLITE_OK else {
            sqlite3_close_v2(connection)
            connection = nil
            return nil
        }
        // `secure_delete` overwrites removed text instead of leaving it in free pages.
        sqlite3_exec(connection, """
            PRAGMA secure_delete = ON;
            PRAGMA journal_mode = TRUNCATE;
            CREATE TABLE IF NOT EXISTS clips (
                id INTEGER PRIMARY KEY, hash BLOB NOT NULL UNIQUE, text TEXT NOT NULL,
                copied REAL NOT NULL, source TEXT, path TEXT
            );
            CREATE INDEX IF NOT EXISTS clips_copied ON clips (copied);
            """, nil, nil, nil)
        return connection
    }

    private func run(_ sql: String, bind: (OpaquePointer?) -> Void = { _ in }, row: (OpaquePointer?) -> Void = { _ in }) {
        var statement: OpaquePointer?
        guard let connection = open(), sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        bind(statement)
        while sqlite3_step(statement) == SQLITE_ROW { row(statement) }
    }

    private static func bind(_ text: String?, to index: Int32, in statement: OpaquePointer?) {
        guard let text else {
            sqlite3_bind_null(statement, index)
            return
        }
        sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), transient)
    }

    private static func string(_ row: OpaquePointer?, _ column: Int32) -> String? {
        guard let pointer = sqlite3_column_text(row, column) else { return nil }
        let count = Int(sqlite3_column_bytes(row, column))
        return String(decoding: UnsafeBufferPointer(start: pointer, count: count), as: UTF8.self)
    }
}
