import Foundation
import Tagged

public struct AppEntry: SearchItem, Codable, Hashable {
    public typealias ID = Tagged<AppEntry, String>

    public let id: ID
    public let name: String
    public let bundleID: String?
    public let url: URL
    public let version: String?

    public init(id: ID, name: String, bundleID: String?, url: URL, version: String?) {
        self.id = id
        self.name = name
        self.bundleID = bundleID
        self.url = url
        self.version = version
    }
}
