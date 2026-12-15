import Foundation

/// Alternative start times, never simultaneous bookings or credit for a promised refill.
public enum QuotaStartWindow {
    public struct Frame: Sendable {
        public let at: Date
        public let reading: ProviderReading?
        public init(at: Date, reading: ProviderReading?) { self.at = at; self.reading = reading }
    }

    public enum State: String, Sendable { case conditional, blocked, unobserved, missedDeadline }

    public struct Row: Identifiable, Equatable, Sendable {
        public var id: Date { at }
        public let at: Date
        public let state: State
        public let reason: String
        public let calibration: QuotaBacktest.Receipt?
    }

    public struct Result: Equatable, Sendable {
        public let rows: [Row]
        public let deadline: Date
        public var earliest: Row? { rows.first { $0.state == .conditional } }
        public var slack: TimeInterval? { earliest.map { deadline.timeIntervalSince($0.at) } }
    }

    /// All frames are independent possible start points; the same priority queue is replayed
    /// at each frame. A sample generated after its candidate time must never affect the result.
    public static func evaluate(_ frames: [Frame], baseline: ProviderReading, decisionAt: Date,
                                history: [ProviderReading], deadline: Date,
                                heldJobs: [QuotaTask], candidate: QuotaTask) -> Result {
        let bounded = Array(frames.prefix(8)).filter { $0.at >= decisionAt }.sorted { $0.at < $1.at }
        var seen = Set<Date>()
        let rows = bounded.filter { seen.insert($0.at).inserted }.map { frame -> Row in
            func row(_ state: State, _ reason: String, _ receipt: QuotaBacktest.Receipt? = nil) -> Row {
                Row(at: frame.at, state: state, reason: reason, calibration: receipt)
            }
            guard frame.at <= deadline else { return row(.missedDeadline, "After the launch deadline.") }
            guard let reading = frame.reading, reading.generatedAt <= frame.at, reading.origin == .fixture,
                  baseline.origin == .fixture, reading.id == baseline.id, reading.source.id == baseline.source.id,
                  reading.freshness(now: frame.at) == .fresh,
                  let measured = reading.quota.measuredAt, measured <= reading.generatedAt,
                  reading.quota.status == .ok, !reading.quota.isCarriedOver else {
                return row(.unobserved, "Wait for a fresh reading. A scheduled refill is not proof of capacity.")
            }
            var asOf = QuotaHistory(origin: .fixture)
            for old in history.filter({
                $0.generatedAt <= decisionAt && ($0.quota.measuredAt ?? .distantFuture) <= decisionAt &&
                $0.id == baseline.id && $0.source.id == baseline.source.id
            }).sorted(by: { $0.generatedAt < $1.generatedAt }).suffix(288) {
                asOf.record([old], now: old.generatedAt)
            }
            let jobs = Array(heldJobs.prefix(QuotaWorkload.maxJobs - 1)) + [candidate]
            let decisions = QuotaWorkload.plan(jobs, readings: [reading], history: asOf, now: frame.at)
            let forecast = frame.at == decisionAt ? nil : QuotaBacktest.replay(history: history, baseline: baseline,
                        cutoff: decisionAt, later: reading).first
            guard let plan = decisions.last, plan.route != nil else {
                return row(.blocked, decisions.last?.reason ?? "The job does not fit.", forecast)
            }
            guard decisions.dropLast().allSatisfy({ $0.route != nil }) else {
                return row(.blocked, "Higher-priority work does not fit yet; do not jump the queue.", forecast)
            }
            return row(.conditional, plan.reason, forecast)
        }
        return Result(rows: rows, deadline: deadline)
    }
}
