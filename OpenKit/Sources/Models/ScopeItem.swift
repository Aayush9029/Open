import Foundation

/// A row of a list that a command opens, such as a process or an event.
public struct ScopeItem: Codable, Hashable, Sendable {
    public enum Action: Codable, Hashable, Sendable {
        case quit(pid: Int32)
        case forceQuit(pid: Int32)
        case open(URL)
        case copy(String)
    }

    public let action: Action
    public let iconURL: URL
    public let detail: String?
    public let sourceName: String?
    public let sourceURL: URL?
    public let process: ProcessUsage?

    static let joinTitle = "Join"

    public init(
        action: Action, iconURL: URL, detail: String? = nil, sourceName: String? = nil, sourceURL: URL? = nil,
        process: ProcessUsage? = nil
    ) {
        self.action = action
        self.iconURL = iconURL
        self.detail = detail
        self.sourceName = sourceName
        self.sourceURL = sourceURL
        self.process = process
    }
}

extension AppEntry {
    static func item(id: String, name: String, _ item: ScopeItem) -> AppEntry {
        AppEntry(id: .init(rawValue: id), name: name, bundleID: nil, url: item.iconURL, version: nil, item: item)
    }
}
