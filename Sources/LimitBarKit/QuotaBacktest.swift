import Foundation

/// Time-separated evidence for a single originally observed window. No account or source id is exported.
public enum QuotaBacktest {
    public enum Status: String, Sendable {
        case comparable, insufficientEvidence, observationUnavailable, resetBoundary, seriesChanged
    }

    public struct Receipt: Equatable, Identifiable, Sendable {
        public let id: String
        public let window: String
        public let status: Status
        public let forecast: Double?
        public let observed: Double?
        public let confidence: ForecastConfidence?
        public var error: Double? {
            guard let forecast, let observed else { return nil }
            return forecast - observed
        }
    }

    /// Train on frames received and measured by the cutoff. The later frame is observed only,
    /// never training data. The target must be a real measurement time, not a last-known cache.
    public static func replay(history frames: [ProviderReading], baseline: ProviderReading,
                              cutoff: Date, later: ProviderReading?) -> [Receipt] {
        let quota = baseline.quota
        var history = QuotaHistory(origin: baseline.origin)
        let training = frames.filter {
            $0.origin == baseline.origin && $0.id == baseline.id && $0.source.id == baseline.source.id &&
            $0.generatedAt <= cutoff && ($0.quota.measuredAt ?? .distantFuture) <= cutoff
        }.sorted { $0.generatedAt < $1.generatedAt }
        for frame in training.suffix(288) {
            history.record([frame], now: frame.generatedAt)
        }
        return quota.windows.map { w in
            func receipt(_ status: Status, forecast: Double? = nil, observed: Double? = nil,
                         confidence: ForecastConfidence? = nil) -> Receipt {
                Receipt(id: w.id, window: w.label, status: status, forecast: forecast,
                        observed: observed, confidence: confidence)
            }
            guard baseline.origin != .unknown, baseline.generatedAt <= cutoff,
                  quota.status == .ok, !quota.isCarriedOver, baseline.freshness(now: cutoff) == .fresh,
                  let measured = quota.measuredAt, measured <= baseline.generatedAt,
                  let used = w.usedPercent.flatMap(QuotaWindow.validPercent),
                  quota.windows.filter({ $0.id == w.id }).count == 1,
                  let reset = w.resetsAt, reset > cutoff, !w.resetIsDateOnly
            else { return receipt(.insufficientEvidence) }
            guard let later, later.quota.status == .ok, !later.quota.isCarriedOver,
                  let target = later.quota.measuredAt, target > cutoff, target <= later.generatedAt
            else { return receipt(.observationUnavailable) }
            guard later.id == baseline.id, later.source.id == baseline.source.id, later.origin == baseline.origin
            else { return receipt(.seriesChanged) }
            guard target < reset else { return receipt(.resetBoundary) }
            let matches = later.quota.windows.filter { $0.id == w.id && $0.period == w.period && $0.label == w.label }
            guard matches.count == 1, let after = matches.first,
                  let actual = after.usedPercent.flatMap(QuotaWindow.validPercent)
            else { return receipt(.observationUnavailable) }
            guard after.resetsAt == reset, !after.resetIsDateOnly else { return receipt(.resetBoundary) }
            guard actual >= used else { return receipt(.seriesChanged) }
            let estimate = WindowForecast(w, used: used, reading: baseline, measured: measured, history: history, now: cutoff)
            guard let pace = estimate.pace else { return receipt(.insufficientEvidence) }
            let span = estimate.basis == .windowAverage
                ? (w.period.length ?? 0) - reset.timeIntervalSince(measured) : estimate.span
            let eligibleHorizon = min(86_400, max(3600, span * 3))
            guard target.timeIntervalSince(measured) <= eligibleHorizon else { return receipt(.insufficientEvidence) }
            return receipt(.comparable, forecast: max(0, 100 - used - pace * target.timeIntervalSince(measured) / 3600),
                           observed: 100 - actual, confidence: estimate.confidence)
        }
    }
}
