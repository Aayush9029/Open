import Foundation
import IdentifiedCollections

/// Precomputed matching data for the visible apps, held in localized name order so a tie
/// between equal scores is an integer comparison instead of a localized string comparison.
struct SearchIndex {
    struct Entry {
        let app: AppEntry
        let name: FuzzyCandidate
        let aliases: [FuzzyCandidate]
    }

    let entries: [Entry]

    init(apps: IdentifiedArrayOf<AppEntry>, aliases: [String: [String]], hidden: Set<String>) {
        entries = apps
            .filter { app in app.bundleID.map { !hidden.contains($0) } ?? true }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { app in
                Entry(
                    app: app,
                    name: FuzzyCandidate(app.name),
                    aliases: (app.bundleID.flatMap { aliases[$0] } ?? []).map(FuzzyCandidate.init)
                )
            }
    }

    func ranked(query rawQuery: String, frecency: [Double]) -> [AppEntry] {
        guard !rawQuery.isEmpty else {
            return order(entries.indices.map { ($0, frecency[$0]) })
        }
        let query = FuzzyQuery(rawQuery)
        var scored: [(index: Int, score: Double)] = []
        scored.reserveCapacity(entries.count)
        for (index, entry) in entries.enumerated() {
            guard let fuzzy = Self.bestScore(for: entry, query: query) else { continue }
            scored.append((index, LauncherModel.rankedScore(fuzzy: fuzzy, frecency: frecency[index])))
        }
        return order(scored)
    }

    private static func bestScore(for entry: Entry, query: FuzzyQuery) -> Int? {
        var best = entry.name.score(query)
        for alias in entry.aliases {
            guard let score = alias.score(query) else { continue }
            best = max(best ?? Int.min, score + LauncherModel.aliasBonus)
        }
        return best
    }

    private func order(_ scored: [(index: Int, score: Double)]) -> [AppEntry] {
        scored
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.index < $1.index }
            .map { entries[$0.index].app }
    }
}

/// Memoizes ranking across the many reads one keystroke causes. Each layer is rebuilt only when
/// its inputs change; comparing an unchanged copy-on-write collection is a pointer check.
struct SearchCache {
    private struct IndexKey: Equatable {
        let apps: IdentifiedArrayOf<AppEntry>
        let aliases: [String: [String]]
        let hidden: Set<String>
    }

    private struct FrecencyKey: Equatable {
        let stats: [String: LaunchStat]
        let minute: Int
    }

    private var indexKey: IndexKey?
    private var index = SearchIndex(apps: [], aliases: [:], hidden: [])
    private var frecencyKey: FrecencyKey?
    private var frecency: [Double] = []
    private var query: String?
    private var results: [AppEntry] = []

    mutating func results(
        query newQuery: String,
        apps: IdentifiedArrayOf<AppEntry>,
        aliases: [String: [String]],
        hidden: Set<String>,
        stats: [String: LaunchStat],
        now: Date
    ) -> [AppEntry] {
        let newIndexKey = IndexKey(apps: apps, aliases: aliases, hidden: hidden)
        if newIndexKey != indexKey {
            index = SearchIndex(apps: apps, aliases: aliases, hidden: hidden)
            indexKey = newIndexKey
            frecencyKey = nil
        }
        let newFrecencyKey = FrecencyKey(stats: stats, minute: Int(now.timeIntervalSince1970 / 60))
        if newFrecencyKey != frecencyKey {
            frecency = index.entries.map { entry in
                guard let bundleID = entry.app.bundleID, let stat = stats[bundleID] else { return 0 }
                return Frecency.score(stat: stat, now: now)
            }
            frecencyKey = newFrecencyKey
            query = nil
        }
        if query != newQuery {
            results = index.ranked(query: newQuery, frecency: frecency)
            query = newQuery
        }
        return results
    }
}
