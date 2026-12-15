#if DEBUG
import Foundation

/// One set of normalized, in-memory scenarios for previews, simulator interaction tests and Mac captures.
/// No provider access, CloudKit writes, or samples in the real history file.
public enum AutopilotFixture: String, CaseIterable, Sendable {
    case surplus, pressure, offline, cold

    public struct Scenario: Sendable {
        public let snapshot: CompanionSnapshot
        public let history: QuotaHistory
        public let now: Date

        public func plan(_ task: QuotaTask) -> QuotaPlan {
            QuotaAutopilot.plan(task: task, readings: snapshot.readings, history: history, now: now)
        }
    }

    public func make(now: Date = Date()) -> Scenario {
        var snapshot = CompanionSnapshot()
        var history = QuotaHistory(origin: .fixture)
        let source = SourceDevice(id: "autopilot-fixture", name: "Demo Mac")
        for i in (self == .cold ? 4 : 0)...4 {
            let at = now.addingTimeInterval(-Double((4 - i) * 30 + 2) * 60)
            func window(_ label: String, _ short: String, _ from: Double, _ to: Double, _ minutes: Double?) -> QuotaWindow {
                QuotaWindow(id: QuotaWindow.slug(label), label: label, shortLabel: short,
                            period: QuotaWindow.period(label: label, short: short),
                            usedPercent: from + (to - from) * Double(i) / 4,
                            resetsAt: minutes.map { now.addingTimeInterval($0 * 60) })
            }
            func quota(_ id: ProviderID, _ name: String, _ windows: [QuotaWindow], banked: [Int] = []) -> ProviderQuota {
                ProviderQuota(id: id, name: name, kind: [.geminiApp, .devin, .muse].contains(id) ? .web : .cli,
                              status: .ok, headlineWindowID: windows.first?.id, windows: windows, measuredAt: at,
                              bankedResets: banked.isEmpty ? nil : banked.map { now.addingTimeInterval(Double($0 * 60)) })
            }
            let providers: [ProviderQuota]
            switch self {
            case .surplus:
                providers = [
                    quota(.claude, "Claude", [window("5-hour", "5h", 53, 89, 130), window("Week", "w", 29, 34, 4320)]),
                    quota(.codex, "Codex", [window("5-hour", "5h", 20, 32, 48), window("Week", "w", 38, 40, 3000)],
                          banked: [180, 180]),
                    quota(.geminiApp, "Gemini", [window("5-hour", "5h", 19, 31, 120), window("Week", "w", 36, 38, 2400)]),
                    quota(.devin, "Devin", [window("Week", "w", 12, 16, 4000)]),
                ]
            case .pressure:
                providers = [
                    quota(.codex, "Codex", [window("5-hour", "5h", 9, 18, 174), window("Week", "w", 87, 98, 2300)],
                          banked: [75]),
                    quota(.claude, "Claude", [window("5-hour", "5h", 20, 38, 160), window("Week", "w", 28, 33, 3500),
                                              window("Sonnet week", "w", 25, 30, 3500)]),
                    quota(.gemini, "Antigravity", [window("Gemini Models", "5h", 47, 66, 130),
                                                    window("Claude and GPT Models", "w", 91, 100, 1200)]),
                ]
            case .offline:
                var claude = quota(.claude, "Claude", [window("Week", "w", 10, 15, 4300)])
                claude.measuredAt = at.addingTimeInterval(-4 * 3600)
                var codex = quota(.codex, "Codex", [window("5-hour", "5h", 10, 16, 140)], banked: [65])
                codex.isCarriedOver = true
                providers = [claude, codex, quota(.devin, "Devin", [window("Week", "w", 99, 100, 215)])]
            case .cold:
                providers = [
                    quota(.codex, "Codex", [window("5-hour", "5h", 0, 14, 294), window("Week", "w", 0, 46, 7100)]),
                    quota(.gemini, "Antigravity", [window("Gemini Models", "5h", 0, 34, 70)]),
                    quota(.muse, "Muse", [window("Week", "w", 0, 48, nil)]),
                ]
            }
            let envelope = QuotaEnvelope(origin: .fixture, generatedAt: at, source: source, providers: providers)
            QuotaMerge.ingest(envelope, receivedAt: at, into: &snapshot)
            history.record(snapshot.readings, now: at)
        }
        return Scenario(snapshot: snapshot, history: history, now: now)
    }
}
#endif
