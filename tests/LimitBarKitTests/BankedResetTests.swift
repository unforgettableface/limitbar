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
}
