import Foundation
import IdentifiedCollections

/// Precomputed matching data for the visible apps, held in localized name order so a tie
/// between equal scores is an integer comparison instead of a localized string comparison.
struct SearchIndex {
    struct FlatFuzzy {
        let offset: Int32
        let count: UInt16
        let fallbackIndex: Int16
        let charMask: UInt64
    }

    struct FlatApp {
        let entryIndex: Int32
        let name: FlatFuzzy
        let aliasStart: Int32
        let aliasCount: UInt16
        let combinedMask: UInt64
    }

    struct FlatWord {
        let entryIndex: Int32
        let titleOffset: Int32
        let titleLen: UInt16
        let kwOffset: Int32
        let kwLen: UInt16
        let minLen: UInt8
        let flags: UInt8
        let weight: Double
        let charMask: UInt64
        let aliasStart: Int32
        let aliasCount: UInt16
    }

    struct TextMeta {
        let entryIndex: Int32
        let offset: Int32
        let count: Int32
        let charMask: UInt64
        let biLo: UInt64
        let biHi: UInt64
    }

    struct ScoredIndex {
        let order: Int32
        let score: Double
    }

    let apps: [AppEntry]
    let fuzzyApps: [FlatApp]
    let fuzzyAliases: [FlatFuzzy]
    let fuzzyBytes: [UInt8]
    let fuzzyBonus: [UInt8]
    let fallbackStrings: [String]
    let flatWords: [FlatWord]
    let aliasedWordIndices: [Int32]
    let wordBytes: [UInt8]
    let minWordLength: Int
    let maxWordMinLength: Int
    let textBuffer: [UInt8]
    let textMeta: [TextMeta]
    let isPureText: Bool
    let hasStatKeys: Bool
    private var emojiPrefixes: [UInt16: [Int32]] = [:]

    init(apps inputApps: IdentifiedArrayOf<AppEntry>, settings: [AppEntry], aliases: [String: [String]], hidden: Set<String>) {
        let sorted = (Array(inputApps) + settings)
            .filter { app in app.bundleID.map { !hidden.contains($0) } ?? true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.init(orderedItems: sorted, aliases: aliases)
    }

    /// Keeps menu order, which is meaningful and avoids sorting every time the panel opens.
    init(menuItems: [AppEntry], aliases: [String: [String]]) {
        if aliases.isEmpty, menuItems.first?.snippet?.kind == .emoji {
            let catalog = EmojiIndexer.index
            if menuItems.count == catalog.apps.count, menuItems.withUnsafeBufferPointer({ lhs in
                catalog.apps.withUnsafeBufferPointer { lhs.baseAddress == $0.baseAddress }
            }) {
                self = catalog
                return
            }
        }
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
                for (index, item) in menuItems.enumerated() {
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
                    meta.append(TextMeta(entryIndex: Int32(index), offset: Int32(start), count: Int32(count), charMask: cMask, biLo: bLo, biHi: bHi))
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
            self.init(pureTextApps: menuItems, textBuffer: buffer, textMeta: meta)
            return
        }

        self.init(orderedItems: menuItems, aliases: aliases)
    }

    private init(pureTextApps: [AppEntry], textBuffer: [UInt8], textMeta: [TextMeta]) {
        self.apps = pureTextApps
        self.fuzzyApps = []
        self.fuzzyAliases = []
        self.fuzzyBytes = []
        self.fuzzyBonus = []
        self.fallbackStrings = []
        self.flatWords = []
        self.aliasedWordIndices = []
        self.wordBytes = []
        self.minWordLength = Int.max
        self.maxWordMinLength = 0
        self.textBuffer = textBuffer
        self.textMeta = textMeta
        self.isPureText = true
        self.hasStatKeys = false
    }

    init(orderedItems: [AppEntry], aliases: [String: [String]]) {
        var fApps: [FlatApp] = []
        var fAliases: [FlatFuzzy] = []
        var fBytes: [UInt8] = []
        var fBonus: [UInt8] = []
        var fallbacks: [String] = []
        var words: [FlatWord] = []
        var aliasedWords: [Int32] = []
        var wBytes: [UInt8] = []
        var tBuffer: [UInt8] = []
        var tMeta: [TextMeta] = []
        var minW = Int.max
        var maxW = 0
        var pureText = !orderedItems.isEmpty
        var statKeys = false

        func addFuzzy(_ text: String) -> FlatFuzzy {
            let candidate = FuzzyCandidate(text)
            if let ascii = candidate.ascii {
                let offset = Int32(fBytes.count)
                fBytes.append(contentsOf: ascii)
                fBonus.append(contentsOf: candidate.positionBonus)
                return FlatFuzzy(offset: offset, count: UInt16(ascii.count), fallbackIndex: -1, charMask: candidate.charMask)
            }
            let fbIdx = Int16(fallbacks.count)
            fallbacks.append(text)
            return FlatFuzzy(offset: 0, count: 0, fallbackIndex: fbIdx, charMask: UInt64.max)
        }

        func addAliases(for app: AppEntry) -> (start: Int32, count: UInt16, mask: UInt64) {
            guard let bundleID = app.bundleID, let list = aliases[bundleID], !list.isEmpty else {
                return (0, 0, 0)
            }
            let start = Int32(fAliases.count)
            var mask: UInt64 = 0
            for alias in list {
                let f = addFuzzy(alias)
                mask |= f.charMask
                fAliases.append(f)
            }
            return (start, UInt16(list.count), mask)
        }

        func addWord(
            entryIndex: Int32,
            titleText: String,
            kwText: String,
            minLen: Int,
            isCommand: Bool,
            isEmoji: Bool,
            weight: Double,
            aliasInfo: (start: Int32, count: UInt16, mask: UInt64)
        ) {
            var title = WordCandidate.words(titleText)
            var kw = WordCandidate.words(kwText)
            if isEmoji {
                if !title.isEmpty { title.append(0x20) }
                if !kw.isEmpty { kw.append(0x20) }
            }
            let mask = WordCandidate.mask(title) | WordCandidate.mask(kw)
            let tOff = Int32(wBytes.count)
            wBytes.append(contentsOf: title)
            let kOff = Int32(wBytes.count)
            wBytes.append(contentsOf: kw)
            let flags: UInt8 = (isCommand ? 1 : 0) | (isEmoji ? 2 : 0)
            if minLen < minW { minW = minLen }
            if minLen > maxW { maxW = minLen }
            let wordIdx = Int32(words.count)
            words.append(FlatWord(
                entryIndex: entryIndex,
                titleOffset: tOff,
                titleLen: UInt16(min(title.count, Int(UInt16.max))),
                kwOffset: kOff,
                kwLen: UInt16(min(kw.count, Int(UInt16.max))),
                minLen: UInt8(minLen),
                flags: flags,
                weight: weight,
                charMask: mask,
                aliasStart: aliasInfo.start,
                aliasCount: aliasInfo.count
            ))
            if aliasInfo.count > 0 { aliasedWords.append(wordIdx) }
        }

        for (index, app) in orderedItems.enumerated() {
            let entryIndex = Int32(index)
            if app.statKey != nil { statKeys = true }
            let aliasInfo = addAliases(for: app)
            if let setting = app.setting {
                pureText = false
                addWord(
                    entryIndex: entryIndex, titleText: app.name, kwText: setting.keywords,
                    minLen: setting.isPane ? WordCandidate.paneMinimumLength : WordCandidate.sectionMinimumLength,
                    isCommand: false, isEmoji: false,
                    weight: setting.isPane ? WordCandidate.paneWeight : WordCandidate.sectionWeight,
                    aliasInfo: aliasInfo
                )
            } else if let menuItem = app.menuItem {
                pureText = false
                addWord(
                    entryIndex: entryIndex, titleText: app.name, kwText: menuItem.path.joined(separator: " "),
                    minLen: WordCandidate.sectionMinimumLength,
                    isCommand: false, isEmoji: false,
                    weight: WordCandidate.menuItemWeight,
                    aliasInfo: aliasInfo
                )
            } else if let command = app.command {
                pureText = false
                addWord(
                    entryIndex: entryIndex, titleText: app.name, kwText: command.keywords,
                    minLen: WordCandidate.paneMinimumLength,
                    isCommand: true, isEmoji: false,
                    weight: WordCandidate.paneWeight,
                    aliasInfo: aliasInfo
                )
            } else if let snippet = app.snippet {
                if snippet.kind == .emoji {
                    pureText = false
                    addWord(
                        entryIndex: entryIndex, titleText: app.name, kwText: snippet.keywords,
                        minLen: 1, isCommand: false, isEmoji: true, weight: 1,
                        aliasInfo: aliasInfo
                    )
                } else {
                    if aliasInfo.count > 0 { pureText = false }
                    Self.appendLowercasedUTF8(snippet.text, entryIndex: entryIndex, to: &tBuffer, meta: &tMeta)
                }
            } else if let item = app.item {
                if aliasInfo.count > 0 { pureText = false }
                Self.appendLowercasedUTF8("\(app.name) \(item.detail ?? "")", entryIndex: entryIndex, to: &tBuffer, meta: &tMeta)
            } else {
                pureText = false
                let name = addFuzzy(app.name)
                fApps.append(FlatApp(
                    entryIndex: entryIndex,
                    name: name,
                    aliasStart: aliasInfo.start,
                    aliasCount: aliasInfo.count,
                    combinedMask: name.charMask | aliasInfo.mask
                ))
            }
        }

        apps = orderedItems
        fuzzyApps = fApps
        fuzzyAliases = fAliases
        fuzzyBytes = fBytes
        fuzzyBonus = fBonus
        fallbackStrings = fallbacks
        flatWords = words
        aliasedWordIndices = aliasedWords
        wordBytes = wBytes
        minWordLength = minW
        maxWordMinLength = maxW
        textBuffer = tBuffer
        textMeta = tMeta
        isPureText = pureText && !statKeys
        hasStatKeys = statKeys

        if !words.isEmpty, aliasedWords.isEmpty, words.allSatisfy({ $0.flags & 2 != 0 }) {
            for (i, word) in words.enumerated() {
                let start = Int(word.titleOffset)
                let end = Int(word.kwOffset) + Int(word.kwLen)
                for pos in start..<end where wBytes[pos] == 0x20 && pos + 2 < end && wBytes[pos + 1] != 0x20 {
                    let first = UInt16(wBytes[pos + 1]) << 8
                    if emojiPrefixes[first]?.last != Int32(i) {
                        emojiPrefixes[first, default: []].append(Int32(i))
                    }
                    let pair = first | UInt16(wBytes[pos + 2])
                    if emojiPrefixes[pair]?.last != Int32(i) {
                        emojiPrefixes[pair, default: []].append(Int32(i))
                    }
                }
            }
        }
    }

    private static func appendLowercasedUTF8(
        _ text: String,
        entryIndex: Int32,
        to buffer: inout [UInt8],
        meta: inout [TextMeta]
    ) {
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
        meta.append(TextMeta(entryIndex: entryIndex, offset: Int32(start), count: Int32(buffer.count - start), charMask: cMask, biLo: bLo, biHi: bHi))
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
            return (apps, [])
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

        var matchedApps: [AppEntry] = []
        var matched: [Int] = []
        let needleCount = needle.count
        let firstByte = Int32(needle[0])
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
                            matchedApps.append(apps[Int(metas[index].entryIndex)])
                            matched.append(index)
                        }
                    } else {
                        for index in 0..<metas.count where matches(index) {
                            matchedApps.append(apps[Int(metas[index].entryIndex)])
                            matched.append(index)
                        }
                    }
                }
            }
        }
        return (matchedApps, matched)
    }

    func appendEmpty(frecency: [Double], orderOffset: Int32, into scored: inout [ScoredIndex]) {
        let hasFrecency = !frecency.isEmpty
        for index in apps.indices where !apps[index].needsQuery {
            scored.append(ScoredIndex(order: Int32(index) + orderOffset, score: hasFrecency ? frecency[index] : 0))
        }
    }

    func appendScored(
        query: FuzzyQuery,
        words: WordQuery?,
        text: [UInt8]?,
        frecencyMult: [Double],
        orderOffset: Int32,
        candidateApps: [Int32]?,
        candidateWords: [Int32]?,
        outMatchedApps: inout [Int32],
        outMatchedWords: inout [Int32],
        into scored: inout [ScoredIndex]
    ) {
        let hasMult = !frecencyMult.isEmpty

        if !fuzzyApps.isEmpty {
            let qEmpty = query.isEmpty
            let qMask = query.charMask
            let qASCII = query.ascii
            fuzzyBytes.withUnsafeBufferPointer { bytesBuf in
                fuzzyBonus.withUnsafeBufferPointer { bonusBuf in
                    fuzzyApps.withUnsafeBufferPointer { appsBuf in
                        fuzzyAliases.withUnsafeBufferPointer { aliasesBuf in
                            @inline(__always)
                            func scoreFuzzy(_ f: FlatFuzzy, needlePtr: UnsafePointer<UInt8>?, needleCount: Int) -> Int? {
                                if qEmpty { return 0 }
                                if f.fallbackIndex >= 0 {
                                    return FuzzyMatcher.match(query: query.raw, in: fallbackStrings[Int(f.fallbackIndex)])?.score
                                }
                                guard let needlePtr, (f.charMask & qMask) == qMask else { return nil }
                                return FuzzyCandidate.scoreASCII(
                                    bytes: bytesBuf.baseAddress!.advanced(by: Int(f.offset)),
                                    bonus: bonusBuf.baseAddress!.advanced(by: Int(f.offset)),
                                    count: Int(f.count),
                                    needle: needlePtr,
                                    needleCount: needleCount
                                )
                            }

                            @inline(__always)
                            func evalApp(_ idx: Int, needlePtr: UnsafePointer<UInt8>?, needleCount: Int) {
                                let a = appsBuf[idx]
                                if !qEmpty, needlePtr != nil, a.aliasCount == 0, (a.name.charMask & qMask) != qMask {
                                    return
                                }
                                var best = scoreFuzzy(a.name, needlePtr: needlePtr, needleCount: needleCount)
                                if a.aliasCount > 0 {
                                    let start = Int(a.aliasStart)
                                    let end = start + Int(a.aliasCount)
                                    for ai in start..<end {
                                        if let s = scoreFuzzy(aliasesBuf[ai], needlePtr: needlePtr, needleCount: needleCount) {
                                            let boosted = s + LauncherModel.aliasBonus
                                            best = best.map { max($0, boosted) } ?? boosted
                                        }
                                    }
                                }
                                guard let fuzzy = best else { return }
                                outMatchedApps.append(Int32(idx))
                                let mult = hasMult ? frecencyMult[Int(a.entryIndex)] : 1.0
                                scored.append(ScoredIndex(order: a.entryIndex + orderOffset, score: Double(fuzzy) * mult))
                            }

                            if let qASCII, !qASCII.isEmpty {
                                qASCII.withUnsafeBufferPointer { needleBuf in
                                    let ptr = needleBuf.baseAddress
                                    let cnt = needleBuf.count
                                    if let candidateApps {
                                        for idx in candidateApps { evalApp(Int(idx), needlePtr: ptr, needleCount: cnt) }
                                    } else {
                                        for idx in 0..<appsBuf.count { evalApp(idx, needlePtr: ptr, needleCount: cnt) }
                                    }
                                }
                            } else {
                                if let candidateApps {
                                    for idx in candidateApps { evalApp(Int(idx), needlePtr: nil, needleCount: 0) }
                                } else {
                                    for idx in 0..<appsBuf.count { evalApp(idx, needlePtr: nil, needleCount: 0) }
                                }
                            }
                        }
                    }
                }
            }
        }

        if !flatWords.isEmpty {
            let wBytesArr = words?.bytes ?? []
            let wLen = wBytesArr.count
            let wCount = wLen - 1
            let wMask = words?.charMask ?? 0
            let canMatchWords = wCount >= minWordLength
            if canMatchWords || !aliasedWordIndices.isEmpty {
                let qEmpty = query.isEmpty
                let qMask = query.charMask
                let qASCII = query.ascii
                wordBytes.withUnsafeBytes { rawWBuf in
                    let wBase = rawWBuf.baseAddress
                    wBytesArr.withUnsafeBytes { rawNeedle in
                        let wNeedle = rawNeedle.baseAddress
                        flatWords.withUnsafeBufferPointer { wordsBuf in
                            @inline(__always)
                            func aliasScore(_ w: FlatWord) -> Int? {
                                guard w.aliasCount > 0 else { return nil }
                                var best: Int?
                                let start = Int(w.aliasStart)
                                let end = start + Int(w.aliasCount)
                                fuzzyBytes.withUnsafeBufferPointer { bytesBuf in
                                    fuzzyBonus.withUnsafeBufferPointer { bonusBuf in
                                        for ai in start..<end {
                                            let f = fuzzyAliases[ai]
                                            let s: Int?
                                            if qEmpty {
                                                s = 0
                                            } else if f.fallbackIndex >= 0 {
                                                s = FuzzyMatcher.match(query: query.raw, in: fallbackStrings[Int(f.fallbackIndex)])?.score
                                            } else if (f.charMask & qMask) == qMask, let qASCII {
                                                s = qASCII.withUnsafeBufferPointer { nb in
                                                    FuzzyCandidate.scoreASCII(
                                                        bytes: bytesBuf.baseAddress!.advanced(by: Int(f.offset)),
                                                        bonus: bonusBuf.baseAddress!.advanced(by: Int(f.offset)),
                                                        count: Int(f.count),
                                                        needle: nb.baseAddress!,
                                                        needleCount: nb.count
                                                    )
                                                }
                                            } else {
                                                s = nil
                                            }
                                            if let s {
                                                let boosted = s + LauncherModel.aliasBonus
                                                best = best.map { max($0, boosted) } ?? boosted
                                            }
                                        }
                                    }
                                }
                                return best
                            }

                            @inline(__always)
                            func evalWord(_ idx: Int) {
                                let w = wordsBuf[idx]
                                var best: Int?
                                if wCount >= Int(w.minLen), (w.charMask & wMask) == wMask, let wBase, let wNeedle {
                                    best = WordCandidate.scoreFlat(
                                        base: wBase,
                                        titleOffset: Int(w.titleOffset),
                                        titleLen: Int(w.titleLen),
                                        kwOffset: Int(w.kwOffset),
                                        kwLen: Int(w.kwLen),
                                        isCommand: (w.flags & 1) != 0,
                                        isEmoji: (w.flags & 2) != 0,
                                        weight: w.weight,
                                        needle: wNeedle,
                                        needleLen: wLen
                                    )
                                }
                                if w.aliasCount > 0, let aScore = aliasScore(w) {
                                    best = best.map { max($0, aScore) } ?? aScore
                                }
                                guard let fuzzy = best else { return }
                                outMatchedWords.append(Int32(idx))
                                let mult = hasMult ? frecencyMult[Int(w.entryIndex)] : 1.0
                                scored.append(ScoredIndex(order: w.entryIndex + orderOffset, score: Double(fuzzy) * mult))
                            }

                            if !canMatchWords {
                                for idx in aliasedWordIndices { evalWord(Int(idx)) }
                            } else if !emojiPrefixes.isEmpty, wLen >= 2 {
                                let key = UInt16(wBytesArr[1]) << 8 | (wLen > 2 ? UInt16(wBytesArr[2]) : 0)
                                let hits = emojiPrefixes[key] ?? []
                                let indices = candidateWords.flatMap { $0.count < hits.count ? $0 : nil } ?? hits
                                for idx in indices { evalWord(Int(idx)) }
                            } else if let candidateWords, aliasedWordIndices.isEmpty {
                                for idx in candidateWords { evalWord(Int(idx)) }
                            } else {
                                for idx in 0..<wordsBuf.count { evalWord(idx) }
                            }
                        }
                    }
                }
            }
        }

        if !textMeta.isEmpty {
            let needle = text ?? []
            let needleCount = needle.count
            textBuffer.withUnsafeBytes { rawBuf in
                let base = rawBuf.baseAddress
                needle.withUnsafeBytes { rawNeedle in
                    let pattern = rawNeedle.baseAddress
                    for m in textMeta {
                        let matched: Bool
                        if needleCount == 0 {
                            matched = true
                        } else if needleCount <= Int(m.count), let base, let pattern {
                            matched = memmem(base.advanced(by: Int(m.offset)), Int(m.count), pattern, needleCount) != nil
                        } else {
                            matched = false
                        }
                        guard matched else { continue }
                        let mult = hasMult ? frecencyMult[Int(m.entryIndex)] : 1.0
                        scored.append(ScoredIndex(order: m.entryIndex + orderOffset, score: mult))
                    }
                }
            }
        }
    }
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
    private var baseFrecencyMult: [Double] = []
    private var menu = SearchIndex(menuItems: [], aliases: [:])
    private var menuFrecency: [Double] = []
    private var menuFrecencyMult: [Double] = []
    /// Defers building the scope's search index until the user actually types a query.
    private var pendingMenuItems: [AppEntry]?
    private var query: String?
    private var results: [AppEntry] = []
    private var emptyResults: [AppEntry]?
    private var scoredBuffer: [SearchIndex.ScoredIndex] = []
    private var lastTextNeedle: [UInt8]?
    private var lastTextIndices: [Int]?
    private var lastASCIIQuery: [UInt8]?
    private var lastWordBytes: [UInt8]?
    private var lastMatchedBaseApps: [Int32] = []
    private var lastMatchedBaseWords: [Int32] = []
    private var lastMatchedMenuApps: [Int32] = []
    private var lastMatchedMenuWords: [Int32] = []
    private var hasNarrowHistory = false
    private var scratchBaseApps: [Int32] = []
    private var scratchBaseWords: [Int32] = []
    private var scratchMenuApps: [Int32] = []
    private var scratchMenuWords: [Int32] = []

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
                recomputeResults(for: newQuery, menuItems: input!.menuItems, now: now)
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
            hasNarrowHistory = false
        }
        let deferMenuIndex = base.apps.isEmpty && new.aliases.isEmpty && newQuery.isEmpty && !new.menuItems.isEmpty
        if menuChanged {
            lastTextNeedle = nil
            lastTextIndices = nil
            hasNarrowHistory = false
            if deferMenuIndex {
                menu = SearchIndex(menuItems: [], aliases: [:])
                menuFrecency = []
                menuFrecencyMult = []
                pendingMenuItems = new.menuItems
            } else {
                pendingMenuItems = nil
                menu = SearchIndex(menuItems: new.menuItems, aliases: new.aliases)
            }
        }
        if baseChanged || (statsChanged && base.hasStatKeys) {
            let (f, m) = Self.frecency(base, stats: new.stats, now: now)
            baseFrecency = f
            baseFrecencyMult = m
        }
        if pendingMenuItems == nil, menuChanged || (statsChanged && menu.hasStatKeys) {
            let (f, m) = Self.frecency(menu, stats: new.stats, now: now)
            menuFrecency = f
            menuFrecencyMult = m
        }
        let menuHasPotentialStats = pendingMenuItems != nil && !new.stats.isEmpty
        if baseChanged || menuChanged || (statsChanged && (base.hasStatKeys || menu.hasStatKeys || menuHasPotentialStats)) {
            input = new
            minute = newMinute
            query = nil
            emptyResults = nil
        } else if statsChanged {
            input = new
            minute = newMinute
        }
        if query != newQuery {
            recomputeResults(for: newQuery, menuItems: new.menuItems, now: now)
        }
        return results
    }

    private mutating func materializePendingMenuIfNeeded(now: Date) {
        guard let pending = pendingMenuItems else { return }
        pendingMenuItems = nil
        let aliases = input?.aliases ?? [:]
        menu = SearchIndex(menuItems: pending, aliases: aliases)
        if menu.hasStatKeys, let stats = input?.stats, !stats.isEmpty {
            let (f, m) = Self.frecency(menu, stats: stats, now: now)
            menuFrecency = f
            menuFrecencyMult = m
        } else {
            menuFrecency = []
            menuFrecencyMult = []
        }
    }

    private mutating func recomputeResults(for newQuery: String, menuItems: [AppEntry], now: Date) {
        if newQuery.isEmpty, let pending = pendingMenuItems, base.apps.isEmpty {
            if let cached = emptyResults {
                results = cached
                query = newQuery
                return
            }
            let stats = input?.stats ?? [:]
            var hasAnyNeedsQuery = false
            var boosted: [(index: Int, score: Double)] = []
            if stats.isEmpty {
                for item in pending where item.needsQuery {
                    hasAnyNeedsQuery = true
                    break
                }
            } else {
                for (index, item) in pending.enumerated() {
                    if item.needsQuery {
                        hasAnyNeedsQuery = true
                    } else if let key = item.statKey, let stat = stats[key] {
                        let f = Frecency.score(stat: stat, now: now)
                        if f > 0 { boosted.append((index, f)) }
                    }
                }
            }
            if !hasAnyNeedsQuery && boosted.isEmpty {
                emptyResults = pending
                results = pending
            } else if boosted.isEmpty {
                let filtered = pending.filter { !$0.needsQuery }
                emptyResults = filtered
                results = filtered
            } else {
                boosted.sort { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
                let boostedSet = Set(boosted.map(\.index))
                var out: [AppEntry] = []
                out.reserveCapacity(pending.count)
                for b in boosted { out.append(pending[b.index]) }
                for (index, item) in pending.enumerated() where !item.needsQuery && !boostedSet.contains(index) {
                    out.append(item)
                }
                emptyResults = out
                results = out
            }
            query = newQuery
            return
        }

        if pendingMenuItems != nil {
            materializePendingMenuIfNeeded(now: now)
        }
        if base.apps.isEmpty && menu.isPureText {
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
            query = newQuery
            return
        }

        if newQuery.isEmpty {
            if let cached = emptyResults {
                results = cached
                query = newQuery
                return
            }
            scoredBuffer.removeAll(keepingCapacity: true)
            let baseCount = Int32(base.apps.count)
            if !base.apps.isEmpty {
                base.appendEmpty(frecency: baseFrecency, orderOffset: 0, into: &scoredBuffer)
            }
            if !menu.apps.isEmpty {
                menu.appendEmpty(frecency: menuFrecency, orderOffset: baseCount, into: &scoredBuffer)
            }
            scoredBuffer.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
            var out: [AppEntry] = []
            out.reserveCapacity(scoredBuffer.count)
            for item in scoredBuffer {
                let idx = Int(item.order)
                out.append(idx < baseCount ? base.apps[idx] : menu.apps[idx - Int(baseCount)])
            }
            emptyResults = out
            results = out
            query = newQuery
            return
        }

        let needFuzzy = !base.fuzzyApps.isEmpty || !menu.fuzzyApps.isEmpty
            || !base.aliasedWordIndices.isEmpty || !menu.aliasedWordIndices.isEmpty
        let parsedQuery = needFuzzy ? FuzzyQuery(newQuery) : FuzzyQuery("")
        let needWords = !base.flatWords.isEmpty || !menu.flatWords.isEmpty
        let minPossibleWord = min(base.minWordLength, menu.minWordLength)
        let asciiLen = needFuzzy ? parsedQuery.ascii?.count : nil
        let parsedWords: WordQuery? = (needWords && (asciiLen == nil || asciiLen! >= minPossibleWord)) ? WordQuery(newQuery) : nil
        let needText = !base.textMeta.isEmpty || !menu.textMeta.isEmpty
        let parsedText: [UInt8]? = needText ? SearchIndex.lowercasedTrimmedUTF8(newQuery) : nil

        let canNarrowApps: Bool
        if hasNarrowHistory, let prev = lastASCIIQuery, !prev.isEmpty, let cur = parsedQuery.ascii,
           cur.count >= prev.count, cur.starts(with: prev) {
            canNarrowApps = true
        } else {
            canNarrowApps = false
        }

        let canNarrowBaseWords: Bool
        if hasNarrowHistory, let prevW = lastWordBytes, prevW.count - 1 >= max(1, base.maxWordMinLength),
           let curW = parsedWords?.bytes, curW.count >= prevW.count, curW.starts(with: prevW) {
            canNarrowBaseWords = true
        } else {
            canNarrowBaseWords = false
        }

        let canNarrowMenuWords: Bool
        if hasNarrowHistory, let prevW = lastWordBytes, prevW.count - 1 >= max(1, menu.maxWordMinLength),
           let curW = parsedWords?.bytes, curW.count >= prevW.count, curW.starts(with: prevW) {
            canNarrowMenuWords = true
        } else {
            canNarrowMenuWords = false
        }

        scoredBuffer.removeAll(keepingCapacity: true)
        scratchBaseApps.removeAll(keepingCapacity: true)
        scratchBaseWords.removeAll(keepingCapacity: true)
        scratchMenuApps.removeAll(keepingCapacity: true)
        scratchMenuWords.removeAll(keepingCapacity: true)

        let baseCount = Int32(base.apps.count)
        if !base.apps.isEmpty {
            base.appendScored(
                query: parsedQuery, words: parsedWords, text: parsedText,
                frecencyMult: baseFrecencyMult, orderOffset: 0,
                candidateApps: canNarrowApps ? lastMatchedBaseApps : nil,
                candidateWords: canNarrowBaseWords ? lastMatchedBaseWords : nil,
                outMatchedApps: &scratchBaseApps,
                outMatchedWords: &scratchBaseWords,
                into: &scoredBuffer
            )
        }
        if !menu.apps.isEmpty {
            menu.appendScored(
                query: parsedQuery, words: parsedWords, text: parsedText,
                frecencyMult: menuFrecencyMult, orderOffset: baseCount,
                candidateApps: canNarrowApps ? lastMatchedMenuApps : nil,
                candidateWords: canNarrowMenuWords ? lastMatchedMenuWords : nil,
                outMatchedApps: &scratchMenuApps,
                outMatchedWords: &scratchMenuWords,
                into: &scoredBuffer
            )
        }

        scoredBuffer.sort { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
        var out: [AppEntry] = []
        out.reserveCapacity(scoredBuffer.count)
        for item in scoredBuffer {
            let idx = Int(item.order)
            out.append(idx < baseCount ? base.apps[idx] : menu.apps[idx - Int(baseCount)])
        }

        swap(&lastMatchedBaseApps, &scratchBaseApps)
        swap(&lastMatchedBaseWords, &scratchBaseWords)
        swap(&lastMatchedMenuApps, &scratchMenuApps)
        swap(&lastMatchedMenuWords, &scratchMenuWords)
        lastASCIIQuery = parsedQuery.ascii
        lastWordBytes = parsedWords?.bytes
        hasNarrowHistory = true

        results = out
        query = newQuery
    }

    private static func frecency(_ index: SearchIndex, stats: [String: LaunchStat], now: Date) -> ([Double], [Double]) {
        guard index.hasStatKeys, !stats.isEmpty else { return ([], []) }
        var raw: [Double] = []
        var mult: [Double] = []
        raw.reserveCapacity(index.apps.count)
        mult.reserveCapacity(index.apps.count)
        for app in index.apps {
            if let key = app.statKey, let stat = stats[key] {
                let f = Frecency.score(stat: stat, now: now)
                raw.append(f)
                mult.append(1.0 + LauncherModel.frecencyWeight * (f / (f + LauncherModel.frecencySaturation)))
            } else {
                raw.append(0)
                mult.append(1.0)
            }
        }
        return (raw, mult)
    }
}
