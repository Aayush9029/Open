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
    @ObservationIgnored @Shared(.hasRequestedMenuAccess) private var hasRequestedMenuAccess: Bool = false
    @ObservationIgnored @Shared(.includeSystemApps) public var includeSystemApps: Bool = true

    /// Updates the selection in the same transaction, so a keystroke costs one view update, not two.
    public var searchText = "" {
        didSet { if searchText != oldValue { searchChanged() } }
    }
    public var selection: AppEntry? {
        didSet { if hasSelection != (selection != nil) { hasSelection = selection != nil } }
    }

    /// Changes only when a selection appears or disappears, for views that don't care which app it is.
    public private(set) var hasSelection = false
    public var isReindexing = false
    public private(set) var settingsIndex: [AppEntry] = []
    /// Commands of the app in use, read again each time the panel opens.
    public private(set) var menuItems: [AppEntry] = []
    public private(set) var canSearchMenuItems = false
    @ObservationIgnored private var menuScan: Task<Void, Never>?
    public var launchAtLoginEnabled = false

    @ObservationIgnored @Dependency(\.appIndexClient) private var appIndexClient
    @ObservationIgnored @Dependency(\.settingsIndexClient) private var settingsIndexClient
    @ObservationIgnored @Dependency(\.menuItemClient) private var menuItemClient
    @ObservationIgnored @Dependency(\.appLauncherClient) private var appLauncherClient
    @ObservationIgnored @Dependency(\.windowClient) private var windowClient
    @ObservationIgnored @Dependency(\.loginItemClient) private var loginItemClient
    @ObservationIgnored @Dependency(\.date) private var date

    public init() {}

    /// Weight of the frecency boost applied on top of a fuzzy match. Kept below 1 so a
    /// clearly better text match can never be buried by a frequently-used weaker match.
    nonisolated static let frecencyWeight = 0.8
    /// Saturation constant for the frecency boost: `f / (f + k)` maps any frecency into
    /// `[0, 1)`, so an app launched 1000 times can't dominate purely on frequency.
    nonisolated static let frecencySaturation = 3.0
    /// Flat bonus added to a query→alias match so user-defined aliases outrank incidental name hits.
    nonisolated static let aliasBonus = 50
    private static let safariBundleID = "com.apple.Safari"
    private static let safariAppURL = URL(filePath: "/System/Cryptexes/App/System/Applications/Safari.app")

    @ObservationIgnored private var searchCache = SearchCache()

    public var filteredApps: [AppEntry] {
        searchCache.results(
            query: searchText,
            input: .init(
                apps: appIndex, settings: settingsIndex, menuItems: menuItems,
                aliases: appAliases, hidden: hiddenApps, stats: launchStats
            ),
            now: date.now
        )
    }

    nonisolated static func rankedScore(fuzzy: Int, frecency: Double) -> Double {
        let boost = frecency / (frecency + frecencySaturation)
        return Double(fuzzy) * (1 + frecencyWeight * boost)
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
        settingsIndex = await settingsIndexClient.scan()
        refreshMenuItemAccess()
        if !hasRequestedMenuAccess {
            $hasRequestedMenuAccess.withLock { $0 = true }
            if !canSearchMenuItems { menuItemClient.requestAccess() }
        }
    }

    public func searchChanged() {
        let first = filteredApps.first
        if selection != first { selection = first }
    }

    public func moveSelection(by offset: Int) {
        let apps = filteredApps
        guard !apps.isEmpty else {
            selection = nil
            return
        }
        guard let current = selection, let index = apps.firstIndex(where: { $0.id == current.id }) else {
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
        if app.menuItem != nil {
            Task { [menuItemClient] in await menuItemClient.perform(app.id) }
        } else {
            Task { [appLauncherClient] in await appLauncherClient.launch(app) }
        }
        hide()
    }

    public func revealInFinder(_ app: AppEntry) {
        guard app.isApp else { return }
        appLauncherClient.revealInFinder(app.url)
        hide()
    }

    public func toggle() {
        if windowClient.isVisible() {
            hide()
        } else {
            resetSearch()
            show()
        }
    }

    public func show() {
        scanMenuItems()
        windowClient.reposition()
        windowClient.show()
    }

    public func hide() {
        windowClient.hide()
    }

    /// Resets while the panel is hidden so the next hot key press shows an already laid out list.
    public func panelDidClose() {
        menuScan?.cancel()
        menuItems = []
        resetSearch()
        Task { await reindex() }
    }

    private func resetSearch() {
        if !searchText.isEmpty { searchText = "" }
        let first = filteredApps.first
        if selection != first { selection = first }
    }

    public func reindex() async {
        guard !isReindexing else { return }
        isReindexing = true
        defer { isReindexing = false }
        let scanned = await appIndexClient.scan(includeSystemApps: includeSystemApps)
        if appIndex != scanned { $appIndex.withLock { $0 = scanned } }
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

    /// Menu items can't be hidden: Settings could only list them while their app is in use.
    public func hideFromSearch(_ app: AppEntry) {
        guard app.menuItem == nil, let bundleID = app.bundleID else { return }
        $hiddenApps.withLock { _ = $0.insert(bundleID) }
        if selection == app { selection = filteredApps.first }
    }

    public func unhide(_ bundleID: String) {
        $hiddenApps.withLock { _ = $0.remove(bundleID) }
    }

    /// Hidden apps resolved against the index, for the settings grid.
    public var hiddenAppEntries: [AppEntry] {
        (Array(appIndex) + settingsIndex)
            .filter { app in app.bundleID.map(hiddenApps.contains) ?? false }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func refreshMenuItemAccess() {
        canSearchMenuItems = menuItemClient.isTrusted()
    }

    public func requestMenuItemAccess() {
        menuItemClient.requestAccess()
    }

    private func scanMenuItems() {
        menuScan?.cancel()
        menuScan = Task { [menuItemClient] in
            let items = await menuItemClient.scan()
            guard !Task.isCancelled, menuItems != items else { return }
            let hadSelection = selection != nil
            menuItems = items
            if !hadSelection || !filteredApps.contains(where: { $0.id == selection?.id }) { searchChanged() }
        }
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
