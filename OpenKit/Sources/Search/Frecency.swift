import Foundation

/// Combines how often an app is launched with how recently, decaying old launches
/// so the ranking tracks current habits rather than all-time totals.
public enum Frecency {
    private static let decayDays = 30.0

    public static func score(stat: LaunchStat, now: Date) -> Double {
        guard stat.launchCount > 0 else { return 0 }
        let ageDays = max(0, now.timeIntervalSince(stat.lastLaunchedAt)) / 86_400
        let recency = exp(-ageDays / decayDays)
        let frequency = log2(Double(stat.launchCount) + 1)
        return frequency * (0.3 + 0.7 * recency)
    }
}
