import Foundation
import LimitBarKit

/// Clearly-labelled demo data (origin `.sample`): for the widget gallery, previews and the "Show sample data"
/// switch. Never stored over a real Mac reading (QuotaMerge refuses it).
enum SampleData {
    static let source = SourceDevice(id: "sample-mac", name: "Sample Mac", appVersion: nil)

    static func envelope(now: Date = Date()) -> QuotaEnvelope {
        func w(_ label: String, _ short: String, _ used: Double, _ resetIn: TimeInterval) -> QuotaWindow {
            QuotaWindow(id: QuotaWindow.slug(label), label: label, shortLabel: short,
                        period: QuotaWindow.period(label: label, short: short), usedPercent: used,
                        resetsAt: now.addingTimeInterval(resetIn))
        }
        let providers = [
            ProviderQuota(id: .claude, name: "Claude", product: "Claude Code", kind: .cli, status: .ok, plan: "Max",
                          headlineWindowID: "5-hour",
                          windows: [
                            w("5-hour", "5h", 42, 2 * 3600 + 900),
                            w("Week", "w", 63, 3 * 86_400),
                            w("Duet", "w", 61.5, 4 * 86_400),
                          ],
                          balances: [
                            QuotaBalance(label: "Promotional credit", value: "$38.50 left of $100", usedPercent: 61.5,
                                         footnote: "Refills Mon 12:00 AM · Ends Jan 8"),
                            SyncedUsageSummary(weekTokens: 377_200_000, weekCalls: 810, weekUSD: 111.42,
                                               todayTokens: 42_100_000, todayCalls: 95, todayUSD: 14.20).toBalance(),
                          ],
                          measuredAt: now.addingTimeInterval(-120)),
            ProviderQuota(id: .codex, name: "Codex", product: "Codex CLI", kind: .cli, status: .ok, plan: "ChatGPT Plus",
                          headlineWindowID: "5-hour", windows: [w("5-hour", "5h", 12, 4 * 3600), w("Week", "w", 91, 86_400 + 7200)],
                          balances: [
                            SyncedUsageSummary(weekTokens: 128_400_000, weekCalls: 240, weekUSD: 64.80,
                                               todayTokens: 16_500_000, todayCalls: 31, todayUSD: 8.10).toBalance(),
                          ],
                          measuredAt: now.addingTimeInterval(-50 * 60)),
            ProviderQuota(id: .copilot, name: "Copilot", product: "GitHub Copilot", kind: .cli, status: .ok, plan: "Copilot Pro",
                          headlineWindowID: "premium-requests",
                          windows: [
                            QuotaWindow(id: "premium-requests", label: "Premium requests", shortLabel: "m", period: .month,
                                        usedPercent: 18, resetsAt: now.addingTimeInterval(6 * 86_400)),
                            QuotaWindow(id: "copilot-chat", label: "Copilot Chat", shortLabel: "m", period: .month,
                                        usedPercent: 8, resetsAt: now.addingTimeInterval(6 * 86_400)),
                          ],
                          measuredAt: now.addingTimeInterval(-90)),
            ProviderQuota(id: .cursor, name: "Cursor", product: "Cursor", kind: .web, status: .ok, plan: "Cursor Pro",
                          headlineWindowID: "included-plan",
                          windows: [
                            QuotaWindow(id: "included-plan", label: "Included plan", shortLabel: "m", period: .month,
                                        usedPercent: 34, resetsAt: now.addingTimeInterval(11 * 86_400)),
                            QuotaWindow(id: "auto-pool", label: "Auto pool", shortLabel: "m", period: .month,
                                        usedPercent: 19, resetsAt: now.addingTimeInterval(11 * 86_400)),
                            QuotaWindow(id: "named-models", label: "Named models", shortLabel: "m", period: .month,
                                        usedPercent: 48, resetsAt: now.addingTimeInterval(11 * 86_400)),
                          ],
                          measuredAt: now.addingTimeInterval(-180),
                          subscriptionRenewalAt: now.addingTimeInterval(11 * 86_400)),
            ProviderQuota(id: .kiro, name: "Kiro", product: "Kiro CLI", kind: .cli, status: .ok, plan: "Kiro Pro",
                          headlineWindowID: "monthly-credits",
                          windows: [
                            QuotaWindow(id: "monthly-credits", label: "Monthly credits", shortLabel: "m", period: .month,
                                        usedPercent: 22, resetsAt: now.addingTimeInterval(9 * 86_400)),
                            QuotaWindow(id: "bonus-credits", label: "Bonus credits", shortLabel: "c", period: .credit,
                                        usedPercent: 40, resetsAt: now.addingTimeInterval(32 * 3600)),
                          ],
                          measuredAt: now.addingTimeInterval(-240),
                          promoExpiresAt: now.addingTimeInterval(32 * 3600)),
            ProviderQuota(id: .muse, name: "Muse", product: "muse.ai", kind: .web, status: .ok, plan: "Muse Free",
                          headlineWindowID: "week", windows: [w("Week", "w", 24, 5 * 86_400)],
                          balances: [QuotaBalance(label: "Additional tokens", value: "9.8B tokens left", usedPercent: 1.1)],
                          measuredAt: now.addingTimeInterval(-5 * 3600), isCarriedOver: true),
            ProviderQuota(id: .grok, name: "Grok", product: "Grok Build", kind: .cli, status: .signedOut),
        ]
        return QuotaEnvelope(origin: .sample, generatedAt: now.addingTimeInterval(-60), source: source, providers: providers)
    }

    static func snapshot(now: Date = Date()) -> CompanionSnapshot {
        var s = CompanionSnapshot()
        QuotaMerge.ingest(envelope(now: now), receivedAt: now, into: &s)
        return s
    }
}
