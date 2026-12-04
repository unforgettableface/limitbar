import Foundation

/// How the iPhone app orders its tracked providers. A view preference only: it never changes which providers
/// are tracked, and widgets are unaffected.
public enum ProviderSort: String, CaseIterable, Sendable {
    case standard       // the user's tracked order
    case resetSoonest

    /// Windows a dashboard card draws, and so the ones "Reset soonest" ranks by.
    public static let cardWindowLimit = 3

    public func apply(to readings: [ProviderReading], now: Date) -> [ProviderReading] {
        guard self == .resetSoonest else { return readings }
        // Equal and unknown times keep the incoming order.
        return readings.enumerated()
            .map { (index: $0.offset, next: $0.element.nextReset(after: now) ?? .distantFuture, reading: $0.element) }
            .sorted { ($0.next, $0.index) < ($1.next, $1.index) }
            .map(\.reading)
    }
}

extension ProviderReading {
    /// The earliest reset still ahead among the card's windows; nil when none is known or all have passed.
    public func nextReset(after now: Date) -> Date? {
        guard quota.hasReading else { return nil }
        return quota.windows.prefix(ProviderSort.cardWindowLimit)
            .filter { !$0.resetPassed(at: now) }
            .compactMap(\.effectiveReset)
            .min()
    }
}
