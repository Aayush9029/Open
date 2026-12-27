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

    public var iconURL: URL { setting?.iconURL ?? url }

    public init(id: ID, name: String, bundleID: String?, url: URL, version: String?, setting: Setting? = nil) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.version = version
        self.setting = setting
    }
}
