import Foundation

/// How Room orders its providers (iPhone dashboard, Mac panel). A view preference only: it never changes which
/// providers are tracked, and widgets are unaffected.
public enum ProviderSort: String, CaseIterable, Sendable {
    case standard           // the user's tracked order
    case fiveHourSoonest    // the 5-hour window that resets first
    case weekSoonest        // the weekly window that resets first
    case useFirst           // the quota most at risk of expiring unused (see `ProviderQuota.useFirstScore`)

    /// Windows a card draws, and so the only ones a sort looks at.
    public static let cardWindowLimit = 3

    public var title: String {
        switch self {
        case .standard: return "Default order"
        case .fiveHourSoonest: return "5-hour reset soonest"
        case .weekSoonest: return "Weekly reset soonest"
        case .useFirst: return "Use first"
        }
    }

    /// The window period a "soonest" sort ranks by.
    public var period: WindowPeriod? {
        switch self {
        case .fiveHourSoonest: return .fiveHour
        case .weekSoonest: return .week
        case .standard, .useFirst: return nil
        }
    }

    /// Orders any list by its quotas. Ties and providers with nothing to rank keep their incoming order
    /// (the latter at the end).
    public func apply<T>(to items: [T], now: Date, quota: (T) -> ProviderQuota) -> [T] {
        guard self != .standard else { return items }
        let keyed = items.enumerated().map { (i: $0.offset, item: $0.element, key: key(quota($0.element), now)) }
        return keyed.sorted { a, b in
            switch (a.key, b.key) {
            case let (x?, y?): return x != y ? x < y : a.i < b.i
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.i < b.i
            }
        }.map(\.item)
    }

    public func apply(to readings: [ProviderReading], now: Date) -> [ProviderReading] {
        apply(to: readings, now: now) { $0.quota }
    }

    /// Smaller sorts first; nil sorts last.
    private func key(_ q: ProviderQuota, _ now: Date) -> Double? {
        switch self {
        case .standard: return nil
        case .fiveHourSoonest, .weekSoonest:
            return q.nextReset(after: now, period: period).map(\.timeIntervalSinceReferenceDate)
        case .useFirst:
            return q.useFirstScore(now: now).map { -$0 }
        }
    }
}

extension WindowPeriod {
    /// A window's full length when it is a rolling or calendar period; nil for credits and unknown windows.
    public var length: TimeInterval? {
        switch self {
        case .fiveHour: return 5 * 3600
        case .day: return 86_400
        case .week: return 7 * 86_400
        case .month: return 30 * 86_400
        case .credit, .other: return nil
        }
    }
}

extension QuotaWindow {
    /// Percent of this window on track to expire unused, at the pace it has been used so far this window,
    /// per hour left before the reset. Nil without a percentage, a future reset or a known length.
    public func expiringUnusedPerHour(now: Date) -> Double? {
        guard let used = usedPercent, let reset = effectiveReset, reset > now, let length = period.length else {
            return nil
        }
        let left = min(reset.timeIntervalSince(now), length)
        let elapsed = length - left
        let pace = elapsed > 0 ? used / elapsed : 0                    // percent per second so far
        let unused = max(0, (100 - used) - pace * left)                 // what this pace leaves at the reset
        return unused / max(left / 3600, 0.25)
    }
}

extension ProviderQuota {
    /// The card's windows that a sort may look at.
    var cardWindows: ArraySlice<QuotaWindow> { windows.prefix(ProviderSort.cardWindowLimit) }

    /// The earliest reset still ahead among the card's windows (only those of `period`, when given);
    /// nil when none is known or all have passed.
    public func nextReset(after now: Date, period: WindowPeriod? = nil) -> Date? {
        guard hasReading else { return nil }
        return cardWindows
            .filter { period == nil || $0.period == period }
            .filter { !$0.resetPassed(at: now) }
            .compactMap(\.effectiveReset)
            .min()
    }

    /// "Use first": how much quota is on track to go to waste, and how soon. Higher means spend this one first.
    ///
    /// The long window (weekly, else monthly) is the real cap, so it is the one measured: the percent that the
    /// current pace leaves unused at its reset, per hour until that reset. The 5-hour window decides how much of
    /// that can be spent right now, so the result is scaled by the 5-hour percent remaining (an exhausted 5-hour
    /// window scores 0 until it resets). Without a long window, the 5-hour (or daily) window is measured alone.
    public func useFirstScore(now: Date) -> Double? {
        guard hasReading else { return nil }
        let w = Array(cardWindows)
        let long = w.first { $0.period == .week } ?? w.first { $0.period == .month }
        let short = w.first { $0.period == .fiveHour } ?? w.first { $0.period == .day }
        guard let long else { return short?.expiringUnusedPerHour(now: now) }
        guard let atRisk = long.expiringUnusedPerHour(now: now) else { return nil }
        guard let short, !short.resetPassed(at: now), let left = short.remainingPercent else { return atRisk }
        return atRisk * left / 100
    }
}

extension ProviderReading {
    public func nextReset(after now: Date, period: WindowPeriod? = nil) -> Date? {
        quota.nextReset(after: now, period: period)
    }
}
