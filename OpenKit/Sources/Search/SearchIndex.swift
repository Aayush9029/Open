import Foundation
import IdentifiedCollections

/// Precomputed matching data for the visible apps, held in localized name order so a tie
/// between equal scores is an integer comparison instead of a localized string comparison.
struct SearchIndex {
    struct Entry {
        let app: AppEntry
        let name: Name
        let aliases: [FuzzyCandidate]
    }

    struct TextMeta {
        let offset: Int32
        let count: Int32
        let charMask: UInt64
        let biLo: UInt64
        let biHi: UInt64
    }

    enum Name {
        case app(FuzzyCandidate)
        case words(WordCandidate)
        /// Lowercased text slice in `textBuffer` that matches anywhere, punctuation included, and stays in its own order.
        case text(Int)
    }

    let entries: [Entry]
    let pureTextApps: [AppEntry]
    let textBuffer: [UInt8]
    let textMeta: [TextMeta]
    let isPureText: Bool
    let hasWords: Bool
    let hasApps: Bool
    let hasStatKeys: Bool

    init(apps: IdentifiedArrayOf<AppEntry>, settings: [AppEntry], aliases: [String: [String]], hidden: Set<String>) {
        var buffer: [UInt8] = []
        var meta: [TextMeta] = []
        let sorted = (Array(apps) + settings)
            .filter { app in app.bundleID.map { !hidden.contains($0) } ?? true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        var built: [Entry] = []
        built.reserveCapacity(sorted.count)
        var pureText = !sorted.isEmpty
        var words = false
        var hasAppEntries = false
        var statKeys = false
        for app in sorted {
            let entry = Self.entry(app, aliases: aliases, textBuffer: &buffer, textMeta: &meta)
            switch entry.name {
            case .app:
                hasAppEntries = true
                pureText = false
            case .words:
                words = true
                pureText = false
            case .text:
                if !entry.aliases.isEmpty { pureText = false }
            }
            if !entry.aliases.isEmpty { hasAppEntries = true }
            if app.statKey != nil { statKeys = true }
            built.append(entry)
        }
        entries = built
        pureTextApps = []
        textBuffer = buffer
        textMeta = meta
        isPureText = pureText && !statKeys
        hasWords = words
        hasApps = hasAppEntries
        hasStatKeys = statKeys
    }

    /// Keeps menu order, which is meaningful and avoids sorting every time the panel opens.
    init(menuItems: [AppEntry], aliases: [String: [String]]) {
        var isAllClips = !menuItems.isEmpty
        var totalTextBytes = 0
        for item in menuItems {
            if let snippet = item.snippet, snippet.kind == .clipboard, item.bundleID == nil {
                totalTextBytes += snippet.text.utf8.count
            } else {
                isAllClips = false
                break
            }
        }

        if isAllClips {
            var meta: [TextMeta] = []
            meta.reserveCapacity(menuItems.count)
            var buffer = [UInt8]()
            var asciiBytes = [UInt8](unsafeUninitializedCapacity: totalTextBytes) { dest, initializedCount in
                guard let destBase = dest.baseAddress else {
                    initializedCount = 0
                    return
                }
                var writePos = 0
                var overflow: [UInt8] = []
                for item in menuItems {
                    let text = item.snippet!.text
                    let start = writePos + overflow.count
                    var cMask: UInt64 = 0
                    var bLo: UInt64 = 0
                    var bHi: UInt64 = 0
                    var asciiDone = false
                    if overflow.isEmpty {
                        text.utf8.withContiguousStorageIfAvailable { src in
                            let n = src.count
                            guard writePos + n <= totalTextBytes, let srcBase = src.baseAddress else { return }
                            if n == 0 {
                                asciiDone = true
                                return
                            }
                            let dst = destBase.advanced(by: writePos)
                            var orAll: UInt8 = 0
                            let r0 = srcBase[0]
                            orAll |= r0
                            var prev = (r0 &- 0x41) < 26 ? (r0 | 0x20) : r0
                            dst[0] = prev
                            cMask |= 1 &<< UInt64(prev & 63)
                            var i = 1
                            while i < n {
                                let raw = srcBase[i]
                                orAll |= raw
                                let b = (raw &- 0x41) < 26 ? (raw | 0x20) : raw
                                dst[i] = b
                                cMask |= 1 &<< UInt64(b & 63)
                                let h = (UInt32(prev) &* 31 &+ UInt32(b)) & 127
                                let bit: UInt64 = 1 &<< UInt64(h & 63)
                                let isHi = UInt64(h >> 6)
                                bLo |= bit & (isHi &- 1)
                                bHi |= bit & (0 &- isHi)
                                prev = b
                                i += 1
                            }
                            if orAll < 0x80 {
                                writePos += n
                                asciiDone = true
                            } else {
                                cMask = 0
                                bLo = 0
                                bHi = 0
                            }
                        }
                    }
                    if !asciiDone {
                        let lower = text.lowercased()
                        var prev: UInt8 = 0
                        var hasPrev = false
                        for b in lower.utf8 {
                            overflow.append(b)
                            cMask |= 1 &<< UInt64(b & 63)
                            if hasPrev {
                                let h = (UInt32(prev) &* 31 &+ UInt32(b)) & 127
                                let bit: UInt64 = 1 &<< UInt64(h & 63)
                                let isHi = UInt64(h >> 6)
                                bLo |= bit & (isHi &- 1)
                                bHi |= bit & (0 &- isHi)
                            }
                            prev = b
                            hasPrev = true
                        }
                    }
                    let count = (writePos + overflow.count) - start
                    meta.append(TextMeta(offset: Int32(start), count: Int32(count), charMask: cMask, biLo: bLo, biHi: bHi))
                }
                initializedCount = writePos
                if !overflow.isEmpty {
                    buffer.reserveCapacity(writePos + overflow.count)
                    buffer.append(contentsOf: UnsafeBufferPointer(start: destBase, count: writePos))
                    buffer.append(contentsOf: overflow)
                }
            }
            if buffer.isEmpty {
                buffer = asciiBytes
                asciiBytes = []
            }
            entries = []
            pureTextApps = menuItems
            textBuffer = buffer
            textMeta = meta
            isPureText = true
            hasWords = false
            hasApps = false
            hasStatKeys = false
            return
        }

        var buffer: [UInt8] = []
        var meta: [TextMeta] = []
        var built: [Entry] = []
        built.reserveCapacity(menuItems.count)
        var pureText = !menuItems.isEmpty
        var words = false
        var hasAppEntries = false
        var statKeys = false
        for item in menuItems {
            let entry = Self.entry(item, aliases: aliases, textBuffer: &buffer, textMeta: &meta)
            switch entry.name {
            case .app:
                hasAppEntries = true
                pureText = false
            case .words:
                words = true
                pureText = false
            case .text:
                if !entry.aliases.isEmpty { pureText = false }
            }
            if !entry.aliases.isEmpty { hasAppEntries = true }
            if item.statKey != nil { statKeys = true }
            built.append(entry)
        }
        entries = built
        pureTextApps = []
        textBuffer = buffer
        textMeta = meta
        isPureText = pureText && !statKeys
        hasWords = words
        hasApps = hasAppEntries
        hasStatKeys = statKeys
    }

    private static func entry(
        _ app: AppEntry,
        aliases: [String: [String]],
        textBuffer: inout [UInt8],
        textMeta: inout [TextMeta]
    ) -> Entry {
        let name: Name = if let setting = app.setting {
            .words(WordCandidate(name: app.name, setting: setting))
        } else if let menuItem = app.menuItem {
            .words(WordCandidate(name: app.name, menuItem: menuItem))
        } else if let command = app.command {
            .words(WordCandidate(name: app.name, command: command))
        } else if let snippet = app.snippet {
            if snippet.kind == .emoji {
                .words(WordCandidate(emoji: app.name, keywords: snippet.keywords))
            } else {
                appendLowercasedUTF8(snippet.text, to: &textBuffer, meta: &textMeta)
            }
        } else if let item = app.item {
            appendLowercasedUTF8("\(app.name) \(item.detail ?? "")", to: &textBuffer, meta: &textMeta)
        } else {
            .app(FuzzyCandidate(app.name))
        }
        let entryAliases = app.bundleID.flatMap { aliases[$0] }
        return Entry(app: app, name: name, aliases: entryAliases?.map(FuzzyCandidate.init) ?? [])
    }

    private static func appendLowercasedUTF8(
        _ text: String,
        to buffer: inout [UInt8],
        meta: inout [TextMeta]
    ) -> Name {
        let start = buffer.count
        var cMask: UInt64 = 0
        var bLo: UInt64 = 0
        var bHi: UInt64 = 0
        var prev: UInt8 = 0
        var hasPrev = false
        for b in text.lowercased().utf8 {
            buffer.append(b)
            cMask |= 1 &<< UInt64(b & 63)
            if hasPrev {
                let h = (UInt32(prev) &* 31 &+ UInt32(b)) & 127
                let bit: UInt64 = 1 &<< UInt64(h & 63)
                let isHi = UInt64(h >> 6)
                bLo |= bit & (isHi &- 1)
                bHi |= bit & (0 &- isHi)
            }
            prev = b
            hasPrev = true
        }
        let metaIndex = meta.count
        meta.append(TextMeta(offset: Int32(start), count: Int32(buffer.count - start), charMask: cMask, biLo: bLo, biHi: bHi))
        return .text(metaIndex)
    }

    static func lowercasedTrimmedUTF8(_ raw: String) -> [UInt8] {
        var result: [UInt8]?
        raw.utf8.withContiguousStorageIfAvailable { bytes in
            for byte in bytes where byte >= 0x80 { return }
            var lo = 0
            var hi = bytes.count
            while lo < hi, bytes[lo] == 0x20 || (bytes[lo] >= 0x09 && bytes[lo] <= 0x0D) { lo += 1 }
            while hi > lo, bytes[hi - 1] == 0x20 || (bytes[hi - 1] >= 0x09 && bytes[hi - 1] <= 0x0D) { hi -= 1 }
            var out: [UInt8] = []
            out.reserveCapacity(hi - lo)
            for i in lo..<hi {
                let b = bytes[i]
                out.append((b &- 0x41) < 26 ? (b | 0x20) : b)
            }
            result = out
        }
        return result ?? Array(raw.trimmingCharacters(in: .whitespaces).lowercased().utf8)
    }

    func matchPureText(needle: [UInt8], candidateIndices: [Int]?) -> (apps: [AppEntry], indices: [Int]) {
        guard !needle.isEmpty else {
            return (pureTextApps.isEmpty ? entries.map(\.app) : pureTextApps, [])
        }
        var qChar: UInt64 = 0
        var qBiLo: UInt64 = 0
        var qBiHi: UInt64 = 0
        var prev: UInt8 = 0
        var hasPrev = false
        for b in needle {
            qChar |= 1 &<< UInt64(b & 63)
            if hasPrev {
                let h = (UInt32(prev) &* 31 &+ UInt32(b)) & 127
                let bit: UInt64 = 1 &<< UInt64(h & 63)
                let isHi = UInt64(h >> 6)
                qBiLo |= bit & (isHi &- 1)
                qBiHi |= bit & (0 &- isHi)
            }
            prev = b
            hasPrev = true
        }

        var apps: [AppEntry] = []
        var matched: [Int] = []
        let needleCount = needle.count
        let firstByte = Int32(needle[0])
        let sourceApps = pureTextApps
        textBuffer.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            needle.withUnsafeBytes { rawNeedle in
                guard let pattern = rawNeedle.baseAddress else { return }
                textMeta.withUnsafeBufferPointer { metas in
                    @inline(__always)
                    func matches(_ index: Int) -> Bool {
                        let m = metas[index]
                        let count = Int(m.count)
                        guard needleCount <= count,
                              (m.charMask & qChar) == qChar,
                              (m.biLo & qBiLo) == qBiLo,
                              (m.biHi & qBiHi) == qBiHi else { return false }
                        let ptr = base.advanced(by: Int(m.offset))
                        if needleCount == 1 {
                            return memchr(ptr, firstByte, count) != nil
                        }
                        return memmem(ptr, count, pattern, needleCount) != nil
                    }
                    if let candidateIndices {
                        for index in candidateIndices where matches(index) {
                            apps.append(sourceApps.isEmpty ? entries[index].app : sourceApps[index])
                            matched.append(index)
                        }
                    } else {
                        for index in 0..<metas.count where matches(index) {
                            apps.append(sourceApps.isEmpty ? entries[index].app : sourceApps[index])
                            matched.append(index)
                        }
                    }
                }
            }
        }
        return (apps, matched)
    }

    /// Only apps appear for an empty query; settings, commands and menu items wait until something is
    /// typed. The list of a scope starts out complete.
    func appendScored(query rawQuery: String, frecency: [Double], orderOffset: Int, into scored: inout [Scored]) {
        guard !rawQuery.isEmpty else {
            for index in entries.indices where !entries[index].app.needsQuery {
                let score = frecency.isEmpty ? 0 : frecency[index]
                scored.append((entries[index].app, score, index + orderOffset))
            }
            return
        }
        let query = hasApps ? FuzzyQuery(rawQuery) : FuzzyQuery("")
        let words = hasWords ? WordQuery(rawQuery) : WordQuery("")
        let text = textBuffer.isEmpty ? [] : Self.lowercasedTrimmedUTF8(rawQuery)
        textBuffer.withUnsafeBytes { rawBuf in
            let base = rawBuf.baseAddress
            text.withUnsafeBytes { rawNeedle in
                let pattern = rawNeedle.baseAddress
                let needleCount = text.count
                for index in entries.indices {
                    let entry = entries[index]
                    var best: Int?
                    switch entry.name {
                    case let .app(name):
                        best = name.score(query)
                    case let .words(candidate):
                        best = candidate.score(words)
                    case let .text(metaIndex):
                        if needleCount == 0 {
                            best = 1
                        } else {
                            let m = textMeta[metaIndex]
                            if needleCount <= Int(m.count), let base, let pattern,
                               memmem(base.advanced(by: Int(m.offset)), Int(m.count), pattern, needleCount) != nil {
                                best = 1
                            }
                        }
                    }
                    if !entry.aliases.isEmpty {
                        for alias in entry.aliases {
                            guard let score = alias.score(query) else { continue }
                            best = max(best ?? Int.min, score + LauncherModel.aliasBonus)
                        }
                    }
                    guard let fuzzy = best else { continue }
                    let f = frecency.isEmpty ? 0 : frecency[index]
                    scored.append((entry.app, LauncherModel.rankedScore(fuzzy: fuzzy, frecency: f), index + orderOffset))
                }
            }
        }
    }

    typealias Scored = (app: AppEntry, score: Double, order: Int)
}

/// Memoizes ranking across the many reads one keystroke causes. Each layer is rebuilt only when
/// its inputs change; comparing an unchanged copy-on-write collection is a pointer check.
struct SearchCache {
    struct Input: Equatable {
        var apps: IdentifiedArrayOf<AppEntry>
        var commands: [AppEntry]
        var settings: [AppEntry]
        var menuItems: [AppEntry]
        var aliases: [String: [String]]
        var hidden: Set<String>
        var stats: [String: LaunchStat]
    }

    private var input: Input?
    private var minute = 0
    private var cachedBaseVersion = -1
    private var cachedMenuVersion = -1
    private var cachedSharedVersion = -1
    private var base = SearchIndex(apps: [], settings: [], aliases: [:], hidden: [])
    private var baseFrecency: [Double] = []
    private var menu = SearchIndex(menuItems: [], aliases: [:])
    private var menuFrecency: [Double] = []
    private var query: String?
    private var results: [AppEntry] = []
    private var lastTextNeedle: [UInt8]?
    private var lastTextIndices: [Int]?

    @inline(__always)
    func fastResults(query newQuery: String, baseVersion: Int, menuVersion: Int, sharedVersion: Int, now: Date) -> [AppEntry]? {
        let newMinute = Int(now.timeIntervalSince1970 / 60)
        guard query == newQuery,
              cachedBaseVersion == baseVersion,
              cachedMenuVersion == menuVersion,
              cachedSharedVersion == sharedVersion,
              minute == newMinute else { return nil }
        return results
    }

    mutating func results(
        query newQuery: String,
        baseVersion: Int,
        menuVersion: Int,
        sharedVersion: Int,
        now: Date,
        makeInput: () -> Input
    ) -> [AppEntry] {
        let newMinute = Int(now.timeIntervalSince1970 / 60)
        if input != nil,
           cachedBaseVersion == baseVersion,
           cachedMenuVersion == menuVersion,
           cachedSharedVersion == sharedVersion,
           minute == newMinute {
            if query != newQuery {
                recomputeResults(for: newQuery, menuItems: input!.menuItems)
            }
            return results
        }
        let new = makeInput()
        let old = input
        let sharedChanged = old == nil || cachedSharedVersion != sharedVersion
        let aliasesChanged = sharedChanged && old?.aliases != new.aliases
        let baseChanged = old == nil || aliasesChanged
            || cachedBaseVersion != baseVersion
            || (sharedChanged && (old?.apps != new.apps || old?.hidden != new.hidden))
        let menuChanged = old == nil || aliasesChanged || cachedMenuVersion != menuVersion
        let statsChanged = old == nil || minute != newMinute || (sharedChanged && old?.stats != new.stats)

        cachedBaseVersion = baseVersion
        cachedMenuVersion = menuVersion
        cachedSharedVersion = sharedVersion

        if baseChanged {
            base = SearchIndex(apps: new.apps, settings: new.commands + new.settings, aliases: new.aliases, hidden: new.hidden)
        }
        if menuChanged {
            menu = SearchIndex(menuItems: new.menuItems, aliases: new.aliases)
            lastTextNeedle = nil
            lastTextIndices = nil
        }
        if baseChanged || (statsChanged && base.hasStatKeys) {
            baseFrecency = Self.frecency(base, stats: new.stats, now: now)
        }
        if menuChanged || (statsChanged && menu.hasStatKeys) {
            menuFrecency = Self.frecency(menu, stats: new.stats, now: now)
        }
        if baseChanged || menuChanged || (statsChanged && (base.hasStatKeys || menu.hasStatKeys)) {
            input = new
            minute = newMinute
            query = nil
        } else if statsChanged {
            input = new
            minute = newMinute
        }
        if query != newQuery {
            recomputeResults(for: newQuery, menuItems: new.menuItems)
        }
        return results
    }

    private mutating func recomputeResults(for newQuery: String, menuItems: [AppEntry]) {
        if base.entries.isEmpty && menu.isPureText {
            if newQuery.isEmpty {
                results = menuItems
                lastTextNeedle = nil
                lastTextIndices = nil
            } else {
                let needle = SearchIndex.lowercasedTrimmedUTF8(newQuery)
                if needle.isEmpty {
                    results = menuItems
                    lastTextNeedle = nil
                    lastTextIndices = nil
                } else {
                    let candidates: [Int]? = if let prevNeedle = lastTextNeedle, let prevIndices = lastTextIndices,
                                                !prevNeedle.isEmpty, needle.count >= prevNeedle.count,
                                                WordCandidate.find(prevNeedle, in: needle) != nil {
                        prevIndices
                    } else {
                        nil
                    }
                    let matched = menu.matchPureText(needle: needle, candidateIndices: candidates)
                    results = matched.apps
                    lastTextNeedle = needle
                    lastTextIndices = matched.indices
                }
            }
        } else {
            var scored: [SearchIndex.Scored] = []
            if !base.entries.isEmpty {
                base.appendScored(query: newQuery, frecency: baseFrecency, orderOffset: 0, into: &scored)
            }
            if !menu.entries.isEmpty {
                menu.appendScored(query: newQuery, frecency: menuFrecency, orderOffset: base.entries.count, into: &scored)
            }
            scored.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            results = scored.map(\.app)
        }
        query = newQuery
    }

    private static func frecency(_ index: SearchIndex, stats: [String: LaunchStat], now: Date) -> [Double] {
        guard index.hasStatKeys, !stats.isEmpty else { return [] }
        return index.entries.map { entry in
            guard let key = entry.app.statKey, let stat = stats[key] else { return 0 }
            return Frecency.score(stat: stat, now: now)
        }
    }
}
