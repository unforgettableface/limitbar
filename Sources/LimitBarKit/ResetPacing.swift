import Foundation

/// Private, device-local observations from existing Codex sync. Never part of the CloudKit or widget contract.
public struct ResetPacing: Codable, Sendable {
    struct Observation: Codable, Equatable, Sendable {
        let sourceID: String
        let windowID: String
        let measuredAt: Date
        let resetsAt: Date
        let used: Double

        init?(_ reading: ProviderReading) {
            let quota = reading.quota
            guard reading.id == .codex, reading.origin.isReal, quota.status == .ok, !quota.isCarriedOver,
                  let measuredAt = quota.measuredAt else { return nil }
            let eligible = quota.windows.filter { $0.period == .week }
            guard eligible.count == 1, let window = eligible.first,
                  !window.resetIsDateOnly, let resetsAt = window.resetsAt, measuredAt < resetsAt,
                  let used = window.usedPercent.flatMap(QuotaWindow.validPercent) else { return nil }
            self.sourceID = reading.source.id
            self.windowID = window.id
            self.measuredAt = measuredAt
            self.resetsAt = resetsAt
            self.used = used
        }

        func sameWindow(as other: Self) -> Bool {
            sourceID == other.sourceID && windowID == other.windowID && resetsAt == other.resetsAt
        }
    }

    public struct Estimate: Equatable, Sendable {
        public let remainingPercentAtExpiry: Int
        public let timeFromExpiryToRefill: TimeInterval
    }

    private var observations: [Observation] = []
    public init() {}

    /// Preserve genuine changes to one weekly window; new sources, rollover and unexpected usage drops break the series.
    @discardableResult
    public mutating func record(_ reading: ProviderReading, now: Date) -> Bool {
        guard let point = Observation(reading), point.measuredAt <= now,
              now < point.resetsAt, now.timeIntervalSince(point.measuredAt) <= 43_200 else { return false }
        if let last = observations.last {
            guard point.measuredAt > last.measuredAt else { return false }
            if !point.sameWindow(as: last) || point.used < last.used { observations.removeAll() }
            else if point.measuredAt.timeIntervalSince(last.measuredAt) < 1_800 { return false }
        }
        observations.append(point)
        observations.removeAll { now.timeIntervalSince($0.measuredAt) > 172_800 }
        observations = Array(observations.suffix(96))
        return true
    }

    public func estimate(for banked: BankedReset, current: ProviderReading, now: Date) -> Estimate? {
        guard banked.provider.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "codex",
              banked.includesTime, let latest = Observation(current),
              let first = observations.first, let last = observations.last, observations.count >= 3,
              latest.sameWindow(as: last), latest.measuredAt >= last.measuredAt, latest.used >= last.used,
              first.sameWindow(as: latest), latest.measuredAt <= now, now.timeIntervalSince(latest.measuredAt) <= 43_200
        else { return nil }
        let untilExpiry = banked.expiryBoundary.timeIntervalSince(now)
        let afterExpiry = latest.resetsAt.timeIntervalSince(banked.expiryBoundary)
        let span = latest.measuredAt.timeIntervalSince(first.measuredAt)
        let usage = latest.used - first.used
        // Exact deadlines only, same billing window, a meaningful span, and at most 24 hours of extrapolation.
        guard untilExpiry > 0, afterExpiry >= 3_600, span >= 21_600, usage >= 2,
              banked.expiryBoundary.timeIntervalSince(latest.measuredAt) <= 86_400,
              untilExpiry <= 2 * span
        else { return nil }
        let projected = latest.used + (usage / span) * banked.expiryBoundary.timeIntervalSince(latest.measuredAt)
        let remaining = 100 - projected
        // When the direction is unclear near the cap, expiry is more useful than false precision.
        guard abs(remaining) >= 5 else { return nil }
        return Estimate(remainingPercentAtExpiry: max(0, Int((remaining / 5).rounded()) * 5),
                        timeFromExpiryToRefill: afterExpiry)
    }
}
