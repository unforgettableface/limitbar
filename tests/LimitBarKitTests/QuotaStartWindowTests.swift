import Foundation
import Testing
@testable import LimitBarKit

@Suite struct QuotaStartWindowTests {
    let origin = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ minute: Double) -> Date { origin.addingTimeInterval(minute * 60) }
    private func reading(_ minute: Double, _ used: Double, reset: Double = 40,
                         generated: Double? = nil) -> ProviderReading {
        let window = QuotaWindow(id: "session", label: "Session", shortLabel: "5h", period: .fiveHour,
                                 usedPercent: used, resetsAt: at(reset))
        let quota = ProviderQuota(id: .codex, name: "Fixture", kind: .cli, status: .ok,
                                   windows: [window], measuredAt: at(minute))
        return ProviderReading(quota: quota, source: SourceDevice(id: "source", name: "Fixture"),
                               generatedAt: at(generated ?? minute), origin: .fixture)
    }

    @Test func freshRefillWitnessPermitsOnlyConditionalStartAndCalibrationNeverCrossesReset() {
        let now = reading(0, 96)
        let result = QuotaStartWindow.evaluate([
            .init(at: at(90), reading: reading(89, 2, reset: 340)),
            .init(at: at(45), reading: reading(44, 2, reset: 340)),
            .init(at: at(0), reading: now)
        ], baseline: now, decisionAt: at(0), history: [reading(-60, 70), reading(-30, 82), now],
        deadline: at(75), heldJobs: [.research], candidate: .coding)
        #expect(result.rows.map(\.state) == [.blocked, .conditional, .missedDeadline])
        #expect(result.earliest?.at == at(45))
        #expect(result.slack == 1800.0)
        #expect(result.earliest?.reason.contains("8 held earlier") == true)
        #expect(result.earliest?.calibration?.status == .resetBoundary)
    }

    @Test func scheduledRefillCannotRescueStaleOrFutureGeneratedReadings() {
        let now = reading(0, 96)
        let result = QuotaStartWindow.evaluate([
            .init(at: at(15), reading: reading(10, 1, reset: 340, generated: 20)),
            .init(at: at(45), reading: now),
            .init(at: at(75), reading: nil)
        ], baseline: now, decisionAt: at(0), history: [], deadline: at(75), heldJobs: [], candidate: .coding)
        #expect(result.rows.allSatisfy { $0.state == .unobserved })
        #expect(result.earliest == nil)
    }

    @Test func doNotJumpThePriorityQueueOrSpendTheSameHeadroomTwice() {
        // A just-opened window avoids a hidden rate estimate; 15 percentage points can fit
        // either coding alone or research alone, not both. Overnight ahead must not be bypassed.
        let now = reading(0, 85, reset: 299)
        for held in [[QuotaTask.research], [.overnight]] {
            let result = QuotaStartWindow.evaluate([.init(at: at(0), reading: now)],
                baseline: now, decisionAt: at(0), history: [], deadline: at(75), heldJobs: held, candidate: .coding)
            #expect(result.rows.first?.state == .blocked)
        }
        let alone = QuotaStartWindow.evaluate([.init(at: at(0), reading: now)],
            baseline: now, decisionAt: at(0), history: [], deadline: at(75), heldJobs: [], candidate: .coding)
        #expect(alone.rows.first?.state == .conditional)
    }
}
