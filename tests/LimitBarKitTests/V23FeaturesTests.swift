import Foundation
import LimitBarKit
import Testing

@Suite struct V23FeaturesTests {
    private let t0 = Date(timeIntervalSince1970: 1_797_012_300) // Dec 2026 (before Jan 2027 cutoff)

    @Test func bankedResetFourColorReadinessScalesWithCount() {
        func reset(days: Double, count: Int = 1) -> BankedReset {
            BankedReset(provider: "Claude", count: count,
                        date: t0.addingTimeInterval(days * 86_400),
                        includesTime: true, timeZone: .gmt)
        }
        // Single reset thresholds: >6d white (.far), 3–6d green (.goodTime), 1–3d yellow (.getReady), <=1d red (.useNow)
        #expect(reset(days: 10).readiness(at: t0) == .far)
        #expect(reset(days: 6.1).readiness(at: t0) == .far)
        #expect(reset(days: 6.0).readiness(at: t0) == .goodTime)
        #expect(reset(days: 3.5).readiness(at: t0) == .goodTime)
        #expect(reset(days: 3.0).readiness(at: t0) == .getReady)
        #expect(reset(days: 1.5).readiness(at: t0) == .getReady)
        #expect(reset(days: 1.0).readiness(at: t0) == .useNow)
        #expect(reset(days: 0.25).readiness(at: t0) == .useNow)
        #expect(reset(days: -0.5).readiness(at: t0) == .far)

        // Two banked resets double each readiness threshold
        #expect(reset(days: 13, count: 2).readiness(at: t0) == .far)
        #expect(reset(days: 10, count: 2).readiness(at: t0) == .goodTime)
        #expect(reset(days: 5, count: 2).readiness(at: t0) == .getReady)
        #expect(reset(days: 1.8, count: 2).readiness(at: t0) == .useNow)
    }

    @Test func reminderLeadMultiSelectAndFireDates() throws {
        let idA = UUID()
        let idB = UUID()
        var sel = ResetReminderSelections()
        #expect(sel.isEmpty)

        // Single selection
        sel.toggle(.fifteenMin, for: idA)
        #expect(sel.leads(for: idA) == [.fifteenMin])
        #expect(sel.isSelected(.fifteenMin, for: idA))
        #expect(!sel.isSelected(.fiveMin, for: idA))
        #expect(!sel.isEmpty)

        // Multi-select
        sel.toggle(.fiveMin, for: idA)
        sel.toggle(.oneHour, for: idA)
        #expect(sel.leads(for: idA) == [.fiveMin, .fifteenMin, .oneHour])

        // JSON persistence round-trip
        let data = try JSONEncoder().encode(sel)
        let decoded = try JSONDecoder().decode(ResetReminderSelections.self, from: data)
        #expect(decoded == sel)

        // Prune expired reset IDs
        sel.toggle(.thirtyMin, for: idB)
        sel.prune(keeping: [idA])
        #expect(sel.leads(for: idB).isEmpty)
        #expect(sel.leads(for: idA) == [.fiveMin, .fifteenMin, .oneHour])

        // Fire dates before expiry
        let expiry = t0.addingTimeInterval(7200)
        #expect(ResetReminderLead.fiveMin.fireDate(for: expiry) == expiry.addingTimeInterval(-300))
        #expect(ResetReminderLead.fifteenMin.fireDate(for: expiry) == expiry.addingTimeInterval(-900))
        #expect(ResetReminderLead.thirtyMin.fireDate(for: expiry) == expiry.addingTimeInterval(-1800))
        #expect(ResetReminderLead.oneHour.fireDate(for: expiry) == expiry.addingTimeInterval(-3600))
    }

    @Test func wholeDollarFormattingAndSyncedUsageRoundTrip() throws {
        #expect(UsageCost.formatWholeUSD(0) == "$0")
        #expect(UsageCost.formatWholeUSD(-5) == "$0")
        #expect(UsageCost.formatWholeUSD(0.001) == "$0")
        #expect(UsageCost.formatWholeUSD(0.08) == "$1")
        #expect(UsageCost.formatWholeUSD(0.95) == "$1")
        #expect(UsageCost.formatWholeUSD(1.49) == "$1")
        #expect(UsageCost.formatWholeUSD(1.50) == "$2")
        #expect(UsageCost.formatWholeUSD(28.85) == "$29")
        #expect(UsageCost.formatWholeUSD(111.42) == "$111")

        let summary = SyncedUsageSummary(weekTokens: 377_200_000, weekCalls: 810, weekUSD: 111.42,
                                         todayTokens: 42_100_000, todayCalls: 95, todayUSD: 14.20)
        let bal = summary.toBalance()
        #expect(SyncedUsageSummary.isInternalBalance(bal))
        #expect(bal.value == "377.2M · $111")
        let back = try #require(SyncedUsageSummary.from(balances: [bal]))
        #expect(back.weekTokens == 377_200_000)
        #expect(back.weekCalls == 810)
        #expect(abs(back.weekUSD - 111.42) < 0.001)
        #expect(back.todayTokens == 42_100_000)
        #expect(back.todayCalls == 95)
        #expect(abs(back.todayUSD - 14.20) < 0.001)
    }

    @Test func claudeDuetMergeCarriesPromoBalanceAndRetiresAfterCutoff() throws {
        let claude = ProviderReading(
            quota: ProviderQuota(id: .claude, name: "Claude", kind: .cli, status: .ok,
                                 windows: [
                                    QuotaWindow(id: "5-hour", label: "5-hour", shortLabel: "5h", period: .fiveHour, usedPercent: 30, resetsAt: t0.addingTimeInterval(3600)),
                                    QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week, usedPercent: 55, resetsAt: t0.addingTimeInterval(3 * 86_400)),
                                 ],
                                 measuredAt: t0),
            source: mac, generatedAt: t0, origin: .collector
        )
        let duet = ProviderReading(
            quota: ProviderQuota(id: .duet, name: "Claude Duet", kind: .shared, status: .ok,
                                 windows: [
                                    QuotaWindow(id: "duet", label: "Duet", shortLabel: "w", period: .credit, usedPercent: 61.5, resetsAt: t0.addingTimeInterval(4 * 86_400)),
                                 ],
                                 balances: [
                                    QuotaBalance(label: "Promotional credit", value: "$38.50 left of $100", usedPercent: 61.5, footnote: "Refills Mon 12:00 AM · Ends Jan 8"),
                                 ],
                                 measuredAt: t0),
            source: mac, generatedAt: t0, origin: .collector
        )

        // Before Jan 8, 2027 11:59:59 PM PT: merged into 3 bars + promo balance carried over
        let before = ClaudeDuetMerge.apply([claude, duet], now: t0)
        #expect(before.map(\.id) == [.claude])
        let activeCard = try #require(before.first)
        #expect(activeCard.quota.windows.map(\.label) == ["5-hour", "Week", "Duet"])
        #expect(activeCard.quota.balances.contains(where: ClaudeDuetMerge.isDuetPromoBalance))

        // After cutoff (Jan 9, 2027 08:00:00Z): Duet bar & promo balance drop off automatically
        let afterDate = ClaudeDuetMerge.promoCutoff.addingTimeInterval(60)
        let after = ClaudeDuetMerge.apply([claude, duet], now: afterDate)
        #expect(after.map(\.id) == [.claude])
        let retiredCard = try #require(after.first)
        #expect(retiredCard.quota.windows.map(\.label) == ["5-hour", "Week"])
        #expect(!retiredCard.quota.balances.contains(where: ClaudeDuetMerge.isDuetPromoBalance))
    }
}
