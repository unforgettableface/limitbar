import Foundation

/// How the iPhone app orders its tracked providers. A view preference only: it never changes which providers
/// are tracked, and widgets are unaffected.
public enum ProviderSort: String, CaseIterable, Sendable {
    case standard           // the user's tracked order
    case fiveHourSoonest    // the 5-hour window that resets first
    case weekSoonest        // the weekly window that resets first
    case resetSoonest       // any shown window (raw value kept so an earlier choice survives)

    /// Windows a dashboard card draws, and so the only ones a sort ranks by.
    public static let cardWindowLimit = 3

    /// The window period a sort ranks by; nil means any of the card's windows.
    public var period: WindowPeriod? {
        switch self {
        case .fiveHourSoonest: return .fiveHour
        case .weekSoonest: return .week
        case .standard, .resetSoonest: return nil
        }
    }

    public func apply(to readings: [ProviderReading], now: Date) -> [ProviderReading] {
        guard self != .standard else { return readings }
        // Equal and unknown times keep the incoming order; a provider without the window goes last.
        return readings.enumerated()
            .map { (index: $0.offset,
                    next: $0.element.nextReset(after: now, period: period) ?? .distantFuture,
                    reading: $0.element) }
            .sorted { ($0.next, $0.index) < ($1.next, $1.index) }
            .map(\.reading)
    }
}

extension ProviderReading {
    /// The earliest reset still ahead among the card's windows (only those of `period`, when given);
    /// nil when none is known or all have passed.
    public func nextReset(after now: Date, period: WindowPeriod? = nil) -> Date? {
        guard quota.hasReading else { return nil }
        return quota.windows.prefix(ProviderSort.cardWindowLimit)
            .filter { period == nil || $0.period == period }
            .filter { !$0.resetPassed(at: now) }
            .compactMap(\.effectiveReset)
            .min()
    }
}
