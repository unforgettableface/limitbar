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


    private func codex(_ dates: [Date]?, name: String = "Codex") -> ProviderQuota {
        ProviderQuota(id: .codex, name: name, kind: .cli, status: .ok, bankedResets: dates)
    }

    @Test func reportedResetsGroupByMinuteAndKeepTheirIdentity() {
        let a = instant("2026-12-12T18:42:04Z"), b = instant("2026-12-26T05:46:27Z")
        let rows = BankedReset.reported(by: [codex([b, a, a.addingTimeInterval(20)]), ProviderQuota(id: .claude, name: "Claude", kind: .cli, status: .ok)])
        #expect(rows.map(\.count) == [2, 1])
        #expect(rows.map(\.date) == [a, b])
        #expect(rows.map(\.id) == BankedReset.reported(by: [codex([a, b])]).map(\.id))
        #expect(Set(rows.map(\.id)).count == 2)
        #expect(BankedReset.reported(by: [codex(nil), codex([])]).isEmpty)
    }

    @Test func reportedResetReplacesItsHandEnteredCopyOnly() throws {
        let manual = try BankedReset.parse("""
        ChatGPT | 2026-12-12 13:42 | 1
        Codex | 2026-12-26 | 1
        ChatGPT | 2026-12-30 09:00 | 1
        Claude | 2026-12-12 13:42 | 2
        """, timeZone: et)
        let reported = BankedReset.reported(by: [codex([instant("2026-12-12T18:42:04Z"), instant("2026-12-26T05:46:27Z")])])
        #expect(BankedReset.unreported(manual, reported: reported) == Array(manual[2...]))
        #expect(BankedReset.unreported(manual, reported: []) == manual)
    }

    @Test func resetRunningOutLeadsTheListEvenPastOneDay() {
        let soon = ProviderQuota(id: .claude, name: "Claude", kind: .cli, status: .ok,
                                 windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour,
                                                       usedPercent: 10, resetsAt: now.addingTimeInterval(3600))])
        let cards = [ProviderReading(quota: soon, source: mac, generatedAt: now, origin: .collector)]
        func reset(_ h: Double, _ n: Int) -> BankedReset {
            BankedReset(provider: "Codex", count: n, date: now.addingTimeInterval(h * 3600), includesTime: true, timeZone: .gmt)
        }
        let urgent = reset(40, 2), later = reset(30, 1)
        #expect(ResetDashboardRow.ordered(cards, banked: [later, urgent], sort: .standard, now: now).map(\.id)
                == [.banked(urgent.id), .provider(.claude), .banked(later.id)])
    }

    @Test func bankedResetsSurviveTheEnvelopeAndOlderMacsStayReadable() throws {
        let d = instant("2026-12-12T18:42:04Z")
        func round(_ q: ProviderQuota) throws -> ProviderQuota {
            let e = QuotaEnvelope(origin: .collector, generatedAt: now, source: mac, providers: [q])
            return try QuotaCodec.decode(QuotaCodec.encode(e)).providers[0]
        }
        #expect(try round(codex([d])).bankedResets == [d])
        #expect(try round(codex([])).bankedResets == [])
        #expect(try round(codex(nil)).bankedResets == nil)
    }

    @Test func compactCountdown() {
        let t = Date(timeIntervalSince1970: 1_800_000_000)
        func s(_ left: Double) -> String? { CompactCountdown.text(to: t.addingTimeInterval(left), now: t) }
        #expect([s(20), s(45 * 60), s(20.5 * 3600), s(47 * 3600), s(3.4 * 86_400)] == ["1m", "45m", "20h", "47h", "3d"])
        #expect(s(0) == nil)
    }
}
