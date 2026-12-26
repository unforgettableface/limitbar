#if DEBUG
import Foundation
import LimitBarKit

/// App Store & simulator verification fixtures (DEBUG, `-RoomiesScreenshots`): held in memory only.
/// Never saved, synced, or represented as live-account verification.
enum ScreenshotData {
    static var isOn: Bool { ProcessInfo.processInfo.arguments.contains("-RoomiesScreenshots") }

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
                          windows: [w("5-hour", "5h", 86, 52 * 60), w("Week", "w", 44, 4 * 86_400 + 2 * 3600)],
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
            ProviderQuota(id: .copilot, name: "Copilot", product: "GitHub Copilot", kind: .cli, status: .ok, plan: "Copilot Pro",
                          headlineWindowID: "premium-requests",
                          windows: [
                            QuotaWindow(id: "premium-requests", label: "Premium requests", shortLabel: "m", period: .month,
                                        usedPercent: 14, resetsAt: now.addingTimeInterval(6 * 86_400)),
                            QuotaWindow(id: "copilot-chat", label: "Copilot Chat", shortLabel: "m", period: .month,
                                        usedPercent: 6, resetsAt: now.addingTimeInterval(6 * 86_400)),
                          ],
                          measuredAt: fresh),
            ProviderQuota(id: .cursor, name: "Cursor", product: "Cursor", kind: .web, status: .ok, plan: "Cursor Pro",
                          headlineWindowID: "included-plan",
                          windows: [
                            QuotaWindow(id: "included-plan", label: "Included plan", shortLabel: "m", period: .month,
                                        usedPercent: 31, resetsAt: now.addingTimeInterval(11 * 86_400)),
                            QuotaWindow(id: "auto-pool", label: "Auto pool", shortLabel: "m", period: .month,
                                        usedPercent: 18, resetsAt: now.addingTimeInterval(11 * 86_400)),
                            QuotaWindow(id: "named-models", label: "Named models", shortLabel: "m", period: .month,
                                        usedPercent: 46, resetsAt: now.addingTimeInterval(11 * 86_400)),
                          ],
                          measuredAt: fresh,
                          subscriptionRenewalAt: now.addingTimeInterval(11 * 86_400)),
            ProviderQuota(id: .kiro, name: "Kiro", product: "Kiro CLI", kind: .cli, status: .ok, plan: "Kiro Pro",
                          headlineWindowID: "monthly-credits",
                          windows: [
                            QuotaWindow(id: "monthly-credits", label: "Monthly credits", shortLabel: "m", period: .month,
                                        usedPercent: 9, resetsAt: now.addingTimeInterval(9 * 86_400)),
                            QuotaWindow(id: "bonus-credits", label: "Bonus credits", shortLabel: "c", period: .credit,
                                        usedPercent: 35, resetsAt: now.addingTimeInterval(34 * 3600)),
                          ],
                          measuredAt: fresh,
                          promoExpiresAt: now.addingTimeInterval(34 * 3600)),
            ProviderQuota(id: .devin, name: "Devin", product: "Devin", kind: .web, status: .ok, plan: nil,
                          headlineWindowID: "week", windows: [w("Week", "w", 63, 2 * 86_400 + 9 * 3600)],
                          measuredAt: fresh),
            ProviderQuota(id: .muse, name: "Muse", product: "muse.ai", kind: .web, status: .ok, plan: "Muse Free",
                          headlineWindowID: "week", windows: [w("Week", "w", 42, 6 * 86_400)],
                          measuredAt: now.addingTimeInterval(-4 * 3600), isCarriedOver: true),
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
