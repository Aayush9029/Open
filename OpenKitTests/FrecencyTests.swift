import Foundation
import Testing
@testable import OpenKit

@Suite struct FrecencyTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    @Test func zeroLaunchesScoresZero() {
        #expect(Frecency.score(stat: LaunchStat(), now: now) == 0)
        #expect(Frecency.score(stat: LaunchStat(launchCount: 0, lastLaunchedAt: now), now: now) == 0)
    }

    @Test func moreRecentBeatsOlderAtEqualCount() {
        let recent = LaunchStat(launchCount: 3, lastLaunchedAt: now.addingTimeInterval(-3600))
        let old = LaunchStat(launchCount: 3, lastLaunchedAt: now.addingTimeInterval(-60 * 86_400))
        #expect(Frecency.score(stat: recent, now: now) > Frecency.score(stat: old, now: now))
    }

    @Test func moreFrequentBeatsLessAtEqualRecency() {
        let many = LaunchStat(launchCount: 20, lastLaunchedAt: now)
        let few = LaunchStat(launchCount: 2, lastLaunchedAt: now)
        #expect(Frecency.score(stat: many, now: now) > Frecency.score(stat: few, now: now))
    }

    @Test func decaysMonotonicallyWithAge() {
        let ages = [0.0, 1, 7, 30, 90].map { days in
            Frecency.score(stat: LaunchStat(launchCount: 5, lastLaunchedAt: now.addingTimeInterval(-days * 86_400)), now: now)
        }
        for pair in zip(ages, ages.dropFirst()) {
            #expect(pair.0 > pair.1)
        }
    }

    @Test func isDeterministicForEqualInputs() {
        let stat = LaunchStat(launchCount: 7, lastLaunchedAt: now.addingTimeInterval(-12345))
        #expect(Frecency.score(stat: stat, now: now) == Frecency.score(stat: stat, now: now))
    }

    @Test func futureTimestampsDoNotAmplifyScore() {
        // A lastLaunchedAt in the future is clamped to "now" (age >= 0), never boosted past fully-recent.
        let future = LaunchStat(launchCount: 5, lastLaunchedAt: now.addingTimeInterval(10_000))
        let present = LaunchStat(launchCount: 5, lastLaunchedAt: now)
        #expect(Frecency.score(stat: future, now: now) == Frecency.score(stat: present, now: now))
    }
}
