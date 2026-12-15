#if DEBUG
import Foundation
import LimitBarKit

enum QuotaAdvisoryExport {
    private struct Packet: Encodable {
        let schema = "roomies.capacity-advice"
        let version = 1
        let origin = "synthetic"
        let generatedAt: Int
        let expiresAt: Int
        let taskClass: String
        let horizonMinutes: Int
        let verdict: String
        let confidence: String
        let reason: String
    }

    static func write(fixture: AutopilotFixture?, task: QuotaTask, now: Date) throws {
        let scenario = fixture?.make(now: now)
        let readings = scenario?.snapshot.readings ?? []
        let history = scenario?.history ?? QuotaHistory(origin: .fixture)
        let single = QuotaAutopilot.plan(task: task, readings: readings, history: history, now: now)
        let chosen = QuotaWorkload.plan([task], readings: readings, history: history, now: now).first?.route
        let verdict = chosen != nil ? "fits" : (single.routes.contains { !$0.windows.isEmpty } ? "defer" : "unknown")
        let reason = switch verdict {
        case "fits": "fits_current_window"
        case "defer": "too_little_modeled_headroom"
        default: "no_eligible_reading"
        }
        let time = Int(now.timeIntervalSince1970)
        let packet = Packet(generatedAt: time, expiresAt: time + 300, taskClass: task.rawValue,
                            horizonMinutes: Int(task.duration / 60), verdict: verdict,
                            confidence: chosen?.confidence.title.lowercased() ?? "unknown", reason: reason)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        FileHandle.standardOutput.write(try encoder.encode(packet))
        print()
    }
}
#endif
