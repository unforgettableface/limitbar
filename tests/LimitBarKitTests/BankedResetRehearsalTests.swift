import Foundation
import Testing
@testable import LimitBarKit

@Suite struct BankedResetRehearsalTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func evaluate(session: Double? = 100, week: Double? = 100, age: Double = 0,
                          first: Double = 600, second: Double = 1800,
                          refill: Double? = 900, job: QuotaTask? = .coding) -> BankedResetRehearsal.Report {
        .initReport(now: now, session: session, week: week, age: age, first: first,
                    second: second, refill: refill, job: job)
    }

    @Test func onlyBothFullUnlocksUseNowAndKeepsSecondSeparate() {
        let eligible = evaluate()
        #expect(eligible.disposition == "Use-now is an eligible option")
        #expect(eligible.nowCase.contains("First"))
        #expect(eligible.evidence.contains("Second stays separate"))
        #expect(eligible.waitCase.contains("at or after First expires"))
        #expect(evaluate(week: 95).disposition == "Hold under the both-full rule")
        #expect(evaluate(session: 95).disposition == "Hold under the both-full rule")
        #expect(evaluate(session: 80, week: 80).disposition == "Try the current allowance")
    }

    @Test func unavailableStaleFutureAndNoJobNeverRecommendUsing() {
        for report in [evaluate(session: nil), evaluate(week: nil), evaluate(age: 301), evaluate(age: -10)] {
            #expect(report.disposition == "Refresh before deciding")
        }
        #expect(evaluate(job: nil).disposition == "Keep the voucher for useful work")
        #expect(evaluate(first: 0, second: 0).disposition == "No voucher to use")
    }

    @Test func rolloverIsNotASecondVoucherAndExpiryIsExact() {
        let later = evaluate(first: -1, refill: 300)
        #expect(later.nowCase.contains("Second"))
        #expect(!later.evidence.contains("First expires"))
        #expect(later.waitCase.contains("does not clear the weekly cap"))
        #expect(evaluate(refill: 600).waitCase.contains("at or after First expires"))
        #expect(evaluate(refill: nil).waitCase.contains("waiting time is unknown"))
    }
}

private extension BankedResetRehearsal.Report {
    static func initReport(now: Date, session: Double?, week: Double?, age: Double, first: Double,
                           second: Double, refill: Double?, job: QuotaTask?) -> Self {
        BankedResetRehearsal.compare(
            now: now,
            reading: .init(sessionUsed: session, weeklyUsed: week, at: now.addingTimeInterval(-age)),
            first: .init("First", expiresAt: now.addingTimeInterval(first)),
            second: .init("Second", expiresAt: now.addingTimeInterval(second)),
            recurring: refill.map { now.addingTimeInterval($0) },
            job: job
        )
    }
}
