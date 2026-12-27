import Foundation
import UniformTypeIdentifiers

/// Built-in actions of the launcher itself.
public enum Command: String, Codable, CaseIterable, Sendable {
    case captureArea, captureWindow, captureScreen, copyArea, copyWindow
    case copyScreen, recordScreen, recordWindow, recordArea
    case toggleDarkMode, toggleDesktopIcons, keepAwake, lockScreen, startScreenSaver
    case sleepDisplays, sleep, emptyTrash, confetti
    case emoji, clipboardHistory, symbols, loremIpsum
    case killProcess, openPorts, uninstall
    case pickColor
    case imagePNG, imageJPEG, imageHEIC, imageWebP, imageAVIF
    case imageHalf, imageRotate, imageFlipHorizontally, imageFlipVertically, imageMetadata
    case imageBackground
    case ipLocation
    case schedule, joinMeeting
    case petalPaste, petalCopy, petalHistory, petalStart, petalStop
    case cleanShotAll, cleanShotArea, cleanShotPreviousArea, cleanShotWindow, cleanShotScreen
    case cleanShotScrolling, cleanShotText, cleanShotRecord, cleanShotHistory, cleanShotAnnotate

    /// Set for commands that open a list inside the panel instead of running and closing it.
    public var scope: Scope? {
        switch self {
        case .emoji: .emoji
        case .clipboardHistory: .clipboard
        case .killProcess: .processes
        case .openPorts: .ports
        case .uninstall: .uninstall
        case .symbols: .symbols
        case .ipLocation: .network
        case .schedule: .schedule
        case .petalHistory: .transcripts
        default: nil
        }
    }

    var imageChange: ImageConverter.Change? {
        switch self {
        case .imagePNG: .convert(.png)
        case .imageJPEG: .convert(.jpeg)
        case .imageHEIC: .convert(.heic)
        case .imageWebP: .convert(.webP)
        case .imageAVIF: UTType("public.avif").map { .convert($0) }
        case .imageHalf: .scaleHalf
        case .imageRotate: .rotate
        case .imageFlipHorizontally: .flipHorizontally
        case .imageFlipVertically: .flipVertically
        case .imageMetadata: .removeMetadata
        case .imageBackground: .removeBackground
        default: nil
        }
    }

    /// The link that makes another app do the work.
    var link: URL? {
        let link: String? = switch self {
        case .petalStart: "petal://start"
        case .petalStop: "petal://stop"
        case .cleanShotAll: "cleanshot://all-in-one"
        case .cleanShotArea: "cleanshot://capture-area"
        case .cleanShotPreviousArea: "cleanshot://capture-previous-area"
        case .cleanShotWindow: "cleanshot://capture-window"
        case .cleanShotScreen: "cleanshot://capture-fullscreen"
        case .cleanShotScrolling: "cleanshot://scrolling-capture"
        case .cleanShotText: "cleanshot://capture-text"
        case .cleanShotRecord: "cleanshot://record-screen"
        case .cleanShotHistory: "cleanshot://open-history"
        case .cleanShotAnnotate: "cleanshot://open-from-clipboard"
        default: nil
        }
        return link.flatMap { URL(string: $0) }
    }

    /// `isOn` is the present state of a command that toggles something.
    func title(isOn: Bool) -> String {
        switch self {
        case .toggleDesktopIcons where isOn: "Hide Desktop Icons"
        case .keepAwake where isOn: "Stop Keeping Mac Awake"
        default: info.title
        }
    }

    public var group: CommandGroup { info.group }

    /// Icons are `asset:` for a bundled picture, or `symbol:` with a tile color after `#`.
    var iconURL: URL {
        switch info.icon {
        case "app:petal": PetalHistory.app
        case "app:calendar": URL(filePath: "/System/Applications/Calendar.app")
        default: URL(string: info.icon)!
        }
    }

    var keywords: String { info.keywords }

    /// The capture symbols are the ones in the toolbar of Apple's Screenshot app.
    private var info: (group: CommandGroup, title: String, icon: String, keywords: String) {
        switch self {
        case .captureArea: (.screenshots, "Capture Area", "symbol:rectangle.dashed#blue", "take screenshot area selection region screen shot")
        case .captureWindow: (.screenshots, "Capture Window", "symbol:macwindow#blue", "take screenshot window screen shot")
        case .captureScreen: (.screenshots, "Capture Full Screen", "symbol:menubar.dock.rectangle#blue", "take screenshot screen shot entire display")
        case .copyArea: (.screenshots, "Capture Area to Clipboard", "symbol:rectangle.dashed#teal", "take screenshot area selection region screen shot copy")
        case .copyWindow: (.screenshots, "Capture Window to Clipboard", "symbol:macwindow#teal", "take screenshot window screen shot copy")
        case .copyScreen: (.screenshots, "Capture Full Screen to Clipboard", "symbol:menubar.dock.rectangle#teal", "take screenshot screen shot copy entire display")
        case .recordScreen: (.screenshots, "Record Screen", "symbol:menubar.dock.rectangle.badge.record#red", "screen recording video capture entire display")
        case .recordWindow: (.screenshots, "Record Window", "symbol:macwindow.badge.record#red", "screen recording window video capture")
        case .recordArea: (.screenshots, "Record Area", "symbol:rectangle.dashed.badge.record#red", "screen recording area video capture selection region")
        case .toggleDarkMode: (.system, "Toggle Dark Mode", "symbol:circle.lefthalf.filled#indigo", "darkmode light mode system appearance theme")
        case .toggleDesktopIcons: (.system, "Show Desktop Icons", "asset:desktop-icons", "toggle desktop show hide icons files")
        case .keepAwake: (.system, "Keep Mac Awake", "symbol:cup.and.saucer.fill#brown", "caffeinate prevent sleep amphetamine coffee")
        case .lockScreen: (.system, "Lock Screen", "symbol:lock.fill#orange", "lock mac")
        case .startScreenSaver: (.system, "Start Screen Saver", "symbol:sparkles.tv.fill#purple", "screensaver")
        case .sleepDisplays: (.system, "Sleep Displays", "symbol:display#cyan", "turn off display screen monitor")
        case .sleep: (.system, "Sleep", "symbol:moon.zzz.fill#indigo", "sleep mac suspend")
        case .emptyTrash: (.system, "Empty Trash", "symbol:trash.fill#red", "bin delete")
        case .confetti: (.system, "Confetti", "symbol:party.popper.fill#pink", "celebrate party")
        case .emoji: (.text, "Emoji & Symbols", "symbol:face.smiling.inverse#yellow", "emoticon picker smiley")
        case .clipboardHistory: (.text, "Clipboard History", "symbol:list.clipboard.fill#orange", "copied paste pasteboard")
        case .killProcess: (.processes, "Kill Process", "asset:kill-process", "quit force quit end task activity monitor cpu memory")
        case .pickColor: (.colors, "Pick Color", "asset:color-picker", "color picker colour hex eyedropper")
        case .imagePNG: (.images, "Convert Image to PNG", "asset:image-convert", "image modification format images")
        case .imageJPEG: (.images, "Convert Image to JPEG", "asset:image-convert", "image modification format images jpg")
        case .imageHEIC: (.images, "Convert Image to HEIC", "asset:image-convert", "image modification format images")
        case .imageWebP: (.images, "Convert Image to WebP", "asset:image-convert", "image modification format images")
        case .imageAVIF: (.images, "Convert Image to AVIF", "asset:image-convert", "image modification format images")
        case .imageHalf: (.images, "Scale Image to 50%", "asset:image-scale", "image modification resize images half smaller")
        case .imageRotate: (.images, "Rotate Image", "asset:image-rotate", "image modification turn images")
        case .imageFlipHorizontally: (.images, "Flip Image Horizontally", "asset:image-flip", "image modification mirror images")
        case .imageFlipVertically: (.images, "Flip Image Vertically", "asset:image-flip", "image modification mirror images")
        case .imageMetadata: (.images, "Remove Image Metadata", "asset:image-tool", "image modification strip exif location images")
        case .imageBackground: (.images, "Remove Image Background", "asset:image-background", "image modification cutout transparent images")
        case .ipLocation: (.network, "IP Location", "asset:ip-location", "ip address geolocation my ip lookup domain")
        case .schedule: (.calendar, "My Schedule", "app:calendar", "calendar events meetings agenda today tomorrow")
        case .joinMeeting: (.calendar, "Join Next Meeting", "symbol:video.fill#green", "calendar event call zoom google meet teams")
        case .petalPaste: (.petal, "Paste Last Transcription", "app:petal", "petal last history voice dictation transcript")
        case .petalCopy: (.petal, "Copy Last Transcription", "app:petal", "petal last history voice dictation transcript")
        case .petalHistory: (.petal, "Search Transcriptions", "app:petal", "petal history voice dictation transcripts")
        case .petalStart: (.petal, "Start Dictation", "app:petal", "petal start recording voice transcribe")
        case .petalStop: (.petal, "Stop Dictation", "app:petal", "petal stop recording voice transcribe")
        case .openPorts: (.processes, "Open Ports", "asset:ports", "kill port manager listening localhost server tcp process")
        case .uninstall: (.system, "Uninstall App", "symbol:xmark.app.fill#red", "delete remove application trash")
        case .symbols: (.text, "Search SF Symbols", "asset:sf-symbols", "icons glyphs apple")
        case .loremIpsum: (.text, "Paste Lorem Ipsum", "asset:lorem-ipsum", "placeholder dummy text paragraph")
        case .cleanShotAll: (.cleanShot, "CleanShot All in One", "asset:cleanshot-all", "capture screenshot")
        case .cleanShotArea: (.cleanShot, "CleanShot Capture Area", "asset:cleanshot-area", "take screenshot")
        case .cleanShotPreviousArea: (.cleanShot, "CleanShot Capture Previous Area", "asset:cleanshot-previous", "take screenshot again")
        case .cleanShotWindow: (.cleanShot, "CleanShot Capture Window", "asset:cleanshot-window", "take screenshot")
        case .cleanShotScreen: (.cleanShot, "CleanShot Capture Full Screen", "asset:cleanshot-screen", "take screenshot fullscreen")
        case .cleanShotScrolling: (.cleanShot, "CleanShot Scrolling Capture", "asset:cleanshot-scrolling", "take screenshot long page")
        case .cleanShotText: (.cleanShot, "CleanShot Capture Text", "asset:cleanshot-text", "ocr recognize copy")
        case .cleanShotRecord: (.cleanShot, "CleanShot Record Screen", "asset:cleanshot-record", "screen recording video gif")
        case .cleanShotHistory: (.cleanShot, "CleanShot History", "asset:cleanshot-history", "recent captures")
        case .cleanShotAnnotate: (.cleanShot, "CleanShot Open from Clipboard", "asset:cleanshot-annotate", "annotate edit")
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
    case root, emoji, symbols, clipboard, processes, ports, uninstall, network, schedule, transcripts

    /// Emoji and symbols show as a grid of squares, everything else as a list.
    public var columns: Int { self == .emoji || self == .symbols ? 12 : 1 }

    public var title: String {
        switch self {
        case .root: "All Apps"
        case .emoji: "Emoji & Symbols"
        case .clipboard: "Clipboard History"
        case .processes: "Processes"
        case .ports: "Listening Ports"
        case .uninstall: "Installed Apps"
        case .symbols: "SF Symbols"
        case .network: "IP Location"
        case .schedule: "Today and Tomorrow"
        case .transcripts: "Transcriptions"
        }
    }

    public var prompt: String {
        switch self {
        case .root: "Search apps, commands, settings and menus"
        case .emoji: "Search emoji"
        case .clipboard: "Search clipboard history"
        case .processes: "Search processes"
        case .ports: "Search ports and processes"
        case .uninstall: "Search apps to uninstall"
        case .symbols: "Search symbols"
        case .network: "Enter an IP address or domain"
        case .schedule: "Search events"
        case .transcripts: "Search transcriptions"
        }
    }

    public var emptyMessage: (title: String, symbol: String, detail: String) {
        switch self {
        case .clipboard: ("No Clipboard History", "list.clipboard", "Text you copy will appear here.")
        case .schedule: ("No Upcoming Events", "calendar", "Nothing is scheduled for today or tomorrow. If that’s wrong, check calendar access in System Settings.")
        case .transcripts: ("No Transcriptions", "waveform", "Text you dictate with Petal will appear here.")
        case .ports: ("No Open Ports", "network", "None of your processes is listening on a port.")
        case .root, .emoji, .symbols, .processes, .uninstall, .network: ("No Results", "magnifyingglass", "")
        }
    }
}
