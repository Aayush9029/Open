import Darwin
import Dependencies
import Foundation
import IdentifiedCollections
import IssueReporting
import Observation
import Sharing
import Synchronization

@MainActor
@Observable
public final class LauncherModel {
    @ObservationIgnored @Shared(.appIndex) public var appIndex
    @ObservationIgnored @Shared(.launchStats) public var launchStats
    @ObservationIgnored @Shared(.appAliases) public var appAliases
    @ObservationIgnored @Shared(.hiddenApps) public var hiddenApps
    @ObservationIgnored @Shared(.hasLaunchedBefore) public var hasLaunchedBefore
    @ObservationIgnored @Shared(.hasRequestedMenuAccess) private var hasRequestedMenuAccess
    @ObservationIgnored @Shared(.includeSystemApps) public var includeSystemApps

    @ObservationIgnored @Shared(.disabledCommandGroups) public var disabledCommandGroups: Set<String>
    @ObservationIgnored @Shared(.hasRequestedCalendarAccess) private var hasRequestedCalendarAccess: Bool
    @ObservationIgnored @Shared(.keepsClipboardHistory) public var keepsClipboardHistory: Bool

    /// Updates the selection in the same transaction, so a keystroke costs one view update, not two.
    public var searchText = "" {
        didSet {
            guard searchText != oldValue else { return }
            let wasBatching = isNotifyingBatch
            isNotifyingBatch = true
            if scope == .network { updateLookup() }
            calculation = scope == .root ? Calculator.entry(for: searchText) : nil
            searchChanged()
            isNotifyingBatch = wasBatching
            notifyObservers()
        }
    }
    public var selection: AppEntry? {
        didSet {
            let action = selection?.primaryAction
            if primaryAction != action { primaryAction = action }
            if pendingConfirmation != nil, pendingConfirmation != selection?.id { pendingConfirmation = nil }
            notifyObservers()
        }
    }

    /// The entry that acts only when it is submitted a second time.
    public private(set) var pendingConfirmation: AppEntry.ID? {
        didSet { if pendingConfirmation != oldValue { notifyObservers() } }
    }

    /// What Return does now. Changes much less often than the selection, for views that don't care which app it is.
    public private(set) var primaryAction: PrimaryAction?
    public private(set) var processSort = ProcessSort.cpu {
        didSet { if processSort != oldValue { notifyObservers() } }
    }
    public var isReindexing = false
    public private(set) var settingsIndex: [AppEntry] = [] {
        didSet { baseVersion &+= 1; notifyObservers() }
    }
    public private(set) var commands: [AppEntry] = [] {
        didSet { baseVersion &+= 1; notifyObservers() }
    }
    public private(set) var scope = Scope.root {
        didSet { if scope != oldValue { notifyObservers() } }
    }
    /// Entries of the open scope. Loaded when it opens and dropped with the panel to save memory.
    private var scopeItems: [AppEntry] = [] {
        didSet { scopeVersion &+= 1; notifyObservers() }
    }
    public private(set) var isScopeLoaded = false {
        didSet { if isScopeLoaded != oldValue { notifyObservers() } }
    }
    @ObservationIgnored private var calculation: AppEntry?
    /// The address or domain that the network list shows instead of this Mac's own address.
    private var lookupHost: String?
    @ObservationIgnored private var lookup: Task<Void, Never>?
    /// The event to show in the panel now.
    public private(set) var nextEvent: CalendarEvent?
    @ObservationIgnored private var eventScan: Task<Void, Never>?
    /// Commands of the app in use, read again each time the panel opens.
    public private(set) var menuItems: [AppEntry] = [] {
        didSet { menuVersion &+= 1; notifyObservers() }
    }
    public private(set) var canSearchMenuItems = false
    @ObservationIgnored private var menuScan: Task<Void, Never>?
    public var launchAtLoginEnabled = false

    @ObservationIgnored @Dependency(\.appIndexClient) private var appIndexClient
    @ObservationIgnored @Dependency(\.settingsIndexClient) private var settingsIndexClient
    @ObservationIgnored @Dependency(\.menuItemClient) private var menuItemClient
    @ObservationIgnored @Dependency(\.commandClient) private var commandClient
    @ObservationIgnored @Dependency(\.scopeClient) private var scopeClient
    @ObservationIgnored @Dependency(\.calendarClient) private var calendarClient
    @ObservationIgnored @Dependency(\.snippetClient) private var snippetClient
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
    @ObservationIgnored private var scopeCache = SearchCache()
    @ObservationIgnored private let sharedDirty = Atomic<Bool>(true)
    @ObservationIgnored private var cachedAppIndex: IdentifiedArrayOf<AppEntry> = []
    @ObservationIgnored private var cachedAppAliases: [String: [String]] = [:]
    @ObservationIgnored private var cachedHiddenApps: Set<String> = []
    @ObservationIgnored private var cachedLaunchStats: [String: LaunchStat] = [:]
    @ObservationIgnored private var sharedVersion = 0
    @ObservationIgnored private var aliasesVersionCounter = 0
    @ObservationIgnored private var baseVersion = 0
    @ObservationIgnored private var menuVersion = 0
    @ObservationIgnored private var scopeVersion = 0
    @ObservationIgnored private var isNotifyingBatch = false
    @ObservationIgnored private var lastReindexAt: Date?
    @ObservationIgnored private var nextObserverID = 0
    @ObservationIgnored private var observers: [(id: Int, handler: @MainActor () -> Void)] = []
    private var sharedChangeToken = 0 {
        didSet { notifyObservers() }
    }

    /// Registers a synchronous AppKit observer so typing and arrow keys update the search field
    /// and results list without marking ancestor `NSHostingView` dirty for layout.
    public func addObserver(_ handler: @escaping @MainActor () -> Void) -> Int {
        nextObserverID &+= 1
        let id = nextObserverID
        observers.append((id, handler))
        return id
    }

    public func removeObserver(_ id: Int) {
        observers.removeAll { $0.id == id }
    }

    private func batchObservers(_ body: () -> Void) {
        let wasBatching = isNotifyingBatch
        isNotifyingBatch = true
        body()
        isNotifyingBatch = wasBatching
        notifyObservers()
    }

    private func notifyObservers() {
        guard !isNotifyingBatch, !observers.isEmpty else { return }
        for entry in observers { entry.handler() }
    }

    public var aliasesVersion: Int {
        _ = sharedChangeToken
        refreshSharedIfNeeded()
        return aliasesVersionCounter
    }

    public var cachedAliases: [String: [String]] {
        _ = sharedChangeToken
        refreshSharedIfNeeded()
        return cachedAppAliases
    }

    nonisolated private func markSharedDirty() {
        sharedDirty.store(true, ordering: .releasing)
        Task { @MainActor [weak self] in
            self?.sharedChangeToken &+= 1
        }
    }

    @inline(__always)
    private func refreshSharedIfNeeded() {
        guard sharedDirty.exchange(false, ordering: .acquiringAndReleasing) else { return }
        let oldAliases = cachedAppAliases
        withObservationTracking {
            cachedAppIndex = appIndex
            cachedAppAliases = appAliases
            cachedHiddenApps = hiddenApps
            cachedLaunchStats = launchStats
        } onChange: { [weak self] in
            self?.markSharedDirty()
        }
        if cachedAppAliases != oldAliases { aliasesVersionCounter &+= 1 }
        sharedVersion &+= 1
    }

    public var filteredApps: [AppEntry] {
        let results = searchResults
        return calculation.map { [$0] + results } ?? results
    }

    private var searchResults: [AppEntry] {
        _ = sharedChangeToken
        refreshSharedIfNeeded()
        let now = date.now
        guard scope == .root else {
            let query = lookupHost == nil ? searchText : ""
            if query.isEmpty {
                if scope != .emoji || !cachedLaunchStats.keys.contains(where: { $0.hasPrefix("emoji:") }) {
                    return scopeItems
                }
            }
            if let fast = scopeCache.fastResults(query: query, baseVersion: 0, menuVersion: scopeVersion, sharedVersion: sharedVersion, now: now) {
                return fast
            }
            return scopeCache.results(
                query: query, baseVersion: 0, menuVersion: scopeVersion, sharedVersion: sharedVersion, now: now
            ) {
                .init(apps: [], commands: [], settings: [], menuItems: scopeItems, aliases: [:], hidden: [], stats: cachedLaunchStats)
            }
        }
        if let fast = searchCache.fastResults(query: searchText, baseVersion: baseVersion, menuVersion: menuVersion, sharedVersion: sharedVersion, now: now) {
            return fast
        }
        return searchCache.results(
            query: searchText, baseVersion: baseVersion, menuVersion: menuVersion, sharedVersion: sharedVersion, now: now
        ) {
            .init(
                apps: cachedAppIndex, commands: commands, settings: settingsIndex, menuItems: menuItems,
                aliases: cachedAppAliases, hidden: cachedHiddenApps, stats: cachedLaunchStats
            )
        }
    }

    nonisolated static func rankedScore(fuzzy: Int, frecency: Double) -> Double {
        let boost = frecency / (frecency + frecencySaturation)
        return Double(fuzzy) * (1 + frecencyWeight * boost)
    }

    public func task() async {
        launchAtLoginEnabled = loginItemClient.isEnabled()
        refreshCommands()
        snippetClient.recordClipboard(keepsClipboardHistory)
        if appIndex.isEmpty || needsAppIndexRepair {
            await reindex()
        } else {
            lastReindexAt = date.now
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
        if !hasRequestedCalendarAccess, !disabledCommandGroups.contains(CommandGroup.calendar.rawValue) {
            $hasRequestedCalendarAccess.withLock { $0 = true }
            await calendarClient.requestAccess()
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

    /// Moves up or down. In a grid this keeps the column and stops at the edges.
    public func moveSelection(rows: Int) {
        guard scope.columns > 1 else { return moveSelection(by: rows) }
        let items = filteredApps
        guard let index = items.firstIndex(where: { $0.id == selection?.id }) else {
            selection = items.first
            return
        }
        let next = index + rows * scope.columns
        if next >= items.count, index / scope.columns < (items.count - 1) / scope.columns {
            selection = items.last
        } else if items.indices.contains(next) {
            selection = items[next]
        }
    }

    public func submit(_ app: AppEntry) {
        launch(app)
    }

    public func submitSelected() {
        guard let selection else { return }
        submit(selection)
    }

    /// Skips the confirmation that `submitSelected` asks for, and ends the process at once.
    public func forceQuitSelected() -> Bool {
        guard let selection, case let .quit(pid)? = selection.item?.action else { return false }
        quit(selection, .forceQuit(pid: pid))
        return true
    }

    /// Asks in the panel, because the system gives alerts of a background app no keyboard focus.
    public func confirmationPrompt(for app: AppEntry) -> String? {
        guard pendingConfirmation == app.id else { return nil }
        if case .quit? = app.item?.action { return "Return to quit · ⌥ Return to force quit" }
        if case .trash? = app.item?.action { return "Return again to move it to the Trash" }
        return "Return again to confirm. You can’t undo this."
    }

    private func needsConfirmation(_ app: AppEntry) -> Bool {
        switch app.item?.action {
        case .quit, .trash: return true
        default: return app.command == .emptyTrash
        }
    }

    /// Acts on a row and reloads its list, which stays open.
    private func quit(_ app: AppEntry, _ action: ScopeItem.Action) {
        pendingConfirmation = nil
        let openScope = scope
        Task { [scopeClient] in
            await scopeClient.perform(action, app.item?.processName ?? app.name)
            if case .trash = action { await reindex() }
            try? await Task.sleep(for: .milliseconds(400))
            let items = await items(for: openScope)
            guard scope == openScope else { return }
            scopeItems = items
            if !items.contains(where: { $0.id == selection?.id }) { searchChanged() }
        }
    }

    /// The alias that caused an app to appear for the current query, if its display name didn't
    /// match — surfaced as a row subtitle so results never look arbitrary.
    public func matchedAlias(for app: AppEntry, query: String) -> String? {
        guard !query.isEmpty else { return nil }
        let list = aliases(for: app)
        guard !list.isEmpty else { return nil }
        let parsed = FuzzyQuery(query)
        guard FuzzyCandidate(app.name).score(parsed) == nil else { return nil }
        return list.first { FuzzyCandidate($0).score(parsed) != nil }
    }

    public func launch(_ app: AppEntry) {
        if needsConfirmation(app), pendingConfirmation != app.id {
            selection = app
            pendingConfirmation = app.id
            return
        }
        if let action = app.item?.action, needsConfirmation(app) { return quit(app, action) }
        recordLaunch(app)
        if let scope = app.command?.scope {
            open(scope)
            return
        }
        if app.command == .joinMeeting {
            openNextMeeting()
        } else if let command = app.command {
            Task { [commandClient] in await commandClient.run(command) }
        } else if let snippet = app.snippet {
            Task { [snippetClient] in await snippetClient.insert(snippet) }
        } else if let item = app.item {
            Task { [scopeClient] in await scopeClient.perform(item.action, app.name) }
        } else if app.menuItem != nil {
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
        refreshCommands()
        scanMenuItems()
        refreshNextEvent()
        windowClient.reposition()
        windowClient.show()
    }

    public func hide() {
        windowClient.hide()
    }

    public static let panelDidCloseNotification = Notification.Name("OpenKit.LauncherModel.panelDidClose")

    /// Resets while the panel is hidden so the next hot key press shows an already laid out list.
    public func panelDidClose() {
        menuScan?.cancel()
        menuItems = []
        resetSearch()
        NotificationCenter.default.post(name: Self.panelDidCloseNotification, object: self)
        malloc_zone_pressure_relief(nil, 0)
        let shouldReindex = lastReindexAt.map { date.now.timeIntervalSince($0) >= 60 } ?? true
        Task {
            if shouldReindex { await reindex() }
            try? await Task.sleep(for: .milliseconds(150))
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    public func open(_ newScope: Scope) {
        batchObservers {
            scope = newScope
            lookupHost = nil
            scopeItems = []
            isScopeLoaded = false
            searchText = ""
            searchChanged()
        }
        Task {
            let items = await items(for: newScope)
            guard scope == newScope, !isScopeLoaded, lookupHost == nil else { return }
            batchObservers {
                scopeItems = items
                isScopeLoaded = true
                searchChanged()
            }
        }
    }

    private func items(for scope: Scope) async -> [AppEntry] {
        switch scope {
        case .root: return []
        case .emoji: return await snippetClient.emoji()
        case .symbols: return await scopeClient.symbols()
        case .clipboard: return await snippetClient.clipboard()
        case .processes:
            let items = await scopeClient.processes()
            return processSort == .cpu ? items : processSort.sorted(items)
        case .ports: return await scopeClient.ports()
        case .uninstall: return appIndex.filter { !$0.url.path.hasPrefix("/System/") }.map(Self.uninstallEntry)
        case .transcripts: return await scopeClient.transcripts()
        case .network: return await scopeClient.network(nil)
        case .schedule:
            await calendarClient.requestAccess()
            return await calendarClient.upcoming().map(Self.entry)
        }
    }

    private static func uninstallEntry(_ app: AppEntry) -> AppEntry {
        .item(id: "uninstall:\(app.url.path)", name: app.name, ScopeItem(
            action: .trash(app.url), iconURL: app.url, detail: app.version.map { "Version \($0)" }
        ))
    }

    /// Runs `openapp://confetti`. Any website can open such a link, so nothing else is allowed here.
    public func open(_ url: URL) {
        guard url.scheme == "openapp", url.host() == "confetti" else { return }
        Task { [commandClient] in await commandClient.run(.confetti) }
    }

    public func sortProcesses(by sort: ProcessSort) {
        guard scope == .processes, sort != processSort else { return }
        batchObservers {
            processSort = sort
            scopeItems = sort.sorted(scopeItems)
            searchChanged()
        }
    }

    public func toggleProcessSort() {
        sortProcesses(by: processSort == .cpu ? .memory : .cpu)
    }

    /// Returns to the full search. Reports `false` when it was already open.
    @discardableResult
    public func leaveScope() -> Bool {
        guard scope != .root else { return false }
        resetSearch()
        return true
    }

    /// Looks up a typed address or domain, shortly after the last letter.
    private func updateLookup() {
        let text = searchText.trimmingCharacters(in: .whitespaces)
        let host = NetworkLookup.isHost(text) ? text : nil
        guard host != lookupHost else { return }
        lookup?.cancel()
        lookupHost = host
        scopeItems = []
        isScopeLoaded = false
        lookup = Task { [scopeClient] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            let items = await scopeClient.network(host)
            guard !Task.isCancelled, scope == .network else { return }
            scopeItems = items
            isScopeLoaded = true
            searchChanged()
        }
    }

    // MARK: Calendar

    private static func entry(_ event: CalendarEvent) -> AppEntry {
        let day = Calendar.current.isDateInToday(event.start) || event.start < .now ? "Today" : "Tomorrow"
        let time = "\(day), \(event.start.formatted(date: .omitted, time: .shortened)) – \(event.end.formatted(date: .omitted, time: .shortened))"
        let hasCall = event.meetingURL != nil
        return .item(id: "event:\(event.id):\(event.start.timeIntervalSince1970)", name: event.title, ScopeItem(
            action: .open(event.url),
            iconURL: URL(string: hasCall ? "symbol:video.fill#green" : "symbol:calendar#red")!,
            detail: [time, event.place].compactMap(\.self).joined(separator: " · "),
            sourceName: hasCall ? ScopeItem.joinTitle : nil,
            sourceURL: hasCall ? URL(string: "symbol:arrow.up.right#blue") : nil
        ))
    }

    private func refreshNextEvent() {
        eventScan?.cancel()
        guard !disabledCommandGroups.contains(CommandGroup.calendar.rawValue) else {
            if nextEvent != nil { nextEvent = nil }
            return
        }
        if let nextEvent, !nextEvent.isDue(at: date.now) { self.nextEvent = nil }
        eventScan = Task { [calendarClient] in
            let events = await calendarClient.upcoming()
            var due: CalendarEvent?
            for event in events.prefix(5) where event.start.timeIntervalSince(date.now) < Self.travelHorizon {
                let event = event.isDue(at: date.now) ? event : await calendarClient.addTravel(event)
                guard event.isDue(at: date.now) else { continue }
                due = event
                break
            }
            guard !Task.isCancelled else { return }
            if nextEvent?.id != due?.id || nextEvent?.start != due?.start || nextEvent?.travel == nil { nextEvent = due }
            guard let due, due.travel == nil else { return }
            let complete = await calendarClient.addTravel(due)
            if !Task.isCancelled, nextEvent != complete { nextEvent = complete }
        }
    }

    /// Events farther away than this are not checked for travel time.
    private static let travelHorizon: TimeInterval = 3 * 60 * 60

    public func openNextEvent() {
        guard let nextEvent else { return }
        Task { [scopeClient] in await scopeClient.perform(.open(nextEvent.url), nextEvent.title) }
        hide()
    }

    private func openNextMeeting() {
        Task { [calendarClient, scopeClient] in
            await calendarClient.requestAccess()
            guard let event = await calendarClient.upcoming().first(where: { $0.meetingURL != nil }) else { return }
            await scopeClient.perform(.open(event.url), event.title)
        }
    }

    // MARK: Command groups

    public var availableCommandGroups: [CommandGroup] { commandClient.groups() }

    public func setCommandGroup(_ group: CommandGroup, isEnabled: Bool) {
        $disabledCommandGroups.withLock { groups in
            if isEnabled { groups.remove(group.rawValue) } else { groups.insert(group.rawValue) }
        }
        refreshCommands()
    }

    private func refreshCommands() {
        let new = commandClient.list().filter { entry in
            entry.command.map { !disabledCommandGroups.contains($0.group.rawValue) } ?? true
        }
        if commands != new { commands = new }
    }

    public func setKeepsClipboardHistory(_ keeps: Bool) {
        $keepsClipboardHistory.withLock { $0 = keeps }
        snippetClient.recordClipboard(keeps)
    }

    public func clearClipboardHistory() {
        Task { [snippetClient] in await snippetClient.clearClipboard() }
    }

    private func resetSearch() {
        batchObservers {
            if pendingConfirmation != nil { pendingConfirmation = nil }
            if scope != .root {
                scope = .root
                scopeItems = []
                isScopeLoaded = false
                lookup?.cancel()
                lookupHost = nil
                scopeCache = SearchCache()
            }
            if !searchText.isEmpty { searchText = "" }
            let first = filteredApps.first
            if selection != first { selection = first }
        }
    }

    public func reindex() async {
        guard !isReindexing else { return }
        isReindexing = true
        defer { isReindexing = false }
        let scanned = await appIndexClient.scan(includeSystemApps: includeSystemApps)
        lastReindexAt = date.now
        if appIndex != scanned { $appIndex.withLock { $0 = scanned } }
        if selection == nil { selection = filteredApps.first }
    }

    public func setIncludeSystemApps(_ include: Bool) {
        $includeSystemApps.withLock { $0 = include }
        Task { await reindex() }
    }

    public func aliases(for app: AppEntry) -> [String] {
        guard let bundleID = app.bundleID else { return [] }
        refreshSharedIfNeeded()
        return cachedAppAliases[bundleID] ?? []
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
        let index = filteredApps.firstIndex { $0.id == app.id }
        $hiddenApps.withLock { _ = $0.insert(bundleID) }
        guard selection?.id == app.id else { return }
        // The next result moves into the free place, so the selection stays where it was.
        let results = filteredApps
        selection = index.map { $0 < results.count ? results[$0] : results.last } ?? results.first
    }

    public func unhide(_ bundleID: String) {
        $hiddenApps.withLock { _ = $0.remove(bundleID) }
    }

    /// Hidden apps resolved against the index, for the settings grid.
    public var hiddenAppEntries: [AppEntry] {
        (Array(appIndex) + commands + settingsIndex)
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
            reportIssue(error, "Failed to update login item")
        }
    }

    private func recordLaunch(_ app: AppEntry) {
        guard let key = app.statKey else { return }
        let now = date.now
        $launchStats.withLock { stats in
            var stat = stats[key] ?? LaunchStat()
            stat.record(at: now)
            stats[key] = stat
        }
    }

    private var needsAppIndexRepair: Bool {
        appIndex[id: AppEntry.ID(rawValue: Self.safariBundleID)] == nil
            && appIndexClient.isInstalled(Self.safariAppURL)
    }
}
