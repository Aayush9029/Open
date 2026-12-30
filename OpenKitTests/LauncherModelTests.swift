import CustomDump
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing
@testable import OpenKit

@MainActor
@Suite(.dependencies {
    $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    $0.windowClient = .noop
    $0.menuItemClient = .noop
    $0.commandClient = .noop
    $0.snippetClient = .noop
    $0.scopeClient = .noop
    $0.calendarClient = .noop
    $0.appLauncherClient = AppLauncherClient(launch: { _ in }, revealInFinder: { _ in }, isRunning: { _ in false })
})
struct LauncherModelTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    private func app(_ name: String, id: String? = nil) -> AppEntry {
        let identifier = id ?? name
        return AppEntry(
            id: .init(rawValue: identifier),
            name: name,
            bundleID: identifier,
            url: URL(filePath: "/Applications/\(name).app"),
            version: "1.0"
        )
    }

    private func model(_ apps: [AppEntry]) -> LauncherModel {
        let model = LauncherModel()
        model.$appIndex.withLock { $0 = IdentifiedArray(uniqueElements: apps) }
        model.$launchStats.withLock { $0 = [:] }
        model.$appAliases.withLock { $0 = [:] }
        model.$hiddenApps.withLock { $0 = [] }
        model.$disabledCommandGroups.withLock { $0 = CommandGroup.initiallyDisabled }
        return model
    }

    private func setLaunches(_ model: LauncherModel, _ counts: [String: Int]) {
        model.$launchStats.withLock { stats in
            for (id, count) in counts {
                stats[id] = LaunchStat(launchCount: count, lastLaunchedAt: now)
            }
        }
    }

    // MARK: Empty query

    @Test func emptyQueryReturnsEveryApp() {
        let model = model([app("Safari"), app("Chrome"), app("Xcode")])
        #expect(model.filteredApps.count == 3)
    }

    @Test func emptyQuerySortsByFrecencyThenName() {
        let model = model([app("Safari"), app("Chrome"), app("Xcode")])
        setLaunches(model, ["Chrome": 5, "Safari": 2])
        expectNoDifference(model.filteredApps.map(\.name), ["Chrome", "Safari", "Xcode"])
    }

    @Test func emptyQueryWithoutStatsSortsAlphabetically() {
        let model = model([app("Xcode"), app("Safari"), app("Chrome")])
        expectNoDifference(model.filteredApps.map(\.name), ["Chrome", "Safari", "Xcode"])
    }

    // MARK: Fuzzy query

    @Test func queryFiltersToFuzzyMatchesOnly() {
        let model = model([app("Safari"), app("Google Chrome"), app("Discord")])
        model.searchText = "gc"
        expectNoDifference(model.filteredApps.map(\.name), ["Google Chrome"])
    }

    @Test func queryRanksStrongerTextMatchFirst() {
        let model = model([app("iTerm"), app("Terminal")])
        model.searchText = "term"
        expectNoDifference(model.filteredApps.map(\.name), ["Terminal", "iTerm"])
    }

    @Test func equalTextMatchIsBrokenByFrecency() {
        let model = model([app("Code"), app("Cola")])
        setLaunches(model, ["Cola": 10])
        model.searchText = "co"
        expectNoDifference(model.filteredApps.map(\.name), ["Cola", "Code"])
    }

    @Test(arguments: [1, 5, 100])
    func usedAppWinsAmongAppsWithTheSamePrefix(launches: Int) {
        let model = model([app("SaaS App"), app("Safari"), app("Sample"), app("Sa")])
        model.searchText = "sa"
        #expect(model.filteredApps.first?.name == "Sa")
        model.hideFromSearch(app("Sa"))
        #expect(model.filteredApps.first?.name != "Safari")
        setLaunches(model, ["Safari": launches])
        #expect(model.filteredApps.first?.name == "Safari")
    }

    @Test func strongMatchBeatsFrequentWeakMatch() {
        // "Code" is a prefix match; "Discord" is a scattered match launched far more often.
        let model = model([app("Code"), app("Discord")])
        setLaunches(model, ["Discord": 50])
        model.searchText = "co"
        #expect(model.filteredApps.first?.name == "Code")
    }

    @Test func equalScoresBreakTiesByName() {
        let model = model([app("Cola"), app("Code")])
        model.searchText = "co"
        expectNoDifference(model.filteredApps.map(\.name), ["Code", "Cola"])
    }

    @Test func exactNameBeatsAppThatMerelyContainsTheQuery() {
        // Searching "safari" must surface Safari, not "Dark Reader for Safari".
        let model = model([app("Dark Reader for Safari", id: "com.dr"), app("Safari", id: "com.apple.Safari")])
        model.searchText = "safari"
        #expect(model.filteredApps.first?.name == "Safari")
    }

    @Test func exactNameBeatsFrequentlyLaunchedPartialMatch() {
        // Even if the containing app is launched constantly, the exact name still wins
        // thanks to the bounded frecency boost.
        let model = model([app("Dark Reader for Safari", id: "com.dr"), app("Safari", id: "com.apple.Safari")])
        setLaunches(model, ["com.dr": 50])
        model.searchText = "safari"
        #expect(model.filteredApps.first?.name == "Safari")
    }

    // MARK: System Settings

    private nonisolated static func setting(_ name: String, pane: String? = nil, keywords: String = "") -> AppEntry {
        AppEntry(
            id: .init(rawValue: "setting.\(name)"), name: name, bundleID: "setting.\(name)",
            url: URL(string: "x-apple.systempreferences:test")!, version: nil,
            setting: .init(pane: pane ?? name, isPane: pane == nil, keywords: keywords, iconURL: URL(filePath: "/"))
        )
    }

    @Test(.dependencies {
        $0.loginItemClient = LoginItemClient(isEnabled: { false }, setEnabled: { _ in })
        $0.appIndexClient.scan = { _ in
            IdentifiedArray(uniqueElements: ["Numbers", "Soundly"].map {
                AppEntry(id: .init(rawValue: $0), name: $0, bundleID: $0, url: URL(filePath: "/"), version: nil)
            })
        }
        $0.appIndexClient.isInstalled = { _ in false }
        $0.settingsIndexClient.scan = { [
            setting("Displays"), setting("Sound"), setting("Desktop & Dock"),
            setting("Night Shift options", pane: "Displays", keywords: "warm, sunset"),
            setting("Setting up printers", pane: "Printers"),
        ] }
    })
    func settingsMatchByWordAndRankBelowEqualApps() async {
        let model = model([app("Soundly"), app("Numbers")])
        await model.task()
        func names(_ query: String) -> [String] {
            model.searchText = query
            return model.filteredApps.map(\.name)
        }
        expectNoDifference(names(""), ["Numbers", "Soundly"])
        expectNoDifference(names("displays"), ["Displays"])
        expectNoDifference(names("dock"), ["Desktop & Dock"])
        expectNoDifference(names("Night sh"), ["Night Shift options"])
        expectNoDifference(names("sunset"), ["Night Shift options"])
        expectNoDifference(names("so"), ["Soundly", "Sound"])
        expectNoDifference(names("dsp"), [])
        model.$appIndex.withLock { $0 = [app("System Settings")] }
        expectNoDifference(names("sett").first, "System Settings")
    }

    @Test func closingResetsTheQueryAndSelectionEvenAfterArrowNavigation() {
        withDependencies {
            $0.appIndexClient.scan = { _ in [] }
        } operation: {
            let model = model([app("Safari"), app("Xcode")])
            let first = model.filteredApps.first
            model.searchChanged()
            model.moveSelection(by: 1)
            #expect(model.selection != first)
            model.panelDidClose()
            #expect(model.selection == first)
            model.searchText = "xco"
            model.panelDidClose()
            #expect(model.searchText.isEmpty)
            #expect(model.selection == first)
        }
    }

    @Test func menuRefreshDoesNotRedrawAnEmptyQuery() async {
        let export = AppEntry(
            id: "menu:x/File/Export", name: "Export", bundleID: "menu:x/File/Export", url: URL(filePath: "/X.app"),
            version: nil, menuItem: .init(appName: "X", path: ["File"], shortcut: nil)
        )
        await withDependencies {
            $0.menuItemClient.scan = { [export] }
        } operation: {
            let model = model([app("Xcode")])
            model.searchChanged()
            let updates = LockIsolated(0)
            model.show()
            let id = model.addObserver { updates.withValue { $0 += 1 } }
            defer { model.removeObserver(id) }
            for _ in 0..<100 where model.menuItems.isEmpty { await Task.yield() }
            #expect(model.menuItems == [export])
            #expect(updates.value == 0)
            model.searchText = "export"
            #expect(model.selection == export)
            #expect(updates.value == 1)
        }
    }

    @Test func menuItemsMatchTheAppInUseAndRunThroughTheMenuClient() async {
        let performed = LockIsolated<[String]>([])
        let export = AppEntry(
            id: "menu:x/File/Export…", name: "Export…", bundleID: "menu:x/File/Export…", url: URL(filePath: "/X.app"),
            version: nil, menuItem: .init(appName: "X", path: ["File"], shortcut: "⇧⌘E")
        )
        await withDependencies {
            $0.appIndexClient.scan = { _ in [] }
            $0.menuItemClient.isTrusted = { true }
            $0.menuItemClient.scan = { [export] }
            $0.menuItemClient.perform = { id in performed.withValue { $0.append(id.rawValue) } }
        } operation: {
            let model = model([app("Xcode")])
            model.show()
            while model.menuItems.isEmpty { await Task.yield() }
            expectNoDifference(model.filteredApps.map(\.name), ["Xcode"])
            model.searchText = "export"
            expectNoDifference(model.filteredApps, [export])
            model.hideFromSearch(export)
            expectNoDifference(model.filteredApps, [export])
            model.submitSelected()
            while performed.value.isEmpty { await Task.yield() }
            expectNoDifference(performed.value, [export.id.rawValue])
            model.panelDidClose()
            #expect(model.menuItems.isEmpty)
        }
    }

    // MARK: Commands

    @Test func commandsMatchByWordAndRun() async {
        let ran = LockIsolated<[Command]>([])
        await withDependencies {
            $0.menuItemClient = .noop
            $0.commandClient.list = { Command.allCases.map { $0.entry() } }
            $0.commandClient.run = { command in ran.withValue { $0.append(command) } }
        } operation: {
            let model = model([app("Xcode")])
            model.show()
            @MainActor func names(_ query: String) -> [String] {
                model.searchText = query
                return model.filteredApps.map(\.name)
            }
            expectNoDifference(names(""), ["Xcode"])
            expectNoDifference(names("hide icons"), ["Show Desktop Icons"])
            expectNoDifference(Array(names("record").prefix(3)), ["Record Area", "Record Screen", "Record Window"])
            expectNoDifference(names("darkmode"), ["Toggle Dark Mode"])
            expectNoDifference(names("dark mode"), ["Toggle Dark Mode"])
            model.submitSelected()
            while ran.value.isEmpty { await Task.yield() }
            expectNoDifference(ran.value, [.toggleDarkMode])
            #expect(model.launchStats["command:toggleDarkMode"]?.launchCount == 1)
        }
    }

    @Test func turningOffAGroupHidesAllItsCommands() {
        withDependencies {
            $0.commandClient.list = { Command.allCases.map { $0.entry() } }
        } operation: {
            let model = model([])
            @MainActor func names(_ query: String) -> [String] {
                model.searchText = query
                return model.filteredApps.map(\.name)
            }
            model.show()
            expectNoDifference(names("cleanshot"), [])
            expectNoDifference(names("paste last").first, "Paste Last Transcription")
            model.setCommandGroup(.cleanShot, isEnabled: true)
            model.setCommandGroup(.petal, isEnabled: false)
            #expect(names("cleanshot").count == 10)
            expectNoDifference(names("paste last"), [])
        }
    }

    @Test func nextEventShowsWhenItIsTimeToLeave() async {
        let walk = CalendarEvent(id: "walk", title: "Dentist", start: now + 50 * 60, end: now + 90 * 60, place: "Main St")
        let call = CalendarEvent(id: "call", title: "Standup", start: now + 55 * 60, end: now + 70 * 60, meetingURL: URL(string: "https://zoom.us/j/1"))
        for (minutes, expected) in [(45.0, "walk"), (15, nil)] as [(Double, String?)] {
            let scans = LockIsolated(0)
            await withDependencies {
                $0.calendarClient.upcoming = { [walk, call] }
                $0.calendarClient.addTravel = { event in
                    var event = event
                    if event.id == "walk" { event.travel = .init(duration: minutes * 60, isWalk: true) }
                    scans.withValue { $0 += 1 }
                    return event
                }
            } operation: {
                let model = model([])
                model.show()
                while scans.value < (expected == nil ? 2 : 1) { await Task.yield() }
                for _ in 0..<20 { await Task.yield() }
                #expect(model.nextEvent?.id == expected)
            }
        }
        #expect(call.isDue(at: now + 25 * 60))
        #expect(!call.isDue(at: now + 70 * 60))
    }

    @Test func meetingLinksAreFoundInNotesButOtherLinksAreNot() {
        #expect(MeetingLink.find(in: [nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x\nDocs: https://example.com/a"])?.host() == "us02web.zoom.us")
        #expect(MeetingLink.find(in: ["https://notzoom.us/j/1", "https://meet.google.com/"]) == nil)
    }

    @Test func quittingAProcessNeedsASecondReturn() async {
        let performed = LockIsolated<[ScopeItem.Action]>([])
        let item = AppEntry.item(id: "process:7", name: "node", ScopeItem(action: .quit(pid: 7), iconURL: URL(filePath: "/")))
        let other = AppEntry.item(id: "process:8", name: "zsh", ScopeItem(action: .quit(pid: 8), iconURL: URL(filePath: "/")))
        await withDependencies {
            $0.scopeClient.processes = { [item, other] }
            $0.scopeClient.perform = { action, _ in performed.withValue { $0.append(action) } }
        } operation: {
            let model = model([])
            model.launch(Command.killProcess.entry())
            while !model.isScopeLoaded { await Task.yield() }
            model.submitSelected()
            #expect(model.confirmationPrompt(for: item) != nil)
            model.moveSelection(rows: 1)
            model.moveSelection(rows: -1)
            #expect(model.confirmationPrompt(for: item) == nil)
            model.submitSelected()
            #expect(performed.value.isEmpty)
            model.submitSelected()
            while performed.value.isEmpty { await Task.yield() }
            expectNoDifference(performed.value, [.quit(pid: 7)])
        }
    }

    @Test func processesSortByMemoryAndPathsAreNotSearched() async {
        let processes = ProcessList.parse("""
          101  9.0  2048 /Applications/Busy.app/Contents/MacOS/Busy
          202  1.0 10240 /usr/libexec/large
        """)
        await withDependencies { $0.scopeClient.processes = { processes } } operation: {
            let model = model([])
            model.toggleProcessSort()
            #expect(model.processSort == .cpu)
            model.open(.processes)
            while !model.isScopeLoaded { await Task.yield() }
            expectNoDifference(model.filteredApps.map(\.name), ["Busy", "large"])
            model.toggleProcessSort()
            expectNoDifference(model.filteredApps.map(\.name), ["large", "Busy"])
            #expect(model.selection?.name == "large")
            model.searchText = "macos"
            expectNoDifference(model.filteredApps, [])
            model.searchText = "101"
            expectNoDifference(model.filteredApps.map(\.name), ["Busy"])
        }
    }

    @Test func primaryActionFollowsTheSelection() {
        let model = model([app("Xcode")])
        let copy = AppEntry.item(id: "fact", name: "1.1.1.1", ScopeItem(action: .copy("1.1.1.1"), iconURL: URL(filePath: "/")))
        #expect(model.primaryAction == nil)
        for (entry, action) in [
            (app("Xcode"), .openApp), (Command.emoji.entry(), .open), (Command.sleep.entry(), .run), (copy, .copy),
        ] as [(AppEntry, PrimaryAction)] {
            model.selection = entry
            #expect(model.primaryAction == action)
        }
        model.selection = nil
        #expect(model.primaryAction == nil)
    }

    @Test func linksRunOnlyConfetti() async {
        let ran = LockIsolated<[Command]>([])
        await withDependencies {
            $0.commandClient.run = { command in ran.withValue { $0.append(command) } }
        } operation: {
            let model = model([])
            for link in ["openapp://emptyTrash", "openapp://sleep", "https://confetti", "openapp://confetti"] { model.open(URL(string: link)!) }
            while ran.value.isEmpty { await Task.yield() }
            for _ in 0..<20 { await Task.yield() }
            expectNoDifference(ran.value, [.confetti])
        }
    }

    @Test func clipboardScopeKeepsCopyOrderAndLeavesNoStats() async {
        let inserted = LockIsolated<[String]>([])
        func clip(_ text: String) -> AppEntry {
            AppEntry(
                id: .init(rawValue: "clip:\(text)"), name: text, bundleID: nil, url: URL(string: "clip:")!, version: nil,
                snippet: .init(kind: .clipboard, text: text)
            )
        }
        let clips = [clip("a longer clipboard text"), clip("board"), clip("other")]
        await withDependencies {
            $0.snippetClient.clipboard = { clips }
            $0.snippetClient.insert = { snippet in inserted.withValue { $0.append(snippet.text) } }
        } operation: {
            let model = model([app("Xcode")])
            model.launch(Command.clipboardHistory.entry())
            while !model.isScopeLoaded { await Task.yield() }
            expectNoDifference(model.filteredApps, clips)
            model.searchText = "board"
            expectNoDifference(model.filteredApps, Array(clips.prefix(2)))
            model.submitSelected()
            while inserted.value.isEmpty { await Task.yield() }
            expectNoDifference(inserted.value, ["a longer clipboard text"])
            expectNoDifference(Array(model.launchStats.keys), ["command:clipboardHistory"])
            #expect(model.leaveScope())
            expectNoDifference(model.filteredApps.map(\.name), ["Xcode"])
            #expect(!model.leaveScope())
        }
    }

    @Test func clipboardStoreForgetsAfterAWeekAndKeepsFullText() async throws {
        let url = URL.temporaryDirectory.appending(component: "\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = ClipboardStore(url: url)
        let day: TimeInterval = 24 * 60 * 60
        let long = String(repeating: "héllo ", count: 2000) + "end"
        await store.add("old", sourceName: "Notes", sourceURL: nil, at: now)
        await store.add("again", sourceName: nil, sourceURL: nil, at: now)
        await store.add(long, sourceName: nil, sourceURL: nil, at: now + 3 * day)
        await store.add("again", sourceName: nil, sourceURL: nil, at: now + 4 * day)
        await store.add(" \n", sourceName: nil, sourceURL: nil, at: now + 4 * day)

        let names = await store.entries(at: now + 7 * day - 1).map { $0.name.prefix(5) }
        expectNoDifference(names, ["again", "héllo", "old"])
        let kept = await store.entries(at: now + 7 * day)
        expectNoDifference(kept.map { $0.name.prefix(5) }, ["again", "héllo"])
        let id = try #require(kept.last?.snippet?.storedID)
        #expect(await store.fullText(id) == long)
        let permissions = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(permissions == 0o600)
    }

    @Test func liveEmojiIndexFindsEmojiByMeaning() async throws {
        let emoji = EmojiIndexer.scan()
        await withDependencies { $0.snippetClient.emoji = { emoji } } operation: {
            let model = model([])
            model.open(.emoji)
            while model.filteredApps.isEmpty { await Task.yield() }
            for (query, expected) in ["lol": "😂", "fire": "🔥", "lollipop": "🍭", "canada": "🇨🇦"] {
                model.searchText = query
                #expect(model.selection?.snippet?.text == expected)
            }
            model.searchText = ""
            let grid = model.filteredApps
            model.moveSelection(rows: 1)
            model.moveSelection(by: 1)
            #expect(model.selection == grid[Scope.emoji.columns + 1])
            model.moveSelection(rows: -1)
            model.moveSelection(rows: -1)
            #expect(model.selection == grid[1])
        }
        #expect(emoji.first?.snippet?.text == "😀")
        let joy = try #require(emoji.first { $0.snippet?.text == "😂" })
        #expect(joy.snippet?.keywords.contains("chuckle") == true)
        #expect(Set(emoji.map(\.id)).count == emoji.count)
    }

    @Test func liveSettingsIndexFindsDeepLinks() {
        let entries = SettingsIndexer.scan()
        let nightShift = entries.first { $0.url.absoluteString.hasSuffix("Displays-Settings.extension?nightShiftSection") }
        #expect(nightShift?.setting?.isPane == false)
        #expect(Set(entries.map(\.id)).count == entries.count)
    }

    @Test func typingLetterByLetterFindsTheSameAsAFreshSearch() {
        let words = ["Safari", "Notes", "Café Réseau", "iTerm", "X-Code", "System Settings", "メモ", "a b", "Photo Booth", "GarageBand", "sa", "Tests 2"]
        var random = SplitMix(state: 42)
        let apps = (0..<120).map { app("\(words[$0 % words.count]) \(words[($0 * 7 + 3) % words.count]) \($0)", id: "id\($0)") }
        func make() -> LauncherModel {
            let model = model(apps)
            setLaunches(model, ["id3": 4, "id17": 40, "id60": 1])
            model.addAlias("été web", to: apps[5])
            return model
        }
        let typed = make()
        let letters = Array("safnotesxcoé メ2-b")
        for _ in 0..<1500 {
            switch Int.random(in: 0..<10, using: &random) {
            case 0: typed.searchText = ""
            case 1, 2, 3: typed.searchText = String(typed.searchText.dropLast())
            case 4: typed.searchText = String(letters.randomElement(using: &random)!) + typed.searchText
            default: typed.searchText.append(letters.randomElement(using: &random)!)
            }
            if typed.searchText.count > 6 { typed.searchText = "" }
            let fresh = make()
            fresh.searchText = typed.searchText
            #expect(typed.filteredApps.map(\.id) == fresh.filteredApps.map(\.id), "\(typed.searchText)")
        }
    }

    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    // MARK: Aliases

    @Test func aliasSurfacesAppWhoseNameDoesNotMatch() {
        let model = model([app("Safari", id: "com.apple.Safari")])
        model.addAlias("browser", to: app("Safari", id: "com.apple.Safari"))
        model.searchText = "browser"
        expectNoDifference(model.filteredApps.map(\.name), ["Safari"])
    }

    @Test func aliasBoostsRankingAboveIncidentalNameMatch() {
        let terminal = app("Terminal")
        let warp = app("Warp")
        let model = model([terminal, warp])
        model.addAlias("terminal", to: warp)
        model.searchText = "term"
        #expect(model.filteredApps.first?.name == "Warp")
    }

    @Test func addingAliasIsDedupedAndLowercased() {
        let safari = app("Safari")
        let model = model([safari])
        model.addAlias("Browser", to: safari)
        model.addAlias("browser", to: safari)
        expectNoDifference(model.aliases(for: safari), ["browser"])
    }

    @Test func removingAliasDropsItFromMatching() {
        let safari = app("Safari")
        let model = model([safari])
        model.addAlias("browser", to: safari)
        model.removeAlias("browser", from: safari)
        #expect(model.aliases(for: safari).isEmpty)
        model.searchText = "browser"
        #expect(model.filteredApps.isEmpty)
    }

    @Test func matchedAliasIsOnlyShownWhenNameDoesNotMatch() {
        let safari = app("Safari")
        let model = model([safari])
        model.addAlias("browser", to: safari)
        #expect(model.matchedAlias(for: safari, query: "browser") == "browser")
        #expect(model.matchedAlias(for: safari, query: "saf") == nil)
    }

    // MARK: Hidden apps

    @Test func hiddenAppsAreExcludedFromResults() {
        let safari = app("Safari")
        let chrome = app("Chrome")
        let model = model([safari, chrome])
        model.hideFromSearch(safari)
        expectNoDifference(model.filteredApps.map(\.name), ["Chrome"])
    }

    @Test func hidingSelectedAppMovesSelectionToNextVisibleResult() {
        let safari = app("Safari")
        let chrome = app("Chrome")
        let model = model([safari, chrome])
        model.selection = safari
        model.hideFromSearch(safari)
        #expect(model.selection?.name == "Chrome")
    }

    @Test func hidingKeepsTheSelectionInPlace() {
        let model = model([app("Alpha"), app("Bravo"), app("Charlie")])
        model.selection = app("Bravo")
        model.hideFromSearch(app("Bravo"))
        #expect(model.selection?.name == "Charlie")
        model.hideFromSearch(app("Charlie"))
        #expect(model.selection?.name == "Alpha")
    }

    @Test func hiddenAppEntriesResolveAgainstIndexAndSortByName() {
        let safari = app("Safari")
        let chrome = app("Chrome")
        let model = model([safari, chrome])
        model.hideFromSearch(safari)
        model.hideFromSearch(chrome)
        expectNoDifference(model.hiddenAppEntries.map(\.name), ["Chrome", "Safari"])
    }

    @Test func unhideRestoresAppToResults() {
        let safari = app("Safari")
        let model = model([safari])
        model.hideFromSearch(safari)
        model.unhide("Safari")
        expectNoDifference(model.filteredApps.map(\.name), ["Safari"])
    }

    // MARK: Selection & navigation

    @Test func moveSelectionWrapsAround() {
        let model = model([app("Alpha"), app("Bravo"), app("Charlie")])
        model.selection = model.filteredApps.first
        model.moveSelection(by: 1)
        #expect(model.selection?.name == "Bravo")
        model.moveSelection(by: 1)
        #expect(model.selection?.name == "Charlie")
        model.moveSelection(by: 1)
        #expect(model.selection?.name == "Alpha")
        model.moveSelection(by: -1)
        #expect(model.selection?.name == "Charlie")
    }

    @Test func moveSelectionOnEmptyListClearsSelection() {
        let model = model([])
        model.moveSelection(by: 1)
        #expect(model.selection == nil)
    }

    @Test func searchChangedResetsSelectionToFirstMatch() {
        let model = model([app("Safari"), app("Google Chrome")])
        model.searchText = "gc"
        model.searchChanged()
        #expect(model.selection?.name == "Google Chrome")
    }

    @Test func cachedResultsFollowEveryInput() {
        let safari = app("Safari")
        let chrome = app("Chrome")
        let model = model([safari, chrome])
        expectNoDifference(model.filteredApps.map(\.name), ["Chrome", "Safari"])
        setLaunches(model, ["Safari": 4])
        expectNoDifference(model.filteredApps.map(\.name), ["Safari", "Chrome"])
        model.searchText = "web"
        #expect(model.filteredApps.isEmpty)
        #expect(model.selection == nil)
        model.addAlias("web", to: chrome)
        expectNoDifference(model.filteredApps.map(\.name), ["Chrome"])
        model.hideFromSearch(chrome)
        #expect(model.filteredApps.isEmpty)
    }

    // MARK: Launching

    @Test func launchRecordsFrecency() {
        let safari = app("Safari", id: "com.apple.Safari")
        let model = model([safari])
        model.launch(safari)
        #expect(model.launchStats["com.apple.Safari"]?.launchCount == 1)
        #expect(model.launchStats["com.apple.Safari"]?.lastLaunchedAt == now)
    }

    @Test func repeatedLaunchesAccumulate() {
        let safari = app("Safari", id: "com.apple.Safari")
        let model = model([safari])
        model.launch(safari)
        model.launch(safari)
        model.launch(safari)
        #expect(model.launchStats["com.apple.Safari"]?.launchCount == 3)
    }

    // MARK: Reindexing

    @Test(.dependencies {
        $0.appIndexClient.scan = { _ in [AppEntry(id: .init(rawValue: "a"), name: "A", bundleID: "a", url: URL(filePath: "/Applications/A.app"), version: nil), AppEntry(id: .init(rawValue: "b"), name: "B", bundleID: "b", url: URL(filePath: "/Applications/B.app"), version: nil)] }
    })
    func reindexReplacesTheCache() async {
        let model = LauncherModel()
        #expect(model.appIndex.isEmpty)
        await model.reindex()
        expectNoDifference(model.appIndex.map(\.name), ["A", "B"])
    }

    @Test(.dependencies {
        $0.appIndexClient.scan = { includeSystem in
            includeSystem
                ? [AppEntry(id: .init(rawValue: "s"), name: "SystemApp", bundleID: "s", url: URL(filePath: "/System/Applications/SystemApp.app"), version: nil)]
                : []
        }
    })
    func reindexHonorsIncludeSystemAppsFlag() async {
        let model = LauncherModel()

        model.$includeSystemApps.withLock { $0 = false }
        await model.reindex()
        #expect(model.appIndex.isEmpty)

        model.$includeSystemApps.withLock { $0 = true }
        await model.reindex()
        expectNoDifference(model.appIndex.map(\.name), ["SystemApp"])
    }
}
