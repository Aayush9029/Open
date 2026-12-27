import Foundation
import UniformTypeIdentifiers

/// Built-in actions of the launcher itself.
public enum Command: String, Codable, CaseIterable, Sendable {
    case captureArea, captureWindow, captureScreen, copyArea, copyWindow
    case copyScreen, recordScreen, recordWindow, recordArea
    case toggleDarkMode, toggleDesktopIcons, keepAwake, lockScreen, startScreenSaver
    case sleepDisplays, sleep, emptyTrash, confetti
    case emoji, clipboardHistory
    case killProcess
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
    var symbol: String { info.symbol }
    var keywords: String { info.keywords }

    /// The capture symbols are the ones in the toolbar of Apple's Screenshot app.
    private var info: (group: CommandGroup, title: String, symbol: String, keywords: String) {
        switch self {
        case .captureArea: (.screenshots, "Capture Area", "rectangle.dashed", "take screenshot area selection region screen shot")
        case .captureWindow: (.screenshots, "Capture Window", "macwindow", "take screenshot window screen shot")
        case .captureScreen: (.screenshots, "Capture Full Screen", "menubar.dock.rectangle", "take screenshot screen shot entire display")
        case .copyArea: (.screenshots, "Capture Area to Clipboard", "rectangle.dashed", "take screenshot area selection region screen shot copy")
        case .copyWindow: (.screenshots, "Capture Window to Clipboard", "macwindow", "take screenshot window screen shot copy")
        case .copyScreen: (.screenshots, "Capture Full Screen to Clipboard", "menubar.dock.rectangle", "take screenshot screen shot copy entire display")
        case .recordScreen: (.screenshots, "Record Screen", "menubar.dock.rectangle.badge.record", "screen recording video capture entire display")
        case .recordWindow: (.screenshots, "Record Window", "macwindow.badge.record", "screen recording window video capture")
        case .recordArea: (.screenshots, "Record Area", "rectangle.dashed.badge.record", "screen recording area video capture selection region")
        case .toggleDarkMode: (.system, "Toggle Dark Mode", "circle.lefthalf.filled", "darkmode light mode system appearance theme")
        case .toggleDesktopIcons: (.system, "Show Desktop Icons", "menubar.rectangle", "toggle desktop show hide icons files")
        case .keepAwake: (.system, "Keep Mac Awake", "cup.and.saucer.fill", "caffeinate prevent sleep amphetamine coffee")
        case .lockScreen: (.system, "Lock Screen", "lock.fill", "lock mac")
        case .startScreenSaver: (.system, "Start Screen Saver", "sparkles.tv.fill", "screensaver")
        case .sleepDisplays: (.system, "Sleep Displays", "display", "turn off display screen monitor")
        case .sleep: (.system, "Sleep", "moon.zzz.fill", "sleep mac suspend")
        case .emptyTrash: (.system, "Empty Trash", "trash.fill", "bin delete")
        case .confetti: (.system, "Confetti", "party.popper.fill", "celebrate party")
        case .emoji: (.text, "Emoji & Symbols", "face.smiling.fill", "emoticon picker smiley")
        case .clipboardHistory: (.text, "Clipboard History", "list.clipboard.fill", "copied paste pasteboard")
        case .killProcess: (.processes, "Kill Process", "xmark.octagon.fill", "quit force quit end task activity monitor cpu memory")
        case .pickColor: (.colors, "Pick Color", "eyedropper", "color picker colour hex eyedropper")
        case .imagePNG: (.images, "Convert Image to PNG", "photo.fill", "image modification format images")
        case .imageJPEG: (.images, "Convert Image to JPEG", "photo.fill", "image modification format images jpg")
        case .imageHEIC: (.images, "Convert Image to HEIC", "photo.fill", "image modification format images")
        case .imageWebP: (.images, "Convert Image to WebP", "photo.fill", "image modification format images")
        case .imageAVIF: (.images, "Convert Image to AVIF", "photo.fill", "image modification format images")
        case .imageHalf: (.images, "Scale Image to 50%", "arrow.down.right.and.arrow.up.left", "image modification resize images half smaller")
        case .imageRotate: (.images, "Rotate Image", "rotate.right.fill", "image modification turn images")
        case .imageFlipHorizontally: (.images, "Flip Image Horizontally", "arrow.left.and.right", "image modification mirror images")
        case .imageFlipVertically: (.images, "Flip Image Vertically", "arrow.up.and.down", "image modification mirror images")
        case .imageMetadata: (.images, "Remove Image Metadata", "tag.slash.fill", "image modification strip exif location images")
        case .imageBackground: (.images, "Remove Image Background", "person.crop.rectangle.fill", "image modification cutout transparent images")
        case .ipLocation: (.network, "IP Location", "network", "ip address geolocation my ip lookup domain")
        case .schedule: (.calendar, "My Schedule", "calendar", "calendar events meetings agenda today tomorrow")
        case .joinMeeting: (.calendar, "Join Next Meeting", "video.fill", "calendar event call zoom google meet teams")
        case .petalPaste: (.petal, "Paste Last Transcription", "doc.on.clipboard.fill", "petal last history voice dictation transcript")
        case .petalCopy: (.petal, "Copy Last Transcription", "doc.on.doc.fill", "petal last history voice dictation transcript")
        case .petalHistory: (.petal, "Search Transcriptions", "text.magnifyingglass", "petal history voice dictation transcripts")
        case .petalStart: (.petal, "Start Dictation", "mic.fill", "petal start recording voice transcribe")
        case .petalStop: (.petal, "Stop Dictation", "stop.fill", "petal stop recording voice transcribe")
        case .cleanShotAll: (.cleanShot, "CleanShot All in One", "camera.viewfinder", "capture screenshot")
        case .cleanShotArea: (.cleanShot, "CleanShot Capture Area", "rectangle.dashed", "take screenshot")
        case .cleanShotPreviousArea: (.cleanShot, "CleanShot Capture Previous Area", "arrow.counterclockwise", "take screenshot again")
        case .cleanShotWindow: (.cleanShot, "CleanShot Capture Window", "macwindow", "take screenshot")
        case .cleanShotScreen: (.cleanShot, "CleanShot Capture Full Screen", "menubar.dock.rectangle", "take screenshot fullscreen")
        case .cleanShotScrolling: (.cleanShot, "CleanShot Scrolling Capture", "arrow.up.and.down.square.fill", "take screenshot long page")
        case .cleanShotText: (.cleanShot, "CleanShot Capture Text", "text.viewfinder", "ocr recognize copy")
        case .cleanShotRecord: (.cleanShot, "CleanShot Record Screen", "record.circle", "screen recording video gif")
        case .cleanShotHistory: (.cleanShot, "CleanShot History", "clock.arrow.circlepath", "recent captures")
        case .cleanShotAnnotate: (.cleanShot, "CleanShot Open from Clipboard", "pencil.and.outline", "annotate edit")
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
    case root, emoji, clipboard, processes, network, schedule, transcripts

    /// Emoji show as a grid of squares, everything else as a list.
    public var columns: Int { self == .emoji ? 12 : 1 }

    public var title: String {
        switch self {
        case .root: "All Apps"
        case .emoji: "Emoji & Symbols"
        case .clipboard: "Clipboard History"
        case .processes: "Processes"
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
        case .root, .emoji, .processes, .network: ("No Results", "magnifyingglass", "")
        }
    }
}
