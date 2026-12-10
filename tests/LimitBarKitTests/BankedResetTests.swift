import Foundation
import LimitBarKit
import Testing

@Suite struct BankedResetTests {
    private let et = TimeZone(identifier: "America/New_York")!
    private func instant(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func sortsStandaloneExpiriesAndKeepsDateOnlyHonest() throws {
        let rows = try BankedReset.parse("""
        Codex | 2027-01-22 | 1
        Codex | 2027-01-09 13:42 | 1
        Claude | 2027-01-07 17:00 | 1
        Claude | 2027-01-12 23:59 | 2
        """, timeZone: et)
        let rightNow = instant("2027-01-07T12:00:00Z")
        let active = BankedReset.active(rows, at: rightNow)
        #expect(active.map(\.provider) == ["Claude", "Codex", "Claude", "Codex"])
        #expect(active.map(\.count) == [1, 1, 2, 1])
        #expect(active[0].date == instant("2027-01-07T22:00:00Z"))
        #expect(active[0].isUrgent(at: rightNow))
        #expect(active[3].expiryBoundary == instant("2027-01-23T05:00:00Z"))
        #expect(!active[3].includesTime)
        #expect(!active[3].isUrgent(at: instant("2027-01-22T22:00:00Z")))
        #expect(BankedReset.active(rows, at: active[0].date).count == 3)
        #expect(BankedReset.active(rows, at: active[3].expiryBoundary).isEmpty)
        #expect(ResetDashboardRow.ordered([], banked: rows, sort: .standard, now: rightNow).map(\.id) ==
                active.map { .banked($0.id) })
    }

    @Test func validDateOnlyBoundariesRespectDaylightSaving() throws {
        let rows = try BankedReset.parse("Claude | 2027-03-14 | 2", timeZone: et)
        #expect(rows[0].expiryBoundary.timeIntervalSince(rows[0].date) == 23 * 3600)
    }

    @Test func importValidationAndIdempotentRoundTrip() throws {
        #expect(throws: BankedReset.ImportError.self) {
            try BankedReset.parse("Claude | 2027-02-30 | 1", timeZone: et)
        }
        #expect(throws: BankedReset.ImportError.self) {
            try BankedReset.parse("Claude | 2027-01-07 17:00 | 0", timeZone: et)
        }
        let first = try BankedReset.parse("Claude | 2027-01-07 17:00 | 1", timeZone: et)
        let update = try BankedReset.parse("claude | 2027-01-07 17:00 | 2", timeZone: et)
        let merged = BankedReset.merging(update, into: first)
        #expect(merged.map(\.id) == first.map(\.id))
        #expect(merged.map(\.count) == [2])
        #expect(BankedReset.merging(update, into: merged) == merged)
        #expect(try JSONDecoder().decode([BankedReset].self, from: JSONEncoder().encode(merged)) == merged)
    }

    @Test func sortsBankedRowsWithoutReorderingTrackersOrAddingRoutineResets() throws {
        let cards = [ProviderReading(quota: provider(.claude), source: mac, generatedAt: now, origin: .collector),
                     ProviderReading(quota: provider(.codex), source: mac, generatedAt: now, origin: .collector)]
        let resets = try BankedReset.parse("Claude | 2026-12-08 17:00 | 1\nCodex | 2026-12-12 | 1", timeZone: .gmt)
        let sorted = ProviderSort.standard.apply(to: cards, now: now).map { ResetDashboardRow.Key.provider($0.id) }
        let rows = ResetDashboardRow.ordered(cards, banked: resets, sort: .standard, now: now).map(\.id)
        #expect(rows == [.banked(resets[0].id)] + sorted + [.banked(resets[1].id)])
    }

    @Test func useTimingTurnsYellowThenRedAsTheDeadlineNears() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func r(_ hours: Double, count: Int = 1) -> BankedReset {
            BankedReset(provider: "Codex", count: count, date: t0.addingTimeInterval(hours * 3600), includesTime: true, timeZone: .gmt)
        }
        #expect(r(100).useTiming(at: t0) == .later)
        #expect(r(72).useTiming(at: t0) == .startUsing)
        #expect(r(25).useTiming(at: t0) == .startUsing)
        #expect(r(24).useTiming(at: t0) == .runningOut)
        #expect(r(-1).useTiming(at: t0) == .later)
        #expect(r(100, count: 2).useTiming(at: t0) == .startUsing, "two resets need twice the lead time")
        #expect(r(41.5).countdown(at: t0) == "41 h")
        #expect(r(123).countdown(at: t0) == "5 d 3 h")
        #expect(r(0.5).countdown(at: t0) == "30 min")
        #expect(r(-1).countdown(at: t0) == nil)
    }

}
