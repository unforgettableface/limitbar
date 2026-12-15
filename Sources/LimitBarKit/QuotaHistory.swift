import Foundation

extension QuotaEnvelope {
    public var readings: [ProviderReading] {
        providers.map { ProviderReading(quota: $0, source: source, generatedAt: generatedAt, origin: origin) }
    }
}

/// A device-local series, separate from QuotaEnvelope. Keep only the numbers needed for a slope.
/// A fixture has to opt in to its own history. Never persist it as collector evidence.
public struct QuotaHistory: Codable, Equatable, Sendable {
    public let origin: DataOrigin
    private var series: [Series] = []

    public init(origin: DataOrigin = .collector) { self.origin = origin }

    struct Point: Codable, Equatable, Sendable {
        let date: Date
        let used: Double
    }

    private struct Series: Codable, Equatable, Sendable {
        let provider: ProviderID
        let source: String
        let window: String
        let period: WindowPeriod
        let reset: Date
        var points: [Point]
    }

    /// The collector sorts Antigravity buckets by usage. The suffix on duplicate label IDs can swap,
    /// so match a group by its label and period, never by its position.
    static func key(_ window: QuotaWindow, provider: ProviderID) -> String {
        provider == .gemini ? QuotaWindow.slug(window.label) : window.id
    }

    /// Record an accepted set of normalized readings at a store save point, never on a UI tick.
    /// A replayed heartbeat has the same measuredAt and cannot make a trend more confident.
    @discardableResult
    public mutating func record(_ readings: [ProviderReading], now: Date) -> Bool {
        let old = series
        series.removeAll { $0.reset <= now || ($0.points.last?.date ?? .distantPast) < now.addingTimeInterval(-86_400) }
        for reading in readings where reading.origin == origin && origin != .unknown {
            let q = reading.quota
            guard !reading.source.id.isEmpty, reading.generatedAt <= now, q.kind != .shared,
                  q.sharedWith == nil, q.id != .duet else { continue }
            if q.status == .disabled || q.status == .signedOut || q.status == .expired {
                series.removeAll { $0.provider == q.id && $0.source == reading.source.id }
                continue
            }
            guard q.status == .ok, !q.isCarriedOver, let date = q.measuredAt,
                  date <= now, now.timeIntervalSince(date) <= 86_400 else { continue }
            for w in q.windows {
                guard !w.resetIsDateOnly, let reset = w.resetsAt, reset > now,
                      let used = w.usedPercent.flatMap(QuotaWindow.validPercent),
                      !(q.id == .claude && ClaudeDuetMerge.isDuetWindow(w)) else { continue }
                let key = Self.key(w, provider: q.id)
                guard !key.isEmpty else { continue }
                let point = Point(date: date, used: used)
                if let index = series.firstIndex(where: {
                    $0.provider == q.id && $0.window == key && $0.period == w.period
                }) {
                    let previous = series[index]
                    if let last = previous.points.last, last.date <= now {
                        guard date > last.date else { continue }
                        if previous.source == reading.source.id && previous.reset == reset && used >= last.used {
                            // Bound writes from busy CLIs. The forecast always includes the current point too.
                            guard date.timeIntervalSince(last.date) >= 300 else { continue }
                            series[index].points = Array(previous.points
                                .filter { date.timeIntervalSince($0.date) <= 86_400 }.suffix(287)) + [point]
                            continue
                        }
                    }
                    // A provider switch, rollover or redemption starts a new series even within five minutes.
                    series.remove(at: index)
                }
                series.append(Series(provider: q.id, source: reading.source.id, window: key,
                                     period: w.period, reset: reset, points: [point]))
            }
        }
        if series.count > 64 { series = Array(series.suffix(64)) }
        return series != old
    }

    /// A recent, monotone run in the same window only. Reject impossible or corrupt persisted data.
    func points(for reading: ProviderReading, window: QuotaWindow, date: Date, used: Double) -> [Point] {
        let current = Point(date: date, used: used)
        let key = Self.key(window, provider: reading.id)
        guard origin == reading.origin, let s = series.first(where: {
            $0.source == reading.source.id && $0.provider == reading.id && $0.window == key &&
            $0.period == window.period && $0.reset == window.resetsAt
        }), let last = s.points.last, last.date <= date, last.used <= used,
            last.date != date || last.used == used else { return [current] }

        let span: TimeInterval = window.period == .fiveHour ? 3 * 3600 : 86_400
        let gap: TimeInterval = window.period == .fiveHour ? 90 * 60 : 6 * 3600
        var run = [current]
        for point in s.points.reversed() where point.date < date {
            guard let next = run.last, point.date < next.date, next.date.timeIntervalSince(point.date) <= gap,
                  date.timeIntervalSince(point.date) <= span, QuotaWindow.validPercent(point.used) != nil,
                  point.used <= next.used else { break }
            run.append(point)
        }
        return run.reversed()
    }

    /// For a private device cache only. A bad or incompatible file starts cold.
    public static func restore(_ data: Data?) -> Self {
        guard let data, data.count < 2_000_000,
              let history = try? JSONDecoder().decode(Self.self, from: data),
              history.origin.isReal, history.series.count <= 64,
              history.series.allSatisfy({ $0.points.count <= 288 }) else { return Self() }
        return history
    }

    public var localData: Data? {
        guard origin.isReal else { return nil }
        return try? JSONEncoder().encode(self)
    }
}
