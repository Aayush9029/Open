import Foundation

public protocol SearchItem: Identifiable, Equatable, Sendable {
    var id: ID { get }
    var name: String { get }
}
