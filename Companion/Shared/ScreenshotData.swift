#if DEBUG
import Foundation
import LimitBarKit

/// App Store screenshots only (DEBUG, `-RoomiesScreenshots`): a believable, fresh-looking set of providers held in
/// memory. Never saved, synced or shown in a release build.
enum ScreenshotData {
    static var autopilot: AutopilotFixture? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-RoomiesAutopilot"), i + 1 < args.count else { return nil }
        return AutopilotFixture(rawValue: args[i + 1])
    }
    static var isOn: Bool { autopilot != nil || ProcessInfo.processInfo.arguments.contains("-RoomiesScreenshots") }

    static func snapshot(now: Date = Date()) -> CompanionSnapshot {
        func w(_ label: String, _ short: String, _ used: Double, _ resetIn: TimeInterval) -> QuotaWindow {
            QuotaWindow(id: QuotaWindow.slug(label), label: label, shortLabel: short,
                        period: QuotaWindow.period(label: label, short: short), usedPercent: used,
                        resetsAt: now.addingTimeInterval(resetIn))
        }
        let fresh = now.addingTimeInterval(-90)
        let providers = [
            ProviderQuota(id: .claude, name: "Claude", product: "Claude Code", kind: .cli, status: .ok, plan: "Max",
                          headlineWindowID: "5-hour",
                          windows: [
                            w("5-hour", "5h", 38, 2 * 3600 + 1500),
                            w("Week", "w", 57, 3 * 86_400 + 5 * 3600),
                            w("Duet", "w", 61.5, 4 * 86_400),
                          ],
                          balances: [
                            QuotaBalance(label: "Promotional credit", value: "$38.50 left of $100", usedPercent: 61.5,
                                         footnote: "Refills Mon 12:00 AM · Ends Jan 8"),
                            SyncedUsageSummary(weekTokens: 377_200_000, weekCalls: 810, weekUSD: 111.42,
                                               todayTokens: 42_100_000, todayCalls: 95, todayUSD: 14.20).toBalance(),
                          ],
                          measuredAt: fresh),
            ProviderQuota(id: .codex, name: "Codex", product: "Codex CLI", kind: .cli, status: .ok, plan: "ChatGPT Pro",
                          headlineWindowID: "5-hour",
                          windows: [w("5-hour", "5h", 71, 52 * 60), w("Week", "w", 44, 4 * 86_400 + 2 * 3600)],
                          balances: [
                            SyncedUsageSummary(weekTokens: 128_400_000, weekCalls: 240, weekUSD: 64.80,
                                               todayTokens: 16_500_000, todayCalls: 31, todayUSD: 8.10).toBalance(),
                          ],
                          measuredAt: fresh),
            ProviderQuota(id: .gemini, name: "Antigravity", product: "Gemini models", kind: .cli, status: .ok, plan: "AI Pro",
                          headlineWindowID: "gemini-models-5h",
                          windows: [
                            QuotaWindow(id: "gemini-models-5h", label: "Gemini Models", shortLabel: "5h", period: .fiveHour,
                                        usedPercent: 16, resetsAt: now.addingTimeInterval(3 * 3600 + 600)),
                            QuotaWindow(id: "gemini-models-w", label: "Gemini Models", shortLabel: "w", period: .week,
                                        usedPercent: 22, resetsAt: now.addingTimeInterval(5 * 86_400)),
                          ],
                          balances: [
                            SyncedUsageSummary(weekTokens: 1_240_000, weekCalls: 14, weekUSD: 0.78,
                                               todayTokens: 210_000, todayCalls: 3, todayUSD: 0.16).toBalance(),
                          ],
                          measuredAt: fresh),
            ProviderQuota(id: .devin, name: "Devin", product: "Devin", kind: .web, status: .ok, plan: nil,
                          headlineWindowID: "week", windows: [w("Week", "w", 63, 2 * 86_400 + 9 * 3600)],
                          measuredAt: fresh),
            ProviderQuota(id: .muse, name: "Muse", product: "muse.ai", kind: .web, status: .ok, plan: "Muse Free",
                          headlineWindowID: "week", windows: [w("Week", "w", 42, 6 * 86_400)],
                          measuredAt: fresh),
        ]
        var s = CompanionSnapshot()
        QuotaMerge.ingest(QuotaEnvelope(origin: .collector, generatedAt: fresh,
                                        source: SourceDevice(id: "screenshot-mac", name: "MacBook Pro", appVersion: nil),
                                        providers: providers),
                          receivedAt: now, into: &s)
        s.lastSyncAttempt = now; s.lastSyncSuccess = now
        return s
    }
}
#endif
