import Foundation
import Testing
@testable import LimitBarKit

@Suite struct ClaudeDuetMergeTests {
    let now = Date(timeIntervalSince1970: 1_797_012_300)

    func reading(_ id: ProviderID, _ windows: [QuotaWindow]) -> ProviderReading {
        let q = ProviderQuota(id: id, name: id == .duet ? "Claude Duet" : "Claude", kind: .cli,
                              status: .ok, windows: windows, measuredAt: now)
        return ProviderReading(quota: q, source: mac, generatedAt: now, origin: .collector)
    }

    func window(_ id: String, _ period: WindowPeriod, _ used: Double) -> QuotaWindow {
        QuotaWindow(id: id, label: id, shortLabel: id, period: period, usedPercent: used, resetsAt: now.addingTimeInterval(3600))
    }

    @Test func duetFoldsIntoOneClaudeCard() throws {
        let claude = reading(.claude, [window("five-hour", .fiveHour, 31), window("week", .week, 62)])
        let duet = reading(.duet, [window("five-hour", .fiveHour, 31), window("week", .week, 62),
                                   window("promo-credit", .credit, 81)])
        let merged = ClaudeDuetMerge.apply([claude, duet])
        #expect(merged.map(\.id) == [.claude])
        let card = try #require(merged.first)
        #expect(card.quota.windows.map(\.id) == ["five-hour", "week", "promo-credit"])
        #expect(card.quota.headlineWindowID == nil)
    }

    @Test func duetAloneShowsAsClaude() {
        let duet = reading(.duet, [window("promo-credit", .credit, 81)])
        let merged = ClaudeDuetMerge.apply([duet])
        #expect(merged.map(\.id) == [.claude])
        #expect(merged.first?.quota.name == "Claude")
    }

    @Test func trackedCountsClaudeOnce() {
        #expect(ClaudeDuetMerge.tracked([.claude, .duet, .codex]) == [.claude, .codex])
        #expect(ClaudeDuetMerge.tracked([.duet, .codex]) == [.claude, .codex])
    }

    @Test func retiredDuetLeavesTwoClaudeWindows() throws {
        let claude = reading(.claude, [window("five-hour", .fiveHour, 31), window("week", .week, 62)])
        let merged = ClaudeDuetMerge.apply([claude])
        #expect(merged.map(\.id) == [.claude])
        let card = try #require(merged.first)
        #expect(card.quota.windows.map(\.id) == ["five-hour", "week"])
    }
}
