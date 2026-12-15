import Foundation
import Testing
@testable import LimitBarKit

@Suite struct QuotaBacktestTests {
    let cutoff = Date(timeIntervalSince1970: 1_800_000_000)
    func frame(_ minute: Double, _ usage: Double, reset: Double = 60,
               source: String = "fixture", received: Double? = nil, carried: Bool = false,
               dateOnly: Bool = false) -> ProviderReading {
        let window = QuotaWindow(id: "session", label: "Session", shortLabel: "5h", period: .fiveHour,
                                 usedPercent: usage, resetsAt: cutoff.addingTimeInterval(reset * 60),
                                 resetIsDateOnly: dateOnly)
        var quota = ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok, windows: [window],
                                  measuredAt: cutoff.addingTimeInterval(minute * 60))
        quota.isCarriedOver = carried
        return .init(quota: quota, source: SourceDevice(id: source, name: "Fixture"),
                     generatedAt: cutoff.addingTimeInterval((received ?? minute) * 60), origin: .fixture)
    }

    var baseline: ProviderReading { frame(0, 40) }
    var prior: [ProviderReading] { [frame(-90, 10), frame(-60, 20), frame(-30, 30), baseline] }

    @Test func scoresPredictionAndCannotTrainOnFutureOrLateArrivingFrames() {
        let later = frame(30, 75)
        let actual = QuotaBacktest.replay(history: prior, baseline: baseline, cutoff: cutoff, later: later)
        let dirty = QuotaBacktest.replay(history: prior + [later, frame(-10, 90, received: 5)],
                                         baseline: baseline, cutoff: cutoff, later: later)
        #expect(actual == dirty)
        #expect(actual.first?.status == .comparable)
        #expect(actual.first?.forecast == 50)
        #expect(actual.first?.observed == 25)
        #expect(actual.first?.error == 25)
    }

    @Test func refusesKnownOrAmbiguousResetAndChangedIdentity() {
        let examples: [(ProviderReading, QuotaBacktest.Status)] = [
            (frame(60, 40), .resetBoundary), (frame(30, 60, reset: 90), .resetBoundary),
            (frame(30, 60, source: "different"), .seriesChanged), (frame(30, 30), .seriesChanged)
        ]
        for (later, expected) in examples {
            let receipt = QuotaBacktest.replay(history: prior, baseline: baseline, cutoff: cutoff, later: later).first
            #expect(receipt?.status == expected)
            #expect(receipt?.error == nil)
        }
    }

    @Test func refusesMissingCachedOrDateOnlyReadings() {
        for later: ProviderReading? in [nil, frame(30, 50, carried: true), frame(0, 50)] {
            #expect(QuotaBacktest.replay(history: prior, baseline: baseline, cutoff: cutoff,
                                        later: later).first?.status == .observationUnavailable)
        }
        #expect(QuotaBacktest.replay(history: [], baseline: frame(0, 40, dateOnly: true), cutoff: cutoff,
                                    later: frame(30, 60)).first?.status == .insufficientEvidence)
    }
}
