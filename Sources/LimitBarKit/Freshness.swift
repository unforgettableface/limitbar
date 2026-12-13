import Foundation

/// How much to trust a number on screen. Every surface (app, widget, later Watch) uses the same rules.
public enum Freshness: String, Codable, Sendable, Comparable {
    case fresh          // read recently and the Mac is publishing
    case aging          // a while ago, or the Mac re-sent an old reading: shown with its age
    case stale          // old: shown dimmed with "last known" wording
    case unavailable    // no numbers to show (signed out, failed with nothing to fall back on, …)

    private var rank: Int { [.fresh: 0, .aging: 1, .stale: 2, .unavailable: 3][self]! }
    public static func < (a: Freshness, b: Freshness) -> Bool { a.rank < b.rank }
}

public struct FreshnessPolicy: Sendable, Equatable {
    /// A reading younger than this is fresh. The Mac polls CLIs every 1–30 min and web providers every ≤30 min.
    public var freshFor: TimeInterval
    /// Older than this: stale.
    public var staleAfter: TimeInterval
    /// The Mac re-publishes at least this often; no envelope for `macSilentAfter` = Mac offline.
    public var heartbeat: TimeInterval
    public var macSilentAfter: TimeInterval
    /// Maximum tolerated forward clock drift before a reading is treated as clock-skewed (never "Live").
    public var maxFutureSkew: TimeInterval

    public init(freshFor: TimeInterval = 35 * 60, staleAfter: TimeInterval = 3 * 3600,
                heartbeat: TimeInterval = 10 * 60, macSilentAfter: TimeInterval = 45 * 60,
                maxFutureSkew: TimeInterval = 2 * 60) {
        self.freshFor = freshFor; self.staleAfter = staleAfter; self.heartbeat = heartbeat
        self.macSilentAfter = macSilentAfter; self.maxFutureSkew = maxFutureSkew
    }
    public static let standard = FreshnessPolicy()

    /// True when `timestamp` lies further ahead of `now` than tolerated clock drift.
    public func isFutureSkewed(_ timestamp: Date, now: Date) -> Bool {
        timestamp.timeIntervalSince(now) > maxFutureSkew
    }

    /// True when either the reading's own timestamp or its enclosing envelope timestamp is future-dated.
    public func hasClockSkew(_ p: ProviderQuota, generatedAt: Date, now: Date) -> Bool {
        if isFutureSkewed(generatedAt, now: now) { return true }
        if let m = p.measuredAt, isFutureSkewed(m, now: now) { return true }
        return false
    }

    /// One provider's freshness. `generatedAt` is the envelope's time, used when the reading has no time.
    public func evaluate(_ p: ProviderQuota, generatedAt: Date, now: Date) -> Freshness {
        guard p.hasReading else { return .unavailable }
        let taken = p.measuredAt ?? generatedAt
        let age = max(0, now.timeIntervalSince(taken))
        if age > staleAfter || p.status == .expired { return .stale }
        // Never present future-dated / clock-skewed readings as Live.
        let futureSkew = max(taken.timeIntervalSince(now), generatedAt.timeIntervalSince(now))
        if futureSkew > maxFutureSkew {
            return futureSkew > staleAfter ? .stale : .aging
        }
        // A reading the Mac re-sent after a failed refresh is never "fresh", whatever its age.
        if age > freshFor || p.isCarriedOver { return .aging }
        // The Mac itself went quiet: the reading may be young, but nobody is watching it.
        if now.timeIntervalSince(generatedAt) > macSilentAfter { return .aging }
        return .fresh
    }

    /// The source Mac's liveness from its newest envelope.
    public func macIsSilent(lastGeneratedAt: Date?, now: Date) -> Bool {
        guard let g = lastGeneratedAt else { return true }
        return now.timeIntervalSince(g) > macSilentAfter
    }

    /// The next moments a display built at `now` changes on its own (freshness steps, window resets), so a
    /// widget timeline can schedule entries for them without any new data.
    public func transitions(for p: ProviderQuota, generatedAt: Date, after now: Date, limit: Int = 8) -> [Date] {
        var out: [Date] = []
        let taken = p.measuredAt ?? generatedAt
        let furthest = max(taken, generatedAt)
        if furthest.timeIntervalSince(now) > maxFutureSkew {
            out.append(furthest.addingTimeInterval(-staleAfter))
            out.append(furthest.addingTimeInterval(-maxFutureSkew))
        }
        out.append(taken.addingTimeInterval(freshFor))
        out.append(taken.addingTimeInterval(staleAfter))
        out.append(generatedAt.addingTimeInterval(macSilentAfter))
        for w in p.windows {
            guard let r = w.resetsAt else { continue }
            out.append(w.resetIsDateOnly ? r.addingTimeInterval(86_400) : r)
        }
        return Array(Set(out.filter { $0 > now }).sorted().prefix(limit))
    }
}

/// Severity of a used percentage, shared by rings, bars and (later) notifications.
public enum QuotaLevel: String, Sendable, Comparable {
    case normal, elevated, critical, exhausted
    public init(usedPercent: Double?) {
        guard let u = usedPercent else { self = .normal; return }
        switch u {
        case 100...: self = .exhausted
        case 90..<100: self = .critical
        case 70..<90: self = .elevated
        default: self = .normal
        }
    }
    private var rank: Int { [.normal: 0, .elevated: 1, .critical: 2, .exhausted: 3][self]! }
    public static func < (a: QuotaLevel, b: QuotaLevel) -> Bool { a.rank < b.rank }
}
