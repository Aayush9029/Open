import Dependencies
import Foundation
import IdentifiedCollections
import IssueReporting
import Observation
import Sharing

@MainActor
@Observable
public final class LauncherModel {
    @ObservationIgnored @Shared(.appIndex) public var appIndex: IdentifiedArrayOf<AppEntry> = []
    @ObservationIgnored @Shared(.launchStats) public var launchStats: [String: LaunchStat] = [:]
    @ObservationIgnored @Shared(.appAliases) public var appAliases: [String: [String]] = [:]
    @ObservationIgnored @Shared(.hiddenApps) public var hiddenApps: Set<String> = []
    @ObservationIgnored @Shared(.hasLaunchedBefore) public var hasLaunchedBefore: Bool = false
    @ObservationIgnored @Shared(.includeSystemApps) public var includeSystemApps: Bool = true

    public var searchText = ""
    public var selection: AppEntry?
    public var isReindexing = false
    public var launchAtLoginEnabled = false

    @ObservationIgnored @Dependency(\.appIndexClient) private var appIndexClient
    @ObservationIgnored @Dependency(\.appLauncherClient) private var appLauncherClient
    @ObservationIgnored @Dependency(\.windowClient) private var windowClient
    @ObservationIgnored @Dependency(\.loginItemClient) private var loginItemClient
    @ObservationIgnored @Dependency(\.date) private var date

    public init() {}

    /// Weight of the frecency boost applied on top of a fuzzy match. Kept below 1 so a
    /// clearly better text match can never be buried by a frequently-used weaker match.
    static let frecencyWeight = 0.8
    /// Saturation constant for the frecency boost: `f / (f + k)` maps any frecency into
    /// `[0, 1)`, so an app launched 1000 times can't dominate purely on frequency.
    static let frecencySaturation = 3.0
    /// Flat bonus added to a query→alias match so user-defined aliases outrank incidental name hits.
    static let aliasBonus = 50
    private static let safariBundleID = "com.apple.Safari"
    private static let safariAppURL = URL(filePath: "/System/Cryptexes/App/System/Applications/Safari.app")

    public var filteredApps: [AppEntry] {
        let now = date.now
        let hidden = hiddenApps
        let apps = Array(appIndex).filter { app in
            guard let bundleID = app.bundleID else { return true }
            return !hidden.contains(bundleID)
        }
        guard !searchText.isEmpty else {
            return apps.sorted { lhs, rhs in
                let left = frecencyScore(lhs, now)
                let right = frecencyScore(rhs, now)
                if left != right { return left > right }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
        return apps
            .compactMap { app -> (app: AppEntry, score: Double)? in
                guard let fuzzy = bestMatchScore(for: app, query: searchText) else { return nil }
                return (app, rankedScore(app, fuzzy: fuzzy, now: now))
            }
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.app.name.localizedCaseInsensitiveCompare(rhs.app.name) == .orderedAscending
            }
            .map(\.app)
    }

    /// Best fuzzy score for an app against its display name and any user aliases. Aliases carry a
    /// bonus so an explicitly-set alias reliably surfaces its app even when the name doesn't match.
    func bestMatchScore(for app: AppEntry, query: String) -> Int? {
        var best = FuzzyMatcher.match(query: query, in: app.name)?.score
        for alias in aliases(for: app) {
            guard let match = FuzzyMatcher.match(query: query, in: alias) else { continue }
            best = Swift.max(best ?? Int.min, match.score + Self.aliasBonus)
        }
        return best
    }

    func frecencyScore(_ app: AppEntry, _ now: Date) -> Double {
        guard let bundleID = app.bundleID, let stat = launchStats[bundleID] else { return 0 }
        return Frecency.score(stat: stat, now: now)
    }

    func rankedScore(_ app: AppEntry, fuzzy: Int, now: Date) -> Double {
        let frecency = frecencyScore(app, now)
        let boost = frecency / (frecency + Self.frecencySaturation)
        return Double(fuzzy) * (1 + Self.frecencyWeight * boost)
    }

    public func task() async {
        launchAtLoginEnabled = loginItemClient.isEnabled()
        if appIndex.isEmpty || needsAppIndexRepair {
            await reindex()
        }
        if selection == nil { selection = filteredApps.first }
        if !hasLaunchedBefore {
            $hasLaunchedBefore.withLock { $0 = true }
            show()
        }
    }

    public func searchChanged() {
        selection = filteredApps.first
    }

    public func moveSelection(by offset: Int) {
        let apps = filteredApps
        guard !apps.isEmpty else {
            selection = nil
            return
        }
        guard let current = selection, let index = apps.firstIndex(of: current) else {
            selection = apps.first
            return
        }
        let next = (index + offset + apps.count) % apps.count
        selection = apps[next]
    }

    public func submit(_ app: AppEntry) {
        launch(app)
    }

    public func submitSelected() {
        guard let selection else { return }
        submit(selection)
    }

    /// The alias that caused an app to appear for the current query, if its display name didn't
    /// match — surfaced as a row subtitle so results never look arbitrary.
    public func matchedAlias(for app: AppEntry, query: String) -> String? {
        guard !query.isEmpty, FuzzyMatcher.match(query: query, in: app.name) == nil else { return nil }
        return aliases(for: app).first { FuzzyMatcher.match(query: query, in: $0) != nil }
    }

    public func launch(_ app: AppEntry) {
        recordLaunch(app)
        let client = appLauncherClient
        Task { await client.launch(app) }
        hide()
    }

    public func revealInFinder(_ app: AppEntry) {
        appLauncherClient.revealInFinder(app.url)
        hide()
    }

    public func toggle() {
        if windowClient.isVisible() {
            hide()
        } else {
            searchText = ""
            selection = filteredApps.first
            show()
        }
    }

    public func show() {
        windowClient.reposition()
        windowClient.show()
    }

    public func hide() {
        windowClient.hide()
    }

    public func panelDidClose() {
        Task { await reindex() }
    }

    public func reindex() async {
        guard !isReindexing else { return }
        isReindexing = true
        defer { isReindexing = false }
        let scanned = await appIndexClient.scan(includeSystemApps: includeSystemApps)
        $appIndex.withLock { $0 = scanned }
        if selection == nil { selection = filteredApps.first }
    }

    public func setIncludeSystemApps(_ include: Bool) {
        $includeSystemApps.withLock { $0 = include }
        Task { await reindex() }
    }

    public func aliases(for app: AppEntry) -> [String] {
        guard let bundleID = app.bundleID else { return [] }
        return appAliases[bundleID] ?? []
    }

    public func addAlias(_ alias: String, to app: AppEntry) {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty, let bundleID = app.bundleID else { return }
        $appAliases.withLock { aliases in
            var list = aliases[bundleID] ?? []
            guard !list.contains(trimmed) else { return }
            list.append(trimmed)
            aliases[bundleID] = list
        }
    }

    public func removeAlias(_ alias: String, from app: AppEntry) {
        guard let bundleID = app.bundleID else { return }
        $appAliases.withLock { aliases in
            aliases[bundleID]?.removeAll { $0 == alias }
            if aliases[bundleID]?.isEmpty == true { aliases[bundleID] = nil }
        }
    }

    public func hideFromSearch(_ app: AppEntry) {
        guard let bundleID = app.bundleID else { return }
        $hiddenApps.withLock { _ = $0.insert(bundleID) }
        if selection == app { selection = filteredApps.first }
    }

    public func unhide(_ bundleID: String) {
        $hiddenApps.withLock { _ = $0.remove(bundleID) }
    }

    /// Hidden apps resolved against the index, for the settings grid.
    public var hiddenAppEntries: [AppEntry] {
        appIndex
            .filter { app in app.bundleID.map(hiddenApps.contains) ?? false }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func refreshLoginState() {
        launchAtLoginEnabled = loginItemClient.isEnabled()
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try loginItemClient.setEnabled(enabled)
            launchAtLoginEnabled = enabled
        } catch {
            reportIssue("Failed to update login item: \(error.localizedDescription)")
        }
    }

    private func recordLaunch(_ app: AppEntry) {
        guard let bundleID = app.bundleID else { return }
        let now = date.now
        $launchStats.withLock { stats in
            var stat = stats[bundleID] ?? LaunchStat()
            stat.record(at: now)
            stats[bundleID] = stat
        }
    }

    private var needsAppIndexRepair: Bool {
        appIndex[id: AppEntry.ID(rawValue: Self.safariBundleID)] == nil
            && FileManager.default.fileExists(atPath: Self.safariAppURL.path)
    }
}
