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

    enum Name {
        case app(FuzzyCandidate)
        case words(WordCandidate)
        /// Lowercased text that matches anywhere, punctuation included, and stays in its own order.
        case text([UInt8])
    }

    let entries: [Entry]

    init(apps: IdentifiedArrayOf<AppEntry>, settings: [AppEntry], aliases: [String: [String]], hidden: Set<String>) {
        entries = (Array(apps) + settings)
            .filter { app in app.bundleID.map { !hidden.contains($0) } ?? true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { Self.entry($0, aliases: aliases) }
    }

    /// Keeps menu order, which is meaningful and avoids sorting every time the panel opens.
    init(menuItems: [AppEntry], aliases: [String: [String]]) {
        entries = menuItems.map { Self.entry($0, aliases: aliases) }
    }

    private static func entry(_ app: AppEntry, aliases: [String: [String]]) -> Entry {
        let name: Name = if let setting = app.setting {
            .words(WordCandidate(name: app.name, setting: setting))
        } else if let menuItem = app.menuItem {
            .words(WordCandidate(name: app.name, menuItem: menuItem))
        } else if let command = app.command {
            .words(WordCandidate(name: app.name, command: command))
        } else if let snippet = app.snippet {
            snippet.kind == .emoji
                ? .words(WordCandidate(emoji: app.name, keywords: snippet.keywords))
                : .text(Array(snippet.text.lowercased().utf8))
        } else if let item = app.item {
            .text(Array("\(app.name) \(item.detail ?? "")".lowercased().utf8))
        } else {
            .app(FuzzyCandidate(app.name))
        }
        return Entry(app: app, name: name, aliases: (app.bundleID.flatMap { aliases[$0] } ?? []).map(FuzzyCandidate.init))
    }

    /// Only apps appear for an empty query; settings, commands and menu items wait until something is
    /// typed. The list of a scope starts out complete.
    func scored(query rawQuery: String, frecency: [Double]) -> [Scored] {
        guard !rawQuery.isEmpty else {
            return entries.indices.filter { !entries[$0].app.needsQuery }.map { (entries[$0].app, frecency[$0], $0) }
        }
        let query = FuzzyQuery(rawQuery)
        let words = WordCandidate.words(rawQuery)
        let text = Array(rawQuery.trimmingCharacters(in: .whitespaces).lowercased().utf8)
        var scored: [Scored] = []
        for (index, entry) in entries.enumerated() {
            guard let fuzzy = Self.bestScore(for: entry, query: query, words: words, text: text) else { continue }
            scored.append((entry.app, LauncherModel.rankedScore(fuzzy: fuzzy, frecency: frecency[index]), index))
        }
        return scored
    }

    typealias Scored = (app: AppEntry, score: Double, order: Int)

    private static func bestScore(for entry: Entry, query: FuzzyQuery, words: [UInt8], text: [UInt8]) -> Int? {
        var best = switch entry.name {
        case let .app(name): name.score(query)
        case let .words(candidate): candidate.score(words)
        case let .text(content): text.isEmpty || WordCandidate.find(text, in: content) != nil ? 1 : nil
        }
        for alias in entry.aliases {
            guard let score = alias.score(query) else { continue }
            best = max(best ?? Int.min, score + LauncherModel.aliasBonus)
        }
        return best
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
    private var base = SearchIndex(apps: [], settings: [], aliases: [:], hidden: [])
    private var baseFrecency: [Double] = []
    private var menu = SearchIndex(menuItems: [], aliases: [:])
    private var menuFrecency: [Double] = []
    private var query: String?
    private var results: [AppEntry] = []

    mutating func results(query newQuery: String, input new: Input, now: Date) -> [AppEntry] {
        let newMinute = Int(now.timeIntervalSince1970 / 60)
        let old = input
        let aliasesChanged = old?.aliases != new.aliases
        let baseChanged = aliasesChanged || old?.apps != new.apps
            || old?.commands != new.commands || old?.settings != new.settings || old?.hidden != new.hidden
        let menuChanged = aliasesChanged || old?.menuItems != new.menuItems
        let statsChanged = old?.stats != new.stats || minute != newMinute

        if baseChanged {
            base = SearchIndex(apps: new.apps, settings: new.commands + new.settings, aliases: new.aliases, hidden: new.hidden)
        }
        if menuChanged { menu = SearchIndex(menuItems: new.menuItems, aliases: new.aliases) }
        if baseChanged || statsChanged { baseFrecency = Self.frecency(base, stats: new.stats, now: now) }
        if menuChanged || statsChanged { menuFrecency = Self.frecency(menu, stats: new.stats, now: now) }
        if baseChanged || menuChanged || statsChanged {
            input = new
            minute = newMinute
            query = nil
        }
        if query != newQuery {
            let offset = base.entries.count
            let scored = base.scored(query: newQuery, frecency: baseFrecency)
                + menu.scored(query: newQuery, frecency: menuFrecency).map { ($0.app, $0.score, $0.order + offset) }
            results = scored
                .sorted { $0.score != $1.score ? $0.score > $1.score : $0.order < $1.order }
                .map(\.app)
            query = newQuery
        }
        return results
    }

    private static func frecency(_ index: SearchIndex, stats: [String: LaunchStat], now: Date) -> [Double] {
        index.entries.map { entry in
            guard let key = entry.app.statKey, let stat = stats[key] else { return 0 }
            return Frecency.score(stat: stat, now: now)
        }
    }
}
