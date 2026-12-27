import Foundation

/// Built-in actions of the launcher itself.
public enum Command: String, Codable, CaseIterable, Sendable {
    case captureArea, captureWindow, captureScreen
    case copyArea, copyWindow, copyScreen
    case recordScreen, recordWindow, recordArea
    case toggleDarkMode, toggleDesktopIcons, keepAwake
    case lockScreen, startScreenSaver, sleepDisplays, sleep, emptyTrash
    case emoji, clipboardHistory, confetti

    public var isScreenshot: Bool {
        switch self {
        case .captureArea, .captureWindow, .captureScreen, .copyArea, .copyWindow, .copyScreen,
             .recordScreen, .recordWindow, .recordArea: true
        default: false
        }
    }

    /// Set for commands that open a list inside the panel instead of running and closing it.
    public var scope: Scope? {
        switch self {
        case .emoji: .emoji
        case .clipboardHistory: .clipboard
        default: nil
        }
    }

    /// `isOn` is the present state of a command that toggles something.
    func title(isOn: Bool) -> String {
        switch self {
        case .captureArea: "Capture Area"
        case .captureWindow: "Capture Window"
        case .captureScreen: "Capture Full Screen"
        case .copyArea: "Capture Area to Clipboard"
        case .copyWindow: "Capture Window to Clipboard"
        case .copyScreen: "Capture Full Screen to Clipboard"
        case .recordScreen: "Record Screen"
        case .recordWindow: "Record Window"
        case .recordArea: "Record Area"
        case .toggleDarkMode: "Toggle Dark Mode"
        case .toggleDesktopIcons: isOn ? "Hide Desktop Icons" : "Show Desktop Icons"
        case .keepAwake: isOn ? "Stop Keeping Mac Awake" : "Keep Mac Awake"
        case .lockScreen: "Lock Screen"
        case .startScreenSaver: "Start Screen Saver"
        case .sleepDisplays: "Sleep Displays"
        case .sleep: "Sleep"
        case .emptyTrash: "Empty Trash"
        case .emoji: "Emoji & Symbols"
        case .clipboardHistory: "Clipboard History"
        case .confetti: "Confetti"
        }
    }

    /// The capture symbols are the ones in the toolbar of Apple's Screenshot app.
    var symbol: String {
        switch self {
        case .captureArea, .copyArea: "rectangle.dashed"
        case .captureWindow, .copyWindow: "macwindow"
        case .captureScreen, .copyScreen: "menubar.dock.rectangle"
        case .recordScreen: "menubar.dock.rectangle.badge.record"
        case .recordWindow: "macwindow.badge.record"
        case .recordArea: "rectangle.dashed.badge.record"
        case .toggleDarkMode: "circle.lefthalf.filled"
        case .toggleDesktopIcons: "menubar.rectangle"
        case .keepAwake: "cup.and.saucer.fill"
        case .lockScreen: "lock.fill"
        case .startScreenSaver: "sparkles.tv.fill"
        case .sleepDisplays: "display"
        case .sleep: "moon.zzz.fill"
        case .emptyTrash: "trash.fill"
        case .emoji: "face.smiling.fill"
        case .clipboardHistory: "list.clipboard.fill"
        case .confetti: "party.popper.fill"
        }
    }

    var keywords: String {
        switch self {
        case .captureArea, .copyArea: "take screenshot area selection region screen shot copy"
        case .captureWindow, .copyWindow: "take screenshot window screen shot copy"
        case .captureScreen, .copyScreen: "take screenshot screen shot copy entire display"
        case .recordScreen: "screen recording video capture entire display"
        case .recordWindow: "screen recording window video capture"
        case .recordArea: "screen recording area video capture selection region"
        case .toggleDarkMode: "darkmode light mode system appearance theme"
        case .toggleDesktopIcons: "toggle desktop show hide icons files"
        case .keepAwake: "caffeinate prevent sleep amphetamine coffee"
        case .lockScreen: "lock mac"
        case .startScreenSaver: "screensaver"
        case .sleepDisplays: "turn off display screen monitor"
        case .sleep: "sleep mac suspend"
        case .emptyTrash: "bin delete"
        case .emoji: "emoticon picker smiley"
        case .clipboardHistory: "copied paste pasteboard"
        case .confetti: "celebrate party"
        }
    }

    public func entry(isOn: Bool = false) -> AppEntry {
        let id = "command:\(rawValue)"
        return AppEntry(
            id: .init(rawValue: id), name: title(isOn: isOn), bundleID: id,
            url: URL(string: id)!, version: nil, command: self
        )
    }
}

/// What the panel searches.
public enum Scope: Sendable {
    case root, emoji, clipboard

    /// Emoji show as a grid of squares, everything else as a list.
    public var columns: Int { self == .emoji ? 10 : 1 }

    public var title: String {
        switch self {
        case .root: "All Apps"
        case .emoji: "Emoji & Symbols"
        case .clipboard: "Clipboard History"
        }
    }

    public var prompt: String {
        switch self {
        case .root: "Search apps, commands, settings and menus"
        case .emoji: "Search emoji"
        case .clipboard: "Search clipboard history"
        }
    }
}
