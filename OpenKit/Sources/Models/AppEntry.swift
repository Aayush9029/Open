import Foundation
import Tagged

public struct AppEntry: SearchItem, Codable, Hashable {
    public typealias ID = Tagged<AppEntry, String>

    public let id: ID
    public let name: String
    public let bundleID: String?
    public let url: URL
    public let version: String?
    /// Set when the entry opens a place in System Settings instead of an app.
    public let setting: Setting?

    /// Set when the entry runs a menu bar command of the app at `url`.
    public let menuItem: MenuItem?

    public struct MenuItem: Codable, Hashable, Sendable {
        public let appName: String
        public let path: [String]
        public let shortcut: String?

        public init(appName: String, path: [String], shortcut: String?) {
            self.appName = appName
            self.path = path
            self.shortcut = shortcut
        }
    }

    /// Set when the entry is one of the launcher's own actions.
    public let command: Command?

    /// Set when the entry inserts text into the app in use.
    public let snippet: Snippet?

    /// Set when the entry is a row of a list that a command opened.
    public let item: ScopeItem?

    public struct Snippet: Codable, Hashable, Sendable {
        public enum Kind: String, Codable, Sendable { case emoji, clipboard }

        public let kind: Kind
        public let text: String
        public let keywords: String
        public let sourceName: String?
        public let sourceURL: URL?
        /// Row of a clipboard entry whose `text` can be shortened.
        public let storedID: Int64?
        /// Shown at the end of the row, such as the time of a transcription.
        public let note: String?

        public init(
            kind: Kind, text: String, keywords: String = "",
            sourceName: String? = nil, sourceURL: URL? = nil, storedID: Int64? = nil,
            note: String? = nil
        ) {
            self.kind = kind
            self.text = text
            self.keywords = keywords
            self.sourceName = sourceName
            self.sourceURL = sourceURL
            self.storedID = storedID
            self.note = note
        }
    }

    public var isApp: Bool { !needsQuery && snippet == nil && item == nil }
    static let folderPrefix = "folder:"
    static let finderURL = URL(filePath: "/System/Library/CoreServices/Finder.app")
    public var isFolder: Bool { bundleID?.hasPrefix(Self.folderPrefix) == true }
    /// Settings, menu items and commands wait until something is typed.
    var needsQuery: Bool { setting != nil || menuItem != nil || command != nil }

    /// Usage counts are kept for everything except clipboard entries, which expire within a week.
    var statKey: String? { bundleID ?? (snippet?.kind == .emoji ? id.rawValue : nil) }

    public struct Setting: Codable, Hashable, Sendable {
        public let pane: String
        public let isPane: Bool
        public let keywords: String
        public let iconURL: URL

        public init(pane: String, isPane: Bool, keywords: String, iconURL: URL) {
            self.pane = pane
            self.isPane = isPane
            self.keywords = keywords
            self.iconURL = iconURL
        }
    }

    /// `symbol:` and `emoji:` icons are drawn, because these entries have no icon file.
    public var iconURL: URL {
        if menuItem != nil { return Self.menuIconURL }
        if let command { return command.iconURL }
        if let item { return item.iconURL }
        if let snippet {
            if snippet.kind == .clipboard { return Self.clipURL }
            return URL(string: "emoji:\(snippet.text.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? snippet.text)") ?? url
        }
        return setting?.iconURL ?? url
    }

    /// Copied text says more than an icon in front of it.
    public var hasIcon: Bool { snippet?.kind != .clipboard }

    public static let menuIconURL = URL(string: "symbol:filemenu.and.selection#gray")!
    static let clipURL = URL(string: "clip:")!
    private static let systemSettingsURL = URL(filePath: "/System/Applications/System Settings.app")

    /// Secondary text after the name: the settings page, or the menu path and its shortcut.
    public var detail: String? {
        if let menuItem {
            return ([menuItem.path.joined(separator: " › ")] + [menuItem.shortcut].compactMap(\.self)).joined(separator: " · ")
        }
        if let item { return item.detail }
        return setting.flatMap { $0.isPane ? nil : $0.pane }
    }

    /// `detail` for display. The path stays out of `detail`, because that text is searched and
    /// every path has parts such as "Contents/MacOS".
    public var subtitle: String? {
        guard let process = item?.process else { return detail }
        return [detail, (process.path as NSString).abbreviatingWithTildeInPath].compactMap(\.self).joined(separator: " · ")
    }

    /// Shown in front of the source icon: what kind of result this is, or the time of a transcription.
    public var note: String? {
        if setting != nil { return "System Settings" }
        if menuItem != nil { return "Menu Item" }
        return snippet?.note
    }

    /// Where the entry lives, shown as an icon at the end of its row. `nil` for apps themselves
    /// and for commands of the system.
    public var source: (name: String, iconURL: URL)? {
        if let menuItem { return (menuItem.appName, url) }
        if let command { return command.group.source }
        if let item {
            guard let name = item.sourceName, let url = item.sourceURL else { return nil }
            return (name, url)
        }
        if let snippet {
            guard let name = snippet.sourceName, let url = snippet.sourceURL else { return nil }
            return (name, url)
        }
        return setting == nil ? nil : ("System Settings", Self.systemSettingsURL)
    }

    public init(
        id: ID, name: String, bundleID: String?, url: URL, version: String?, setting: Setting? = nil, menuItem: MenuItem? = nil,
        command: Command? = nil, snippet: Snippet? = nil, item: ScopeItem? = nil
    ) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.version = version
        self.setting = setting
        self.menuItem = menuItem
        self.command = command
        self.snippet = snippet
        self.item = item
    }
}
