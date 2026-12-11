#if DEBUG
import Foundation
import LimitBarKit

/// App Store screenshots only (DEBUG, `-RoomiesScreenshots`): a believable, fresh-looking set of providers held in
/// memory. Never saved, synced or shown in a release build.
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
                          windows: [w("5-hour", "5h", 38, 2 * 3600 + 1500), w("Week", "w", 57, 3 * 86_400 + 5 * 3600)],
                          measuredAt: fresh),
            ProviderQuota(id: .codex, name: "Codex", product: "Codex CLI", kind: .cli, status: .ok, plan: "ChatGPT Pro",
                          headlineWindowID: "5-hour",
                          windows: [w("5-hour", "5h", 71, 52 * 60), w("Week", "w", 44, 4 * 86_400 + 2 * 3600)],
                          measuredAt: fresh),
            ProviderQuota(id: .gemini, name: "Antigravity", product: "Gemini models", kind: .cli, status: .ok, plan: "AI Pro",
                          headlineWindowID: "5-hour",
                          windows: [w("5-hour", "5h", 16, 3 * 3600 + 600), w("Week", "w", 22, 5 * 86_400)],
                          measuredAt: fresh),
            ProviderQuota(id: .devin, name: "Devin", product: "Devin", kind: .web, status: .ok, plan: "Core",
                          headlineWindowID: "week", windows: [w("Week", "w", 63, 2 * 86_400 + 9 * 3600)],
                          measuredAt: fresh),
            ProviderQuota(id: .muse, name: "Muse", product: "muse.ai", kind: .web, status: .ok, plan: "Plus",
                          headlineWindowID: "week", windows: [w("Week", "w", 9, 6 * 86_400)],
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
