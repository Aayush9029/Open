import AppKit
import CryptoKit
import OpenKit
import OpenUI
import os
import SQLite3
import SwiftUI

let signposter = OSSignposter(subsystem: "art.aayush.OpenBench", category: .pointsOfInterest)
let sampleMenuItems = [
    (["File"], "Export as PDF…", nil), (["File"], "Close Window", "⇧⌘W"), (["View"], "Show Tab Overview", "⇧⌘\\"),
    (["Edit", "Find"], "Find Next", "⌘G"), (["Window"], "Night Reader", nil),
].map { (path: [String], title: String, shortcut: String?) in
    let id = "menu:com.apple.Safari/\(path.joined(separator: "/"))/\(title)"
    return AppEntry(
        id: .init(rawValue: id), name: title, bundleID: id, url: URL(filePath: "/Applications/Safari.app"), version: nil,
        menuItem: .init(appName: "Safari", path: path, shortcut: shortcut)
    )
}
let fixedNow = Date(timeIntervalSince1970: 1_800_000_000)

private let benchSuite = URL.temporaryDirectory.appending(component: "art.aayush.OpenBench.\(UUID().uuidString)").path
atexit {
    UserDefaults(suiteName: benchSuite)?.removePersistentDomain(forName: benchSuite)
    unlink(benchSuite + ".plist")
    unlink(benchSuite)
}

prepareDependencies {
    $0.defaultFileStorage = .inMemory
    $0.defaultAppStorage = UserDefaults(suiteName: benchSuite)!
    $0.date = .constant(fixedNow)
    $0.windowClient = .noop
    $0.menuItemClient = .noop
    $0.menuItemClient.scan = { sampleMenuItems }
    $0.commandClient.run = { _ in }
    $0.scopeClient.perform = { _, _ in }
    $0.scopeClient.transcripts = {
        [("Move the next event below the search field", "2 hours ago"), ("Reply to the design review notes", "yesterday")].map { text, time in
            AppEntry(
                id: .init(rawValue: "transcript:\(text)"), name: text, bundleID: nil, url: URL(string: "clip:")!, version: nil,
                snippet: .init(kind: .clipboard, text: text, sourceName: "Petal", sourceURL: URL(filePath: "/Applications/Petal.app"), note: time)
            )
        }
    }
    $0.calendarClient = .noop
    $0.calendarClient.upcoming = {
        guard CommandLine.arguments.contains("--snapshot") else { return [] }
        return [
            CalendarEvent(id: "1", title: "Design review", start: fixedNow + 12 * 60, end: fixedNow + 42 * 60, meetingURL: URL(string: "https://meet.google.com/abc")!),
            CalendarEvent(id: "2", title: "Lunch", start: fixedNow + 5 * 3600, end: fixedNow + 6 * 3600, place: "Cafe"),
        ]
    }
    $0.snippetClient.recordClipboard = { _ in }
    $0.snippetClient.insert = { _ in }
    $0.snippetClient.clipboard = {
        ["https://developer.apple.com/documentation/appkit", "let model = LauncherModel()", "Lunch at 12:30?"].map { text in
            AppEntry(
                id: .init(rawValue: "clip:\(text)"), name: text, bundleID: nil, url: URL(string: "clip:")!, version: nil,
                snippet: .init(kind: .clipboard, text: text, sourceName: "Safari", sourceURL: URL(filePath: "/Applications/Safari.app"))
            )
        }
    }
    $0.loginItemClient = .testValue
    $0.loginItemClient.isEnabled = { false }
    if CommandLine.arguments.contains("--no-settings") { $0.settingsIndexClient.scan = { [] } }
}

func report(_ name: String, _ samples: [Double], unit: String = "ms") {
    let sorted = samples.sorted()
    let median = sorted[sorted.count / 2]
    let p95 = sorted[min(sorted.count - 1, sorted.count * 95 / 100)]
    print(name.padding(toLength: 34, withPad: " ", startingAt: 0)
        + String(format: "median %9.3f %@   p95 %9.3f %@", median, unit, p95, unit))
}

func milliseconds(_ body: () -> Void) -> Double {
    let start = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
}

func mainThreadCPU() -> Double {
    Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000
}

/// Instructions retired by this process, in millions. Unlike time, barely affected by machine load.
func instructions() -> Double {
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
        }
    }
    return Double(info.ri_instructions) / 1_000_000
}

func footprintMB() -> Double {
    var info = rusage_info_v4()
    _ = withUnsafeMutablePointer(to: &info) { pointer in
        pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
        }
    }
    return Double(info.ri_phys_footprint) / 1_048_576
}

@MainActor
func pump(_ seconds: Double) {
    let end = Date(timeIntervalSinceNow: seconds)
    while Date() < end { RunLoop.main.run(mode: .default, before: end) }
}

@MainActor
func makeModel(_ entries: IdentifiedArrayOf<AppEntry>) async -> LauncherModel {
    let model = LauncherModel()
    model.$appIndex.withLock { $0 = entries }
    await model.task()
    model.$appIndex.withLock { $0 = entries }
    model.$launchStats.withLock { stats in
        stats = [:]
        for (offset, entry) in entries.enumerated() where offset % 3 == 0 {
            guard let bundleID = entry.bundleID else { continue }
            stats[bundleID] = LaunchStat(
                launchCount: offset % 17 + 1,
                lastLaunchedAt: fixedNow.addingTimeInterval(-Double(offset) * 40_000)
            )
        }
    }
    model.$appAliases.withLock { aliases in
        aliases = [:]
        for (offset, entry) in entries.enumerated() where offset % 10 == 0 {
            guard let bundleID = entry.bundleID else { continue }
            aliases[bundleID] = ["browser\(offset)", String(entry.name.lowercased().reversed())]
        }
    }
    return model
}

let queries = ["s", "sa", "saf", "safa", "safari", "t", "te", "term", "gc", "x", "xc", "code", "pre", " sys", "É", "browser", "zzzz", "a b", "MAIL"]

@MainActor
func digest(_ model: LauncherModel) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for query in [""] + queries {
        model.searchText = query
        for app in model.filteredApps {
            let alias = model.matchedAlias(for: app, query: query) ?? "-"
            for byte in "\(query)|\(app.id.rawValue)|\(alias)\n".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            }
        }
    }
    model.searchText = ""
    return String(hash, radix: 16)
}

@MainActor
func benchSearch(_ label: String, _ model: LauncherModel, rounds: Int) {
    var typing: [Double] = []
    var arrows: [Double] = []
    for _ in 0..<rounds {
        for query in queries {
            typing.append(milliseconds {
                model.searchText = query
                model.searchChanged()
                _ = model.filteredApps
            })
        }
        model.searchText = ""
        model.searchChanged()
        for _ in 0..<10 {
            arrows.append(milliseconds {
                model.moveSelection(by: 1)
                _ = model.filteredApps
            })
        }
    }
    report("\(label): keystroke", typing)
    report("\(label): arrow key", arrows)
}

struct Sample {
    let wall: Double
    let work: Double
    let settledCPU: Double
    let settledWork: Double
}

@MainActor
func benchPanel(_ model: LauncherModel, rounds: Int) {
    model.show()
    pump(0.05)
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    model.searchText = ""
    model.searchChanged()

    var window: NSWindow!
    let firstRender = milliseconds {
        let host = LauncherPanelView(model: model, onOpenSettings: {})
        host.setFrameSize(NSSize(width: 760, height: 480))
        window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 760, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }
    report("panel: first render", [firstRender])
    pump(0.5)
    print("panel: first responder \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "none")")

    func step(_ name: StaticString, _ change: () -> Void) -> Sample {
        let instructionStart = instructions()
        let interval = signposter.beginInterval(name)
        let cpuStart = mainThreadCPU()
        let wall = milliseconds {
            change()
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        signposter.endInterval(name, interval)
        let layoutWork = instructions() - instructionStart
        pump(0.12)
        return Sample(wall: wall, work: layoutWork, settledCPU: mainThreadCPU() - cpuStart, settledWork: instructions() - instructionStart)
    }

    var typing: [Sample] = []
    var arrows: [Sample] = []
    for round in 0..<rounds {
        for query in ["s", "sa", "saf", "", "t", "te", "ter", ""] {
            let sample = step("keystroke") { model.searchText = query }
            if round > 0 { typing.append(sample) }
        }
        for _ in 0..<8 {
            let sample = step("arrow") { model.moveSelection(by: 1) }
            if round > 0 { arrows.append(sample) }
        }
    }
    for (name, samples) in [("keystroke", typing), ("arrow", arrows)] {
        report("panel: \(name) to layout", samples.map(\.wall))
        report("panel: \(name) to layout", samples.map(\.work), unit: "Minstr")
        report("panel: \(name) settled main CPU", samples.map(\.settledCPU))
        report("panel: \(name) settled", samples.map(\.settledWork), unit: "Minstr")
    }
    model.searchText = ""
    for _ in 0..<model.filteredApps.count { model.moveSelection(by: 1); pump(0.01) }
    pump(0.3)
    report("panel: footprint, all rows seen", [footprintMB()], unit: "MB")
    window.orderOut(nil)
}

/// Sends real key events through the window and saves a picture after each step.
@MainActor
func snapshotPanel(_ model: LauncherModel, to directory: String) async {
    model.show()
    pump(0.05)
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 760, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
    window.appearance = NSAppearance(named: CommandLine.arguments.contains("--light") ? .aqua : .darkAqua)
    window.backgroundColor = .init(white: 0.12, alpha: 1)
    let host = LauncherPanelView(model: model, onOpenSettings: {})
    window.contentView = host
    window.orderBack(nil)
    pump(0.6)

    func press(_ characters: String, code: UInt16 = 0, modifiers: NSEvent.ModifierFlags = []) {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                characters: modifiers.contains(.command) ? characters.lowercased() : characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
            )!
            if type == .keyDown, modifiers.contains(.command), window.performKeyEquivalent(with: event) { continue }
            window.sendEvent(event)
        }
    }
    func save(_ name: String) {
        pump(0.4)
        print("\(name): query '\(model.searchText)' selection \(model.selection?.name ?? "none")")
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: "\(directory)/\(name).png"))
    }

    model.selection = model.filteredApps.first
    save("1-all")
    press("s"); press("a")
    save("2-typed")
    press("\u{F701}", code: 125)
    save("3-down")
    press("z"); press("q")
    save("4-empty")
    for _ in 0..<4 { press("\u{7F}", code: 51) }
    for _ in 0..<15 { press("\u{F701}", code: 125) }
    save("5-scrolled")
    model.searchText = "saf"
    pump(0.1)
    press("k", code: 40, modifiers: .command)
    save("7-actions")
    press("H", code: 4, modifiers: [.command, .shift])
    save("8-hidden")
    for query in ["night", "export", "find", "wi", "dock", "capture", "record", "dark", "desktop", "sleep", "image", "kill", "color", "screen"] {
        model.searchText = query
        save("6-\(query)")
    }
    for (scope, query) in [(Scope.emoji, "lol"), (.ports, ""), (.uninstall, ""), (.clipboard, "model"), (.processes, "finder"), (.network, "toronto"), (.schedule, "lunch"), (.transcripts, "reply")] {
        model.open(scope)
        while !model.isScopeLoaded { try? await Task.sleep(for: .milliseconds(5)) }
        save("9-\(scope)")
        if scope == .processes {
            press("s", modifiers: .command)
            save("9-processes-memory")
            model.submitSelected()
            save("9-processes-confirm")
            model.toggleProcessSort()
        }
        model.searchText = query
        save("9-\(scope)-\(query)")
        press("\u{1B}", code: 53)
        save("9-\(scope)-escape")
    }
}

final class MenuTarget: NSObject {
    var runs = 0
    @objc func run() { runs += 1 }
}

/// Reads and runs this process's own menu bar through Accessibility.
@MainActor
func checkMenuScanner() async {
    _ = NSApplication.shared
    let target = MenuTarget()
    let bar = NSMenu()
    for title in ["Apple", "File"] {
        let menu = NSMenu(title: title)
        for index in 0..<300 {
            let item = menu.addItem(withTitle: "\(title) Command \(index)", action: #selector(MenuTarget.run), keyEquivalent: index == 0 ? "e" : "")
            item.keyEquivalentModifierMask = [.command, .shift]
            item.target = target
        }
        let holder = bar.addItem(withTitle: title, action: nil, keyEquivalent: "")
        holder.submenu = menu
    }
    NSApp.setActivationPolicy(.regular)
    NSApp.mainMenu = bar
    NSApp.finishLaunching()
    pump(0.3)
    print("trusted: \(AXIsProcessTrusted())")
    let start = Date()
    let items = await MenuScanner.shared.scan(.current)
    print("scanned \(items.count) items in \(Int(Date().timeIntervalSince(start) * 1000)) ms, first: \(items.first?.name ?? "none") \(items.first?.detail ?? "")")
    if let first = items.first {
        await MenuScanner.shared.perform(first.id)
        print("runs after perform: \(target.runs)")
    }
}

let indexer = AppIndexClient.liveValue
var scans: [Double] = []
var scanned: IdentifiedArrayOf<AppEntry> = []
for _ in 0..<15 {
    let start = DispatchTime.now().uptimeNanoseconds
    scanned = await indexer.scan(includeSystemApps: true)
    scans.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
}
print("apps on this Mac: \(scanned.count)")
report("scan: first in process", [scans[0]])
report("scan: repeat", Array(scans.dropFirst()))

var large = scanned
for copy in 1...(1000 / max(1, scanned.count)) {
    for entry in scanned {
        let id = "\(entry.id.rawValue).\(copy)"
        large.append(AppEntry(id: .init(rawValue: id), name: "\(entry.name) \(copy)", bundleID: id, url: entry.url, version: nil))
    }
}

@MainActor
func benchClipboard() async {
    let url = URL.temporaryDirectory.appending(component: "openbench-clips-\(getpid()).sqlite")
    defer {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: URL(filePath: url.path + "-journal"))
        try? FileManager.default.removeItem(at: URL(filePath: url.path + "-wal"))
        try? FileManager.default.removeItem(at: URL(filePath: url.path + "-shm"))
    }
    let store = ClipboardStore(url: url)
    await store.add("seed", sourceName: "Safari", sourceURL: URL(filePath: "/Applications/Safari.app"), at: fixedNow)

    let sources: [(String, String)] = [
        ("Safari", "/Applications/Safari.app"),
        ("Xcode", "/Applications/Xcode.app"),
        ("Terminal", "/System/Applications/Utilities/Terminal.app"),
        ("Notes", "/System/Applications/Notes.app"),
        ("Messages", "/System/Applications/Messages.app"),
        ("Mail", "/System/Applications/Mail.app"),
        ("Finder", "/System/Library/CoreServices/Finder.app"),
        ("Preview", "/System/Applications/Preview.app"),
    ]
    var db: OpaquePointer?
    if sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_exec(db, "BEGIN TRANSACTION;", nil, nil, nil)
        var stmt: OpaquePointer?
        let sql = "INSERT OR REPLACE INTO clips (hash, text, copied, source, path) VALUES (?, ?, ?, ?, ?)"
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            for index in 0..<5000 {
                let repeatCount = index % 10 == 0 ? 150 : 30
                let text = "Clip \(index) " + String(repeating: "let value = Model(\(index)); ", count: repeatCount)
                let hash = Array(SHA256.hash(data: Data(text.utf8)))
                let src = sources[index % sources.count]
                sqlite3_bind_blob(stmt, 1, hash, Int32(hash.count), transient)
                sqlite3_bind_text(stmt, 2, text, Int32(text.utf8.count), transient)
                sqlite3_bind_double(stmt, 3, fixedNow.timeIntervalSince1970 - Double(index) * 100)
                sqlite3_bind_text(stmt, 4, src.0, Int32(src.0.utf8.count), transient)
                sqlite3_bind_text(stmt, 5, src.1, Int32(src.1.utf8.count), transient)
                sqlite3_step(stmt)
                sqlite3_reset(stmt)
            }
            sqlite3_finalize(stmt)
        }
        sqlite3_exec(db, "COMMIT;", nil, nil, nil)
        sqlite3_close_v2(db)
    }

    var loadWall: [Double] = []
    var loadWork: [Double] = []
    var loaded: [AppEntry] = []
    for _ in 0..<6 {
        let i0 = instructions()
        let t0 = DispatchTime.now().uptimeNanoseconds
        loaded = await store.entries(at: fixedNow)
        loadWall.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        loadWork.append(instructions() - i0)
    }
    print("clipboard rows loaded: \(loaded.count)")
    report("5000 clips: store load", loadWall)
    report("5000 clips: store load", loadWork, unit: "Minstr")

    let clips = loaded
    let model = withDependencies { $0.snippetClient.clipboard = { clips } } operation: { LauncherModel() }
    var openWall: [Double] = []
    var openWork: [Double] = []
    for _ in 0..<4 {
        model.leaveScope()
        let i0 = instructions()
        let t0 = DispatchTime.now().uptimeNanoseconds
        model.open(.clipboard)
        while !model.isScopeLoaded { try? await Task.sleep(for: .milliseconds(1)) }
        _ = model.filteredApps
        openWall.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        openWork.append(instructions() - i0)
    }
    report("5000 clips: open + index", openWall)
    report("5000 clips: open + index", openWork, unit: "Minstr")

    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for query in ["", "clip 42", "Model(12", "value", "zzzz", "CLIP 999"] {
        model.searchText = query
        for item in model.filteredApps.prefix(50) {
            for byte in "\(query)|\(item.id.rawValue)\n".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            }
        }
        for byte in "\(model.filteredApps.count)\n".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
    }
    print("digest clips: \(String(hash, radix: 16))")
    model.searchText = ""

    var typingWall: [Double] = []
    var typingWork: [Double] = []
    var arrows: [Double] = []
    for _ in 0..<10 {
        for query in queries {
            let i0 = instructions()
            typingWall.append(milliseconds {
                model.searchText = query
                model.searchChanged()
                _ = model.filteredApps
            })
            typingWork.append(instructions() - i0)
        }
        model.searchText = ""
        model.searchChanged()
        for _ in 0..<10 {
            arrows.append(milliseconds {
                model.moveSelection(by: 1)
                _ = model.filteredApps
            })
        }
    }
    report("5000 clips: keystroke", typingWall)
    report("5000 clips: keystroke", typingWork, unit: "Minstr")
    report("5000 clips: arrow key", arrows)
}

@MainActor
func benchEmoji() async {
    let liveEmoji = SnippetClient.liveValue.emoji
    var scanWall: [Double] = []
    var scanWork: [Double] = []
    var items: [AppEntry] = []
    for _ in 0..<5 {
        let i0 = instructions()
        let t0 = DispatchTime.now().uptimeNanoseconds
        items = await liveEmoji()
        scanWall.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        scanWork.append(instructions() - i0)
    }
    print("emoji count: \(items.count)")
    report("emoji: scan first", [scanWall[0]])
    report("emoji: scan first", [scanWork[0]], unit: "Minstr")
    report("emoji: scan repeat", Array(scanWall.dropFirst()))
    report("emoji: scan repeat", Array(scanWork.dropFirst()), unit: "Minstr")

    let model = withDependencies { $0.snippetClient.emoji = liveEmoji } operation: { LauncherModel() }
    model.show()
    pump(0.05)
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let host = LauncherPanelView(model: model, onOpenSettings: {})
    host.setFrameSize(NSSize(width: 760, height: 480))
    let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 760, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
    pump(0.2)

    var openWall: [Double] = []
    var openWork: [Double] = []
    for _ in 0..<4 {
        model.leaveScope()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let i0 = instructions()
        let t0 = DispatchTime.now().uptimeNanoseconds
        model.open(.emoji)
        while !model.isScopeLoaded { try? await Task.sleep(for: .milliseconds(1)) }
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        openWall.append(Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000)
        openWork.append(instructions() - i0)
    }
    report("emoji: open grid first", [openWall[0]])
    report("emoji: open grid first", [openWork[0]], unit: "Minstr")
    report("emoji: open grid repeat", Array(openWall.dropFirst()))
    report("emoji: open grid repeat", Array(openWork.dropFirst()), unit: "Minstr")

    let emojiQueries = ["", "l", "lo", "lol", "fi", "fire", "ca", "can", "heart", "smi", "zzzz"]
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for query in emojiQueries {
        model.searchText = query
        for item in model.filteredApps.prefix(40) {
            for byte in "\(query)|\(item.id.rawValue)\n".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
            }
        }
        for byte in "\(model.filteredApps.count)\n".utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
    }
    print("digest emoji: \(String(hash, radix: 16))")
    model.searchText = ""
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()

    var keyWall: [Double] = []
    var keyWork: [Double] = []
    for _ in 0..<10 {
        for query in emojiQueries {
            let i0 = instructions()
            keyWall.append(milliseconds {
                model.searchText = query
                model.searchChanged()
                _ = model.filteredApps
            })
            keyWork.append(instructions() - i0)
        }
    }
    report("emoji: search keystroke", keyWall)
    report("emoji: search keystroke", keyWork, unit: "Minstr")

    model.searchText = ""
    model.selection = model.filteredApps.first
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()

    var scrollWall: [Double] = []
    var scrollWork: [Double] = []
    for _ in 0..<30 {
        let i0 = instructions()
        let wall = milliseconds {
            model.moveSelection(rows: 1)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        scrollWall.append(wall)
        scrollWork.append(instructions() - i0)
    }
    report("emoji: scroll row", scrollWall)
    report("emoji: scroll row", scrollWork, unit: "Minstr")

    var arrowWall: [Double] = []
    var arrowWork: [Double] = []
    for _ in 0..<20 {
        let i0 = instructions()
        let wall = milliseconds {
            model.moveSelection(by: 1)
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        arrowWall.append(wall)
        arrowWork.append(instructions() - i0)
    }
    report("emoji: arrow sideways", arrowWall)
    report("emoji: arrow sideways", arrowWork, unit: "Minstr")

    pump(0.3)
    report("emoji: footprint, grid scrolled", [footprintMB()], unit: "MB")
    model.panelDidClose()
    window.contentView?.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
    pump(0.3)
    report("emoji: footprint, after close", [footprintMB()], unit: "MB")
    window.orderOut(nil)
}

@MainActor
func benchMemory(_ model: LauncherModel) async {
    let liveEmoji = SnippetClient.liveValue.emoji
    let liveProcesses = ScopeClient.liveValue.processes
    let memModel = withDependencies {
        $0.snippetClient.emoji = liveEmoji
        $0.scopeClient.processes = liveProcesses
        $0.snippetClient.clipboard = {
            (0..<2000).map { index in
                AppEntry(
                    id: .init(rawValue: "clip:\(index)"), name: "Clip \(index)", bundleID: nil, url: URL(string: "clip:")!, version: nil,
                    snippet: .init(kind: .clipboard, text: "Clip \(index) " + String(repeating: "let value = Model(\(index)); ", count: 30))
                )
            }
        }
    } operation: { LauncherModel() }
    memModel.$appIndex.withLock { $0 = model.appIndex }
    await memModel.task()
    memModel.$appIndex.withLock { $0 = model.appIndex }
    memModel.show()
    pump(0.05)
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let host = LauncherPanelView(model: memModel, onOpenSettings: {})
    host.setFrameSize(NSSize(width: 760, height: 480))
    let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 760, height: 480), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = host
    window.orderBack(nil)
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
    pump(0.3)
    report("memory: after launch", [footprintMB()], unit: "MB")

    for (name, scope) in [("emoji", Scope.emoji), ("clipboard", .clipboard), ("processes", .processes)] {
        let i0 = instructions()
        let t0 = DispatchTime.now().uptimeNanoseconds
        memModel.open(scope)
        while !memModel.isScopeLoaded { try? await Task.sleep(for: .milliseconds(1)) }
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
        let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1_000_000
        let minstr = instructions() - i0
        report("open \(name) to first list", [ms])
        report("open \(name) to first list", [minstr], unit: "Minstr")
        for _ in 0..<15 {
            memModel.moveSelection(rows: 1)
            host.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
        }
        memModel.searchText = "a"
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        CATransaction.flush()
    }
    pump(0.3)
    report("memory: after scopes open", [footprintMB()], unit: "MB")

    memModel.panelDidClose()
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    CATransaction.flush()
    pump(0.5)
    report("memory: after close", [footprintMB()], unit: "MB")
    window.orderOut(nil)
}

if CommandLine.arguments.contains("--clipboard-store") {
    await benchClipboard()
    exit(0)
}
if CommandLine.arguments.contains("--emoji") {
    await benchEmoji()
    exit(0)
}
let real = await makeModel(scanned)
if CommandLine.arguments.contains("--memory") {
    await benchMemory(real)
    exit(0)
}
if CommandLine.arguments.contains("--clipboard") {
    let clips = (0..<5000).map { index in
        AppEntry(
            id: .init(rawValue: "clip:\(index)"), name: "Clip \(index)", bundleID: nil, url: URL(string: "clip:")!, version: nil,
            snippet: .init(kind: .clipboard, text: "Clip \(index) " + String(repeating: "let value = Model(\(index)); ", count: 30))
        )
    }
    let model = withDependencies { $0.snippetClient.clipboard = { clips } } operation: { LauncherModel() }
    model.open(.clipboard)
    while !model.isScopeLoaded { try? await Task.sleep(for: .milliseconds(1)) }
    benchSearch("5000 clips", model, rounds: 10)
    exit(0)
}
if CommandLine.arguments.contains("--menus") {
    await checkMenuScanner()
    exit(0)
}
if let flag = CommandLine.arguments.firstIndex(of: "--query") {
    for query in CommandLine.arguments.dropFirst(flag + 1) {
        real.searchText = query
        let top = real.filteredApps.prefix(4).map { app in app.setting.map { "\(app.name) (\($0.pane))" } ?? app.name }
        print("\(query): \(real.filteredApps.count) results: \(top.joined(separator: " | "))")
    }
    exit(0)
}
if let flag = CommandLine.arguments.firstIndex(of: "--snapshot"), CommandLine.arguments.count > flag + 1 {
    await snapshotPanel(real, to: CommandLine.arguments[flag + 1])
    exit(0)
}
if CommandLine.arguments.contains("--panel") {
    benchPanel(real, rounds: 6)
    exit(0)
}
print("digest real: \(digest(real))")
benchSearch("real", real, rounds: 40)
benchPanel(real, rounds: 4)

let big = await makeModel(large)
print("digest \(large.count): \(digest(big))")
benchSearch("\(large.count) apps", big, rounds: 8)
exit(0)
