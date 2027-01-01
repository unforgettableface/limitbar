import Foundation
import Testing
@testable import LimitBarKit

@Suite struct ClaudeUsageTextTests {
    // 2026-12-11 18:05 UTC (1:05 PM in New York).
    private let now = ISO8601DateFormatter().date(from: "2026-12-11T18:05:00Z")!
    private func utc(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    @Test func readsResetsWhenAProgressPartSitsBetween() throws {
        let text = """
        You are currently using your subscription to power your Claude Code usage

        Current session: 38% used · 1h 17m of 5h · resets Dec 11 at 4:50pm (America/New_York)
        Current week (all models): 63% used · day 7 of 7 · resets Dec 11 at 6pm (America/New_York)
        """
        let five = try #require(ClaudeUsageText.line("Current session", in: text, now: now))
        #expect(five.used == 38)
        #expect(five.resetsAt == utc("2026-12-11T21:50:00Z"))
        let week = try #require(ClaudeUsageText.line("Current week (all models)", in: text, now: now))
        #expect(week.used == 63)
        #expect(week.resetsAt == utc("2026-12-11T23:00:00Z"))
    }

    @Test func readsTheOlderFormat() throws {
        let text = "Current week (all models): 12% used · resets Dec 14 at 9:10pm (America/New_York)"
        let week = try #require(ClaudeUsageText.line("Current week (all models)", in: text, now: now))
        #expect(week.used == 12)
        #expect(week.resetsAt == utc("2026-12-15T02:10:00Z"))
    }

    @Test func percentWithoutResetStillReads() throws {
        let text = "Current session: 5% used\nCurrent week (all models): 9% used · resets Dec 14 at 9pm (UTC)"
        let five = try #require(ClaudeUsageText.line("Current session", in: text, now: now))
        #expect(five.used == 5)
        #expect(five.resetsAt == nil)      // never borrows the next line's reset
    }

    @Test func weeklySortPutsClaudeFirstWhenItResetsSoonest() throws {
        let text = "Current week (all models): 63% used · day 7 of 7 · resets Dec 11 at 6pm (America/New_York)"
        let claudeReset = try #require(ClaudeUsageText.line("Current week (all models)", in: text, now: now)?.resetsAt)
        func q(_ id: ProviderID, _ reset: Date?) -> ProviderQuota {
            ProviderQuota(id: id, name: id.rawValue, kind: .cli, status: .ok,
                          windows: [QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week,
                                                usedPercent: 10, resetsAt: reset)], measuredAt: now)
        }
        let list = [q(.codex, utc("2026-12-17T09:14:41Z")), q(.muse, utc("2026-12-16T02:39:42Z")), q(.claude, claudeReset)]
        let sorted = ProviderSort.weekSoonest.apply(to: list, now: now) { $0 }
        #expect(sorted.map(\.id) == [.claude, .muse, .codex])
    }
    @Test func explicitYearsPreserveBothResetWindowsAndWeeklyOrder() throws {
        // Synthetic CLI-shaped fixture at the Dec 31 Eastern / Jan 1 UTC boundary.
        let now = utc("2027-01-01T03:24:41Z")
        let text = """
        Current session: 31% used · 1h 16m of 5h · resets Jan 1, 2027 at 2:10am (America/New_York)
        Current week (all models): 64% used · day 7 of 7 · resets Jan 1, 2027 at 6pm (America/New_York)
        """
        let five = try #require(ClaudeUsageText.line("Current session", in: text, now: now))
        let week = try #require(ClaudeUsageText.line("Current week (all models)", in: text, now: now))
        #expect(five.used == 31)
        #expect(five.resetsAt == utc("2027-01-01T07:10:00Z"))
        #expect(week.used == 64)
        #expect(week.resetsAt == utc("2027-01-01T23:00:00Z"))
        func q(_ id: ProviderID, _ reset: Date?) -> ProviderQuota {
            ProviderQuota(id: id, name: id.rawValue, kind: .cli, status: .ok,
                          windows: [QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week,
                                                usedPercent: 10, resetsAt: reset)], measuredAt: now)
        }
        let list = [q(.devin, utc("2027-01-03T08:00:00Z")), q(.codex, utc("2027-01-08T01:51:00Z")),
                    q(.claude, week.resetsAt), q(.grok, nil)]
        #expect(ProviderSort.weekSoonest.apply(to: list, now: now) { $0 }.map(\.id) == [.claude, .devin, .codex, .grok])
    }

    @Test func explicitPastYearDoesNotRollForward() {
        let now = utc("2027-01-01T03:24:41Z")
        #expect(ClaudeUsageText.parseReset("Jan 1, 2026 at 6pm", tz: "America/New_York", now: now)
                == utc("2026-01-01T23:00:00Z"))
        #expect(ClaudeUsageText.parseReset("Jan 1, 2027 at 18:00", tz: "America/New_York", now: now)
                == utc("2027-01-01T23:00:00Z"))
        #expect(ClaudeUsageText.parseReset("Jan 1, 2027 at nonsense", tz: "America/New_York", now: now) == nil)
    }

    @Test func yearlessLegacyFormatStillRollsIntoNextYearInProviderZone() {
        let now = utc("2026-12-31T23:30:00Z")
        #expect(ClaudeUsageText.parseReset("Jan 1 at 6pm", tz: "America/New_York", now: now)
                == utc("2027-01-01T23:00:00Z"))
    }

}
