import Foundation

public enum ForecastConfidence: Int, Encodable, Comparable, Sendable {
    case low, medium, high

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
    public var title: String {
        switch self { case .low: "Low"; case .medium: "Medium"; case .high: "High" }
    }
    public func encode(to encoder: Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode(title.lowercased())
    }
}

/// Each projection is about ONE window. Percentages of different windows have different denominators.
public struct WindowForecast: Equatable, Encodable, Sendable, Identifiable {
    public enum Basis: String, Encodable, Sendable {
        case observed, windowAverage, snapshot
    }

    public let id: String
    public let label: String
    public let period: WindowPeriod
    public let measuredAt: Date
    public let remaining: Double
    public let resetsAt: Date?
    public let dateOnly: Bool
    public let basis: Basis
    public let confidence: ForecastConfidence
    public let sampleCount: Int
    public let span: TimeInterval
    /// Percentage points per hour, never tokens per hour or percent of the remaining allowance.
    public let pace: Double?
    public let estimatedRemainingNow: Double
    /// Only within the current window and the forecast horizon. Can be past if the reading needs rechecking.
    public let exhaustion: Date?
    /// Nil means insufficient evidence. Zero means on track to hit the cap by the normal reset.
    public let unusedAtReset: Double?

    init(_ w: QuotaWindow, used: Double, reading: ProviderReading, measured: Date, history: QuotaHistory, now: Date) {
        id = w.id
        period = w.period
        label = switch w.period {
        case .fiveHour: "5h"
        case .week: "Week"
        case .day: "Day"
        case .month: "Month"
        case .credit, .other: w.label
        }
        measuredAt = measured
        remaining = 100 - used
        resetsAt = w.resetsAt
        dateOnly = w.resetIsDateOnly

        let run = history.points(for: reading, window: w, date: measured, used: used)
        let first = run[0]
        let interval = measured.timeIntervalSince(first.date)
        let delta = used - first.used
        sampleCount = run.count
        var rate: Double?
        var evidence = ForecastConfidence.low
        var source = Basis.snapshot
        var duration = interval
        if let reset = w.resetsAt, !w.resetIsDateOnly, reset > now {
            // Keep a flat recent series flat. Do not turn a single unchanged poll into a zero burn rate.
            if interval >= 15 * 60 && (delta >= 1 || (run.count >= 3 && interval >= 30 * 60)) {
                rate = delta * 3600 / interval
                source = .observed
                if run.count >= 3 && interval >= 30 * 60 { evidence = .medium }
                if run.count >= 4 && interval >= 3600 && delta >= 2 {
                    let deviations = run.map { abs($0.used - first.used - delta * $0.date.timeIntervalSince(first.date) / interval) }
                    if deviations.max() ?? .infinity <= max(1, delta * 0.20) { evidence = .high }
                }
            } else if let length = w.period.length, w.period != .month, used > 0 {
                // Cold start: only infer the opening time for a plausible fixed-length window.
                let elapsed = length - reset.timeIntervalSince(measured)
                if elapsed >= max(20 * 60, length * 0.05), elapsed < length {
                    rate = used * 3600 / elapsed
                    duration = elapsed
                    source = .windowAverage
                }
            }
        }
        span = duration
        basis = source
        pace = rate
        let age = now.timeIntervalSince(measured)
        let horizon = min(86_400, max(3600, 3 * duration))
        if age > 15 * 60 { evidence = min(.medium, evidence) }
        confidence = evidence
        estimatedRemainingNow = max(0, remaining - (rate ?? 0) * age / 3600)
        guard let rate, let reset = w.resetsAt else {
            exhaustion = nil
            unusedAtReset = nil
            return
        }
        let toReset = reset.timeIntervalSince(measured)
        let toEmpty = rate > 0 ? remaining * 3600 / rate : .infinity
        exhaustion = toEmpty < toReset && toEmpty <= horizon ? measured.addingTimeInterval(toEmpty) : nil
        unusedAtReset = toReset <= horizon ? max(0, remaining - rate * toReset / 3600) : nil
    }

    /// A short-lived surplus is worth more than a distant one. Never add overlapping percentages.
    func urgency(at now: Date) -> Double {
        guard let unusedAtReset, let reset = resetsAt, unusedAtReset >= 5 else { return 0 }
        return unusedAtReset / (1 + max(0, reset.timeIntervalSince(now)) / 7200)
    }
}
