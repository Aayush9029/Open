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

    public var isApp: Bool { setting == nil && menuItem == nil }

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

    public var iconURL: URL { menuItem == nil ? setting?.iconURL ?? url : Self.menuIconURL }

    /// Drawn from an SF Symbol, because a menu item has no icon file.
    public static let menuIconURL = URL(string: "symbol:filemenu.and.selection")!
    private static let systemSettingsURL = URL(filePath: "/System/Applications/System Settings.app")

    /// Secondary text after the name: the settings page, or the menu path and its shortcut.
    public var detail: String? {
        if let menuItem {
            return ([menuItem.path.joined(separator: " › ")] + [menuItem.shortcut].compactMap(\.self)).joined(separator: " · ")
        }
        return setting.flatMap { $0.isPane ? nil : $0.pane }
    }

    /// The app a setting or menu item belongs to. `nil` for apps themselves.
    public var source: (name: String, iconURL: URL)? {
        if let menuItem { return (menuItem.appName, url) }
        return setting == nil ? nil : ("System Settings", Self.systemSettingsURL)
    }

    public init(id: ID, name: String, bundleID: String?, url: URL, version: String?, setting: Setting? = nil, menuItem: MenuItem? = nil) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.version = version
        self.setting = setting
        self.menuItem = menuItem
    }
}
