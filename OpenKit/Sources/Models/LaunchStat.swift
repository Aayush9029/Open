import Foundation

public struct LaunchStat: Codable, Hashable, Sendable {
    public var launchCount: Int
    public var lastLaunchedAt: Date

    public init(launchCount: Int = 0, lastLaunchedAt: Date = .distantPast) {
        self.launchCount = launchCount
        self.lastLaunchedAt = lastLaunchedAt
    }

    public mutating func record(at now: Date) {
        launchCount += 1
        lastLaunchedAt = now
    }
}
