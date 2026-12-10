import Foundation
import Testing
@testable import LimitBarKit

@Suite struct ResetPacingTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func reading(_ hours: Double, _ used: Double, origin: DataOrigin = .collector,
                         source: String = "Mac", refill: Double = 36, carried: Bool = false) -> ProviderReading {
        let at = now.addingTimeInterval(hours * 3600)
        let window = QuotaWindow(id: "week", label: "Weekly", shortLabel: "w", period: .week,
                                 usedPercent: used, resetsAt: now.addingTimeInterval(refill * 3600))
        return ProviderReading(quota: ProviderQuota(id: .codex, name: "Codex", kind: .cli,
            status: .ok, windows: [window], measuredAt: at, isCarriedOver: carried),
            source: SourceDevice(id: source, name: "Mac"), generatedAt: at, origin: origin)
    }
    private func reset(_ hours: Double = 8, time: Bool = true, provider: String = "Codex") -> BankedReset {
        BankedReset(provider: provider, date: now.addingTimeInterval(hours * 3600), includesTime: time, timeZone: .gmt)
    }
    private func history(used: [Double] = [10, 20, 30]) -> ResetPacing {
        var p = ResetPacing()
        for (h,u) in zip([-12.0, -6.0, 0.0], used) { p.record(reading(h,u), now: now) }
        return p
    }

    @Test func estimatesAndKeepsRefillSeparate() throws {
        let p = history()
        let estimate = try #require(p.estimate(for: reset(), current: reading(0,30), now: now))
        #expect(estimate.remainingPercentAtExpiry == 55)
        #expect(estimate.timeFromExpiryToRefill == 28 * 3600)
        let restored = try JSONDecoder().decode(ResetPacing.self, from: JSONEncoder().encode(p))
        #expect(restored.estimate(for: reset(), current: reading(0,30), now: now) == estimate)
    }

    @Test func expiresOrRefillsAndHoldsWithoutFreshComparableInputs() {
        let p = history()
        #expect(p.estimate(for: reset(-1), current: reading(0,30), now: now) == nil)
        #expect(p.estimate(for: reset(40), current: reading(0,30), now: now) == nil)
        #expect(p.estimate(for: reset(time: false), current: reading(0,30), now: now) == nil)
        #expect(p.estimate(for: reset(provider: "Claude"), current: reading(0,30), now: now) == nil)
        #expect(p.estimate(for: reset(15), current: reading(0,30), now: now.addingTimeInterval(13 * 3600)) == nil)
        #expect(p.estimate(for: reset(), current: reading(0,30, carried: true), now: now) == nil)
        #expect(p.estimate(for: reset(), current: reading(0,30, origin: .fixture), now: now) == nil)
    }

    @Test func rejectsDuplicatesAndDropsHistoryAfterWindowOrSourceChanges() {
        var p = history()
        let accepted1 = p.record(reading(0,30), now: now)
        #expect(!accepted1)
        let accepted2 = p.record(reading(0,33, origin: .sample), now: now)
        #expect(!accepted2)
        let next = now.addingTimeInterval(3600)
        let accepted3 = p.record(reading(1,35, source: "Other"), now: next)
        #expect(accepted3)
        #expect(p.estimate(for: reset(), current: reading(1,35,source:"Other"), now: next) == nil)
        var rollover = history()
        let accepted4 = rollover.record(reading(1,4,refill:48), now: next)
        #expect(accepted4)
        #expect(rollover.estimate(for: reset(), current: reading(1,4,refill:48), now: next) == nil)
        var redeemed = history()
        let accepted5 = redeemed.record(reading(1,8), now: next)
        #expect(accepted5)
        #expect(redeemed.estimate(for: reset(), current: reading(1,8), now: next) == nil)
    }

    @Test func fastPaceAndUncertainty() {
        #expect(history(used:[35,58,80]).estimate(for:reset(),current:reading(0,80),now:now)?.remainingPercentAtExpiry == 0)
        #expect(history(used:[44,60,77]).estimate(for:reset(),current:reading(0,77),now:now) == nil)
        #expect(history(used:[25,25,26]).estimate(for:reset(),current:reading(0,26),now:now) == nil)
    }
}
