import Foundation

// MARK: - Telemetry Confidence & Capacity State (Hard Invariants)

/// Explicit trust tier for every number surfaced in Roomies widgets and intelligence views.
/// Never conflates verified live measurements with estimates, stale carry-over, or unavailable capacity.
public enum TelemetryConfidence: String, Codable, Hashable, Sendable, Comparable {
    case verified       // fresh live measurement, reset not passed, finite numeric capacity
    case estimated      // derived from burn pace, rolling samples, or plan valuation
    case stale          // aging, stale, carried-over, silent Mac, or clock-skewed (NEVER guaranteed available)
    case unavailable    // signed out, missing, failed, unknown capacity, or reset already passed

    private var rank: Int { [.verified: 0, .estimated: 1, .stale: 2, .unavailable: 3][self]! }
    public static func < (a: TelemetryConfidence, b: TelemetryConfidence) -> Bool { a.rank < b.rank }

    public var label: String {
        switch self {
        case .verified: return "Verified"
        case .estimated: return "Estimated"
        case .stale: return "Stale"
        case .unavailable: return "Unavailable"
        }
    }

    public var symbol: String {
        switch self {
        case .verified: return "checkmark.seal.fill"
        case .estimated: return "waveform.path.ecg"
        case .stale: return "clock.badge.exclamationmark"
        case .unavailable: return "questionmark.circle"
        }
    }
}

/// Actionable availability classification for a deduplicated quota pool.
/// Hard invariants:
/// - Unknown capacity is ALWAYS `.unknownUnavailable`, never zero, unlimited, or available.
/// - Stale/carried-over/silent-Mac readings are ALWAYS `.staleUnverified`, never guaranteed available.
public enum PoolCapacityState: String, Codable, Hashable, Sendable {
    case verifiedReady      // verified live reading, all active windows have headroom (> 15% left)
    case verifiedLow        // verified live reading, at least one active window is >= 85% used (< 100%)
    case verifiedExhausted  // verified live reading, at least one active window is >= 100% used
    case staleUnverified    // last known reading only (stale, carried over, clock-skewed, or Mac silent)
    case unknownUnavailable // no verified capacity (missing, signed out, failed, nil %, or reset passed)

    public var isGuaranteedAvailable: Bool {
        self == .verifiedReady || self == .verifiedLow
    }

    public var confidence: TelemetryConfidence {
        switch self {
        case .verifiedReady, .verifiedLow, .verifiedExhausted: return .verified
        case .staleUnverified: return .stale
        case .unknownUnavailable: return .unavailable
        }
    }
}

/// Distinguishes recurring quota resets from billing renewals and temporary promotional/banked expiries.
public enum LifecycleEventKind: String, Codable, Hashable, Sendable {
    case quotaReset             // rolling 5h / daily / weekly / monthly allowance refill
    case promoCreditExpiry      // temporary boost, promotional credit, or banked free reset expiring
    case subscriptionRenewal    // billing cycle / subscription renewal date

    public var badgeLabel: String {
        switch self {
        case .quotaReset: return "Quota reset"
        case .promoCreditExpiry: return "Promo expiry"
        case .subscriptionRenewal: return "Renewal"
        }
    }

    public var shortTag: String {
        switch self {
        case .quotaReset: return "Reset"
        case .promoCreditExpiry: return "Expires"
        case .subscriptionRenewal: return "Renews"
        }
    }

    public var symbol: String {
        switch self {
        case .quotaReset: return "arrow.clockwise"
        case .promoCreditExpiry: return "hourglass.bottomhalf.filled"
        case .subscriptionRenewal: return "calendar.badge.clock"
        }
    }
}

// MARK: - Rolling Quota History (for calibrated burn-rate & history widgets without extra provider calls)

public struct QuotaObservation: Codable, Hashable, Sendable {
    public var providerID: ProviderID
    public var windowID: String
    public var period: WindowPeriod
    public var usedPercent: Double
    public var resetsAt: Date?
    public var measuredAt: Date

    public init(providerID: ProviderID, windowID: String, period: WindowPeriod,
                usedPercent: Double, resetsAt: Date?, measuredAt: Date) {
        self.providerID = providerID
        self.windowID = windowID
        self.period = period
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.measuredAt = measuredAt
    }
}

/// Stores compact rolling window observations per provider so Quota Guardian, Usage Forecast, and Usage History
/// calibrate burn rates from real deltas rather than single-point guesses.
public struct QuotaHistoryStore: Codable, Equatable, Sendable {
    public var observations: [String: [QuotaObservation]]
    public static let maxPerSeries = 48
    public static let maxAgeSeconds: TimeInterval = 7 * 86_400

    public init(observations: [String: [QuotaObservation]] = [:]) {
        self.observations = observations
    }

    public static func seriesKey(_ providerID: ProviderID, _ windowID: String) -> String {
        "\(providerID.rawValue)|\(windowID)"
    }

    /// Appends verified, non-carried-over real observations. Resets the series cleanly when a reset passes or
    /// usage drops sharply (redeemed reset credit), so a reset never registers as negative burn.
    @discardableResult
    public mutating func record(readings: [ProviderReading], now: Date, policy: FreshnessPolicy = .standard) -> Bool {
        var changed = false
        let pools = AmbientIntelligence.deduplicatedReadings(readings, now: now)
        for r in pools {
            guard r.origin.isReal, r.quota.status == .ok, !r.quota.isCarriedOver else { continue }
            let taken = r.quota.measuredAt ?? r.generatedAt
            guard !policy.hasClockSkew(r.quota, generatedAt: r.generatedAt, now: now) else { continue }
            for w in r.quota.windows where w.period != .credit {
                guard !w.resetPassed(at: now), let used = w.usedPercent else { continue }
                let key = Self.seriesKey(r.id, w.id)
                var series = (observations[key] ?? []).filter { now.timeIntervalSince($0.measuredAt) <= Self.maxAgeSeconds }
                let sample = QuotaObservation(providerID: r.id, windowID: w.id, period: w.period,
                                              usedPercent: used, resetsAt: w.effectiveReset, measuredAt: taken)
                if let last = series.last {
                    // Ignore duplicate or out-of-order timestamps
                    if taken <= last.measuredAt { continue }
                    // Same value within 5 min: skip redundant point
                    if abs(last.usedPercent - used) < 0.05 && taken.timeIntervalSince(last.measuredAt) < 300 { continue }
                    // New quota window or sharp usage drop (redeemed reset): start fresh series
                    let resetChanged: Bool = {
                        guard let a = last.resetsAt, let b = sample.resetsAt else { return false }
                        return abs(a.timeIntervalSince(b)) > 600
                    }()
                    if resetChanged || used + 5.0 < last.usedPercent {
                        series = [sample]
                    } else {
                        series.append(sample)
                    }
                } else {
                    series = [sample]
                }
                if series.count > Self.maxPerSeries {
                    series = Array(series.suffix(Self.maxPerSeries))
                }
                observations[key] = series
                changed = true
            }
        }
        return changed
    }

    /// Calibrated burn rate (% per hour) from at least two observations inside the same quota cycle.
    public func observedBurnPerHour(providerID: ProviderID, windowID: String, currentReset: Date?, now: Date) -> (ratePerHour: Double, sampleCount: Int)? {
        let key = Self.seriesKey(providerID, windowID)
        guard let series = observations[key], series.count >= 2 else { return nil }
        let matching = series.filter { obs in
            guard let cur = currentReset, let old = obs.resetsAt else { return true }
            return abs(cur.timeIntervalSince(old)) <= 600
        }
        guard let first = matching.first, let last = matching.last, matching.count >= 2 else { return nil }
        let dtHours = last.measuredAt.timeIntervalSince(first.measuredAt) / 3600.0
        guard dtHours >= (5.0 / 60.0) else { return nil } // at least 5 minutes span
        let delta = last.usedPercent - first.usedPercent
        guard delta >= 0 else { return nil }
        return (delta / dtHours, matching.count)
    }
}

// MARK: - Intelligence Output Models

/// One deduplicated quota pool evaluated at `now`.
public struct EvaluatedPool: Identifiable, Hashable, Sendable {
    public var id: ProviderID { reading.id }
    public var reading: ProviderReading
    public var freshness: Freshness
    public var capacityState: PoolCapacityState
    public var confidence: TelemetryConfidence
    /// The binding (most constrained) active window's remaining %, or nil when unknown/unavailable.
    public var bindingRemainingPercent: Double?
    /// The binding active window (most used among non-passed, non-credit windows with finite %).
    public var bindingWindow: QuotaWindow?
    /// Earliest non-passed quota reset for this pool.
    public var nextQuotaReset: Date?
    /// Explicit human explanation of why this pool has its state/confidence.
    public var reason: String
    /// Providers whose shared pool was folded into this pool (e.g., `["duet"]` inside `claude`).
    public var mergedSharedIDs: [ProviderID]

    public var isVerifiedAvailable: Bool { capacityState.isGuaranteedAvailable }
}

public struct AvailableNowReport: Equatable, Sendable {
    public var recommended: EvaluatedPool?
    public var verifiedReady: [EvaluatedPool]
    public var verifiedLow: [EvaluatedPool]
    public var verifiedExhausted: [EvaluatedPool]
    public var staleUnverified: [EvaluatedPool]
    public var unavailable: [EvaluatedPool]
    public var macSilent: Bool
    public var origin: DataOrigin?

    public var totalPools: Int {
        verifiedReady.count + verifiedLow.count + verifiedExhausted.count + staleUnverified.count + unavailable.count
    }
}

public struct LifecycleEvent: Identifiable, Hashable, Sendable {
    public var id: String
    public var providerID: ProviderID?
    public var providerName: String
    public var title: String
    public var detail: String
    public var kind: LifecycleEventKind
    public var date: Date
    public var isDateOnly: Bool
    public var horizon: TimeInterval
    public var confidence: TelemetryConfidence

    public func fractionRemaining(at now: Date) -> Double {
        guard horizon > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(now) / horizon))
    }

    public func countdown(at now: Date) -> String {
        QuotaFormat.duration(max(0, date.timeIntervalSince(now)))
    }
}

public struct FleetHealthReport: Equatable, Sendable {
    public var pools: [EvaluatedPool]
    public var readyCount: Int
    public var lowCount: Int
    public var exhaustedCount: Int
    public var staleCount: Int
    public var unavailableCount: Int
    /// Average remaining % across ONLY verified pools with numeric capacity. Nil when zero verified pools exist.
    public var verifiedAverageRemainingPercent: Double?
    public var macSilent: Bool
    public var nonRealOrigin: DataOrigin?

    public var headlineSummary: String {
        if readyCount > 0 {
            var parts = ["\(readyCount) ready"]
            if lowCount > 0 { parts.append("\(lowCount) low") }
            if staleCount > 0 { parts.append("\(staleCount) stale") }
            return parts.joined(separator: " · ")
        }
        if lowCount > 0 {
            var parts = ["\(lowCount) low capacity"]
            if staleCount > 0 { parts.append("\(staleCount) stale") }
            return parts.joined(separator: " · ")
        }
        if staleCount > 0 { return "\(staleCount) stale · recheck" }
        if exhaustedCount > 0 { return "All verified pools full" }
        return "No verified capacity"
    }
}

public struct GuardianAlert: Identifiable, Hashable, Sendable {
    public enum Severity: String, Hashable, Sendable, Comparable {
        case critical, warning, opportunity, info
        private var rank: Int { [.critical: 0, .warning: 1, .opportunity: 2, .info: 3][self]! }
        public static func < (a: Severity, b: Severity) -> Bool { a.rank < b.rank }
    }
    public enum Category: String, Hashable, Sendable {
        case exhaustionRisk, burnSpike, resetHarvest, promoExpiring, staleTelemetry
    }

    public var id: String
    public var providerID: ProviderID?
    public var providerName: String
    public var category: Category
    public var severity: Severity
    public var confidence: TelemetryConfidence
    public var headline: String
    public var detail: String
    public var deadline: Date?
}

public struct QuotaForecastItem: Identifiable, Hashable, Sendable {
    public var id: String { "\(providerID.rawValue)|\(windowID)" }
    public var providerID: ProviderID
    public var providerName: String
    public var windowID: String
    public var windowLabel: String
    public var usedPercent: Double
    public var remainingPercent: Double
    public var resetsAt: Date?
    /// Estimated percent burned per hour (calibrated from history if `sampleCount >= 2`, else window average pace).
    public var burnPerHour: Double?
    /// Estimated time until 100% exhaustion at current pace, if projected to exhaust before reset.
    public var estimatedExhaustionAt: Date?
    /// Projected unused % remaining at reset if current pace continues.
    public var projectedUnusedAtReset: Double?
    public var sampleCount: Int
    public var confidence: TelemetryConfidence
    public var paceSummary: String
}

public struct SubscriptionAuditItem: Identifiable, Hashable, Sendable {
    public enum UtilizationTier: String, Hashable, Sendable {
        case highValue = "High value"
        case balanced = "Balanced"
        case underused = "Underused"
        case freeTier = "Free tier"
        case unknown = "Unknown"
    }

    public var id: ProviderID
    public var providerName: String
    public var planName: String
    public var monthlyPlanUSD: Double?
    public var isPlanInferred: Bool
    public var isFreeTier: Bool
    /// Estimated weekly API-equivalent or plan-share USD value.
    public var estimatedWeeklyValueUSD: Double?
    /// Projected monthly API-equivalent value (4.33× weekly) when token logs exist.
    public var estimatedMonthlyValueUSD: Double?
    /// Weekly quota utilization % if verified.
    public var weeklyUsedPercent: Double?
    public var renewalAt: Date?
    public var tier: UtilizationTier
    public var confidence: TelemetryConfidence
    public var note: String
}

public struct SubscriptionIntelligenceReport: Equatable, Sendable {
    public var items: [SubscriptionAuditItem]
    public var knownMonthlySpendUSD: Double
    public var estimatedMonthlyValueUSD: Double
    public var estimatedAvoidedSpendUSD: Double
    public var underusedCount: Int
    public var nextRenewal: LifecycleEvent?
    public var redundancyHint: String?
}

public struct UsageHistoryItem: Identifiable, Hashable, Sendable {
    public var id: ProviderID
    public var providerName: String
    public var todayUSD: Double?
    public var weekUSD: Double?
    public var todayTokens: Int?
    public var weekTokens: Int?
    public var weekCalls: Int?
    public var headlineUsedPercent: Double?
    public var confidence: TelemetryConfidence
}

public struct UsageHistoryReport: Equatable, Sendable {
    public var items: [UsageHistoryItem]
    public var totalTodayUSD: Double
    public var totalWeekUSD: Double
    public var totalWeekTokens: Int
    public var hasTokenTelemetry: Bool
}

public struct ModelAllowanceItem: Identifiable, Hashable, Sendable {
    public var id: String
    public var providerID: ProviderID
    public var providerName: String
    public var modelLabel: String
    public var usedPercent: Double?
    public var remainingPercent: Double?
    public var resetsAt: Date?
    public var resetIsDateOnly: Bool
    public var confidence: TelemetryConfidence
}

// MARK: - Ambient Intelligence Engine

public enum AmbientIntelligence {

    private static func explicitPoolKey(for quota: ProviderQuota) -> String? {
        if let uuid = quota.sharedBillingPool {
            return uuid.uuidString.lowercased()
        }
        if let pool = quota.billingPoolID, !pool.isEmpty {
            return pool
        }
        return nil
    }

    /// Deduplicates shared quota pools so shared providers (e.g., Claude Duet → Claude, or Grok Build ↔ Grok Bot on
    /// unified xAI billing) are NEVER double-counted.
    public static func deduplicatedReadings(_ readings: [ProviderReading], now: Date) -> [ProviderReading] {
        let merged = ClaudeDuetMerge.apply(readings, now: now)
        let presentIDs = Set(merged.map(\.id))
        let withoutExplicitChildren = merged.filter { r in
            guard let host = r.quota.sharedWith else { return true }
            return !presentIDs.contains(host)
        }
        // Also deduplicate readings carrying the same explicit billing pool (UUID or canonical billingPoolID).
        var bestByPool: [String: ProviderReading] = [:]
        for r in withoutExplicitChildren {
            guard let pool = explicitPoolKey(for: r.quota) else { continue }
            if let existing = bestByPool[pool] {
                if QuotaMerge.better(r, than: existing) { bestByPool[pool] = r }
            } else {
                bestByPool[pool] = r
            }
        }
        var seenPools = Set<String>()
        return withoutExplicitChildren.filter { r in
            guard let pool = explicitPoolKey(for: r.quota) else { return true }
            guard bestByPool[pool]?.id == r.id else { return false }
            return seenPools.insert(pool).inserted
        }
    }

    /// Evaluates every deduplicated provider pool strictly enforcing all hard invariants.
    public static func evaluatePools(
        readings: [ProviderReading],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> [EvaluatedPool] {
        let deduped = deduplicatedReadings(readings, now: now)
        let dedupedIDs = Set(deduped.map(\.id))
        var sharedChildrenByHost: [ProviderID: [ProviderID]] = readings.reduce(into: [:]) { acc, r in
            if let host = r.quota.sharedWith, dedupedIDs.contains(host), r.id != host {
                acc[host, default: []].append(r.id)
            }
        }
        // Record pool siblings collapsed via explicit billing pool as well.
        let hostByPool: [String: ProviderID] = Dictionary(uniqueKeysWithValues: deduped.compactMap { r in
            guard let p = explicitPoolKey(for: r.quota) else { return nil }
            return (p, r.id)
        })
        for r in readings where !dedupedIDs.contains(r.id) {
            if let p = explicitPoolKey(for: r.quota), let host = hostByPool[p], host != r.id,
               !(sharedChildrenByHost[host]?.contains(r.id) ?? false) {
                sharedChildrenByHost[host, default: []].append(r.id)
            }
        }
        return deduped.map { reading in
            evaluateSinglePool(reading, now: now, macSilent: macSilent, policy: policy,
                               mergedSharedIDs: sharedChildrenByHost[reading.id] ?? [])
        }
    }

    private static func evaluateSinglePool(
        _ reading: ProviderReading,
        now: Date,
        macSilent: Bool,
        policy: FreshnessPolicy,
        mergedSharedIDs: [ProviderID]
    ) -> EvaluatedPool {
        let q = reading.quota
        var f = reading.freshness(now: now, policy: policy)
        if macSilent && f == .fresh { f = .aging }

        // Separate recurring quota windows from promotional credit windows when judging base plan capacity.
        let quotaWindows = q.windows.filter { $0.period != .credit }
        let candidateWindows = quotaWindows.isEmpty ? q.windows : quotaWindows
        let activeNumericWindows = candidateWindows.filter { !$0.resetPassed(at: now) && $0.usedPercent != nil }

        let nextReset = candidateWindows
            .filter { !$0.resetPassed(at: now) }
            .compactMap(\.effectiveReset)
            .min()

        // Binding window = highest % used among active numeric windows (most constrained cap governs availability).
        let binding = activeNumericWindows.max { ($0.usedPercent ?? -1) < ($1.usedPercent ?? -1) }
        let bindingRemaining = binding?.remainingPercent

        // Hard invariant 1: Unknown capacity or passed reset -> NEVER zero, unlimited, or available.
        guard q.hasReading, let binding, let used = binding.usedPercent else {
            let reason: String
            if !q.hasReading {
                reason = QuotaFormat.status(q)
            } else if candidateWindows.allSatisfy({ $0.resetPassed(at: now) }) && !candidateWindows.isEmpty {
                reason = "Reset passed — awaiting fresh reading"
            } else {
                reason = "Capacity not reported"
            }
            return EvaluatedPool(
                reading: reading,
                freshness: q.hasReading ? f : .unavailable,
                capacityState: .unknownUnavailable,
                confidence: .unavailable,
                bindingRemainingPercent: nil,
                bindingWindow: nil,
                nextQuotaReset: nextReset,
                reason: reason,
                mergedSharedIDs: mergedSharedIDs
            )
        }

        // Hard invariant 4: Do not imply guaranteed availability from stale / carried-over / silent-Mac / clock-skewed telemetry.
        let isSkewed = policy.hasClockSkew(q, generatedAt: reading.generatedAt, now: now)
        if f != .fresh || q.isCarriedOver || macSilent || isSkewed {
            let why: String
            if isSkewed { why = "Clock skew — verify before relying on it" }
            else if macSilent { why = "Mac quiet — last known \(QuotaFormat.percent(100 - used)) left" }
            else if q.isCarriedOver { why = "Refresh failed — last known \(QuotaFormat.percent(100 - used)) left" }
            else {
                let taken = q.measuredAt ?? reading.generatedAt
                why = "\(f == .stale ? "Stale" : "Delayed") (\(QuotaFormat.age(taken, now: now))) — unverified"
            }
            return EvaluatedPool(
                reading: reading,
                freshness: f,
                capacityState: .staleUnverified,
                confidence: .stale,
                bindingRemainingPercent: bindingRemaining,
                bindingWindow: binding,
                nextQuotaReset: nextReset,
                reason: why,
                mergedSharedIDs: mergedSharedIDs
            )
        }

        // Verified live measurement!
        let state: PoolCapacityState
        let reason: String
        if used >= 100 {
            state = .verifiedExhausted
            if let r = binding.effectiveReset, r > now {
                reason = "\(binding.label) exhausted · resets in \(QuotaFormat.duration(r.timeIntervalSince(now)))"
            } else {
                reason = "\(binding.label) exhausted"
            }
        } else if used >= 85 {
            state = .verifiedLow
            reason = "\(QuotaFormat.percent(100 - used)) left on \(binding.label)"
        } else {
            state = .verifiedReady
            reason = "\(QuotaFormat.percent(100 - used)) headroom (\(binding.label))"
        }

        return EvaluatedPool(
            reading: reading,
            freshness: .fresh,
            capacityState: state,
            confidence: .verified,
            bindingRemainingPercent: bindingRemaining,
            bindingWindow: binding,
            nextQuotaReset: nextReset,
            reason: reason,
            mergedSharedIDs: mergedSharedIDs
        )
    }

    // MARK: 1. Available Now

    public static func availableNow(
        readings: [ProviderReading],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> AvailableNowReport {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)

        // Sort verified ready pools: prefer ample headroom + soonest expiring quota (use-first) so users get value without hitting caps.
        func readySort(_ a: EvaluatedPool, _ b: EvaluatedPool) -> Bool {
            let remA = a.bindingRemainingPercent ?? 0
            let remB = b.bindingRemainingPercent ?? 0
            // Strong headroom difference (> 15 pts) wins; otherwise prioritize soonest reset / useFirstScore
            if abs(remA - remB) > 15 { return remA > remB }
            let scoreA = a.reading.quota.useFirstScore(now: now) ?? 0
            let scoreB = b.reading.quota.useFirstScore(now: now) ?? 0
            if abs(scoreA - scoreB) > 0.25 { return scoreA > scoreB }
            return remA != remB ? remA > remB : a.reading.quota.name < b.reading.quota.name
        }

        let ready = pools.filter { $0.capacityState == .verifiedReady }.sorted(by: readySort)
        let low = pools.filter { $0.capacityState == .verifiedLow }
            .sorted { ($0.bindingRemainingPercent ?? 0) > ($1.bindingRemainingPercent ?? 0) }
        let exhausted = pools.filter { $0.capacityState == .verifiedExhausted }
            .sorted { ($0.nextQuotaReset ?? .distantFuture) < ($1.nextQuotaReset ?? .distantFuture) }
        let stale = pools.filter { $0.capacityState == .staleUnverified }
        let unavailable = pools.filter { $0.capacityState == .unknownUnavailable }

        let origin: DataOrigin? = readings.first(where: { !$0.origin.isReal })?.origin
            ?? readings.first?.origin

        return AvailableNowReport(
            recommended: ready.first ?? low.first,
            verifiedReady: ready,
            verifiedLow: low,
            verifiedExhausted: exhausted,
            staleUnverified: stale,
            unavailable: unavailable,
            macSilent: macSilent,
            origin: origin
        )
    }

    // MARK: 2. Next Reset & Lifecycle Timeline (Quota Reset vs Promo Expiry vs Subscription Renewal)

    private static func safeMinuteBucket(_ date: Date) -> Int64? {
        let m = (date.timeIntervalSince1970 / 60.0).rounded(.down)
        guard m.isFinite, m >= Double(Int64.min / 2), m <= Double(Int64.max / 2) else { return nil }
        return Int64(m)
    }

    public static func lifecycleEvents(
        readings: [ProviderReading],
        banked: [BankedReset],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> [LifecycleEvent] {
        var events: [LifecycleEvent] = []
        var seen = Set<String>()
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)

        for pool in pools {
            let q = pool.reading.quota
            let conf: TelemetryConfidence = pool.confidence == .verified ? .verified : .stale

            // 1. Recurring quota window resets (distinct from promo credit windows)
            for w in q.windows {
                guard let effective = w.effectiveReset, effective > now,
                      let minuteBucket = safeMinuteBucket(effective) else { continue }
                let isPromoWindow = w.period == .credit || ClaudeDuetMerge.isDuetWindow(w)
                let kind: LifecycleEventKind = isPromoWindow ? .promoCreditExpiry : .quotaReset
                let key = "\(kind.rawValue)|\(q.id.rawValue)|\(minuteBucket)"
                guard seen.insert(key).inserted else { continue }
                let left = effective.timeIntervalSince(now)
                let horizon: TimeInterval = w.period.length ?? (left <= 86_400 ? 86_400 : 7 * 86_400)
                events.append(LifecycleEvent(
                    id: "\(key)|\(w.id)",
                    providerID: q.id,
                    providerName: q.name,
                    title: "\(q.name) · \(w.label)",
                    detail: isPromoWindow ? "Promotional credit window" : "\(w.label) quota resets",
                    kind: kind,
                    date: effective,
                    isDateOnly: w.resetIsDateOnly,
                    horizon: horizon,
                    confidence: conf
                ))
            }

            // 2. Explicit promotional credit expiration (e.g., Duet promo end date, Kiro bonus expiry).
            // Uses the exact same dedup key namespace as `.promoCreditExpiry` windows so identical timestamps never duplicate.
            if let promoExp = q.promoExpiresAt, promoExp > now,
               let minuteBucket = safeMinuteBucket(promoExp) {
                let key = "\(LifecycleEventKind.promoCreditExpiry.rawValue)|\(q.id.rawValue)|\(minuteBucket)"
                if seen.insert(key).inserted {
                    events.append(LifecycleEvent(
                        id: key,
                        providerID: q.id,
                        providerName: q.name,
                        title: "\(q.name) promo credit",
                        detail: "Temporary promotional credits expire",
                        kind: .promoCreditExpiry,
                        date: promoExp,
                        isDateOnly: false,
                        horizon: 14 * 86_400,
                        confidence: conf
                    ))
                }
            } else if q.id == .claude, now < ClaudeDuetMerge.promoCutoff,
                      q.balances.contains(where: ClaudeDuetMerge.isDuetPromoBalance) {
                let key = "promo|claude-duet-end"
                if seen.insert(key).inserted {
                    events.append(LifecycleEvent(
                        id: key,
                        providerID: .claude,
                        providerName: "Claude",
                        title: "Duet promo credit",
                        detail: "Promotional credit program ends",
                        kind: .promoCreditExpiry,
                        date: ClaudeDuetMerge.promoCutoff,
                        isDateOnly: false,
                        horizon: 14 * 86_400,
                        confidence: conf
                    ))
                }
            }

            // 3. Explicit subscription renewal date (distinct from quota reset!)
            if let renewal = q.subscriptionRenewalAt, renewal > now,
               let renewalBucket = safeMinuteBucket(renewal) {
                let key = "renewal|\(q.id.rawValue)|\(renewalBucket)"
                if seen.insert(key).inserted {
                    events.append(LifecycleEvent(
                        id: key,
                        providerID: q.id,
                        providerName: q.name,
                        title: "\(q.name) plan renewal",
                        detail: q.plan.map { "\($0) billing renewal" } ?? "Subscription billing renewal",
                        kind: .subscriptionRenewal,
                        date: renewal,
                        isDateOnly: false,
                        horizon: 30 * 86_400,
                        confidence: conf
                    ))
                }
            }
        }

        // 4. Banked free resets (always categorized as promoCreditExpiry, never normal quota reset)
        for b in BankedReset.active(banked, at: now) {
            events.append(LifecycleEvent(
                id: "banked|\(b.id.uuidString)",
                providerID: nil,
                providerName: b.provider,
                title: b.count > 1 ? "\(b.provider) ×\(b.count) banked" : "\(b.provider) banked reset",
                detail: "Banked free reset expires",
                kind: .promoCreditExpiry,
                date: b.expiryBoundary,
                isDateOnly: !b.includesTime,
                horizon: 7 * 86_400,
                confidence: .verified
            ))
        }

        return events.sorted { a, b in
            if a.date != b.date { return a.date < b.date }
            return a.title < b.title
        }
    }

    public static func expiringSoon(
        readings: [ProviderReading],
        banked: [BankedReset],
        now: Date,
        within horizon: TimeInterval = 14 * 86_400,
        macSilent: Bool = false
    ) -> [LifecycleEvent] {
        lifecycleEvents(readings: readings, banked: banked, now: now, macSilent: macSilent)
            .filter { $0.kind == .promoCreditExpiry && $0.date.timeIntervalSince(now) <= horizon }
    }

    // MARK: 3. AI Fleet & Fleet Health

    public static func fleetHealth(
        readings: [ProviderReading],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> FleetHealthReport {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        let ready = pools.filter { $0.capacityState == .verifiedReady }
        let low = pools.filter { $0.capacityState == .verifiedLow }
        let exhausted = pools.filter { $0.capacityState == .verifiedExhausted }
        let stale = pools.filter { $0.capacityState == .staleUnverified }
        let unavailable = pools.filter { $0.capacityState == .unknownUnavailable }

        // Average ONLY over verified pools with finite numeric capacity (never treat unknown as 0% or 100%).
        let verifiedRemainings = (ready + low + exhausted).compactMap(\.bindingRemainingPercent)
        let avg: Double? = verifiedRemainings.isEmpty
            ? nil
            : verifiedRemainings.reduce(0, +) / Double(verifiedRemainings.count)

        let nonReal = readings.first(where: { !$0.origin.isReal })?.origin

        return FleetHealthReport(
            pools: pools,
            readyCount: ready.count,
            lowCount: low.count,
            exhaustedCount: exhausted.count,
            staleCount: stale.count,
            unavailableCount: unavailable.count,
            verifiedAverageRemainingPercent: avg,
            macSilent: macSilent,
            nonRealOrigin: nonReal
        )
    }

    // MARK: 4. Usage Forecast & Quota Guardian (P1)

    public static func usageForecast(
        readings: [ProviderReading],
        history: QuotaHistoryStore = QuotaHistoryStore(),
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> [QuotaForecastItem] {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        var out: [QuotaForecastItem] = []

        for pool in pools {
            guard pool.confidence == .verified else { continue }
            let q = pool.reading.quota
            for w in q.windows where w.period != .credit {
                guard !w.resetPassed(at: now), let used = w.usedPercent else { continue }
                let remaining = max(0, 100 - used)
                let reset = w.effectiveReset

                // Prefer calibrated burn rate from rolling observations; fall back to window-elapsed pace.
                var burnPerHour: Double?
                var sampleCount = 1
                if let obs = history.observedBurnPerHour(providerID: q.id, windowID: w.id, currentReset: reset, now: now) {
                    burnPerHour = obs.ratePerHour
                    sampleCount = obs.sampleCount
                } else if let reset, reset > now, let length = w.period.length {
                    let left = min(reset.timeIntervalSince(now), length)
                    let elapsedHours = max(0, (length - left) / 3600.0)
                    if elapsedHours >= 0.25 && used > 0 {
                        burnPerHour = used / elapsedHours
                    }
                }

                var exhaustionAt: Date? = nil
                var projectedUnused: Double? = nil
                if let rate = burnPerHour, rate > 0.05 {
                    let hoursToFull = remaining / rate
                    let eta = now.addingTimeInterval(hoursToFull * 3600.0)
                    if let reset, reset > now {
                        if eta < reset {
                            exhaustionAt = eta
                            projectedUnused = 0
                        } else {
                            let hoursLeft = reset.timeIntervalSince(now) / 3600.0
                            projectedUnused = max(0, remaining - rate * hoursLeft)
                        }
                    } else {
                        exhaustionAt = eta
                    }
                } else if let reset, reset > now {
                    projectedUnused = remaining
                }

                let paceSummary: String
                if remaining <= 0.01 {
                    paceSummary = "Exhausted now"
                } else if let eta = exhaustionAt {
                    paceSummary = "Est. full in \(QuotaFormat.duration(eta.timeIntervalSince(now)))"
                } else if let unused = projectedUnused, unused >= 30, let reset, reset > now {
                    paceSummary = "Est. \(QuotaFormat.percent(unused)) unused at reset"
                } else if let rate = burnPerHour, rate > 0.1 {
                    paceSummary = String(format: "Est. %.1f%%/hr pace", rate)
                } else {
                    paceSummary = "Steady · low burn"
                }

                out.append(QuotaForecastItem(
                    providerID: q.id,
                    providerName: q.name,
                    windowID: w.id,
                    windowLabel: w.label,
                    usedPercent: used,
                    remainingPercent: remaining,
                    resetsAt: reset,
                    burnPerHour: burnPerHour,
                    estimatedExhaustionAt: exhaustionAt,
                    projectedUnusedAtReset: projectedUnused,
                    sampleCount: sampleCount,
                    confidence: .estimated,
                    paceSummary: paceSummary
                ))
            }
        }

        // Most urgent exhaustion risks first, then highest used %
        return out.sorted { a, b in
            switch (a.estimatedExhaustionAt, b.estimatedExhaustionAt) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.usedPercent > b.usedPercent
            }
        }
    }

    public static func quotaGuardian(
        readings: [ProviderReading],
        banked: [BankedReset],
        history: QuotaHistoryStore = QuotaHistoryStore(),
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> [GuardianAlert] {
        var alerts: [GuardianAlert] = []
        let forecasts = usageForecast(readings: readings, history: history, now: now, macSilent: macSilent, policy: policy)

        for f in forecasts {
            // 1. Exhaustion risk before reset
            if let eta = f.estimatedExhaustionAt, eta > now {
                let left = eta.timeIntervalSince(now)
                let sev: GuardianAlert.Severity = (left <= 2 * 3600 || f.usedPercent >= 90) ? .critical : .warning
                alerts.append(GuardianAlert(
                    id: "exhaust|\(f.id)",
                    providerID: f.providerID,
                    providerName: f.providerName,
                    category: .exhaustionRisk,
                    severity: sev,
                    confidence: .estimated,
                    headline: "\(f.providerName) \(f.windowLabel) projected full in \(QuotaFormat.duration(left))",
                    detail: f.sampleCount >= 2
                        ? "Based on \(f.sampleCount) recent readings (\(QuotaFormat.percent(f.remainingPercent)) left)."
                        : "Estimated from current window pace (\(QuotaFormat.percent(f.remainingPercent)) left).",
                    deadline: eta
                ))
            }
            // 2. Burn spike (> 2× sustainable uniform rate over window)
            if let rate = f.burnPerHour, let reset = f.resetsAt, reset > now,
               let periodLen = readings.first(where: { $0.id == f.providerID })?.quota.windows.first(where: { $0.id == f.windowID })?.period.length {
                let sustainableRate = 100.0 / (periodLen / 3600.0)
                if rate >= sustainableRate * 2.2 && f.usedPercent >= 25 && f.estimatedExhaustionAt == nil {
                    alerts.append(GuardianAlert(
                        id: "spike|\(f.id)",
                        providerID: f.providerID,
                        providerName: f.providerName,
                        category: .burnSpike,
                        severity: .warning,
                        confidence: .estimated,
                        headline: "\(f.providerName) burning \(String(format: "%.1f×", rate / sustainableRate)) pace",
                        detail: "Observed \(String(format: "%.1f", rate))%/hr on \(f.windowLabel).",
                        deadline: reset
                    ))
                }
            }
            // 3. Reset harvest opportunity (ample headroom resetting soon — informational, never suggests wasteful calls)
            if let reset = f.resetsAt, reset > now,
               let unused = f.projectedUnusedAtReset, unused >= 35,
               reset.timeIntervalSince(now) <= 24 * 3600 {
                alerts.append(GuardianAlert(
                    id: "harvest|\(f.id)",
                    providerID: f.providerID,
                    providerName: f.providerName,
                    category: .resetHarvest,
                    severity: .opportunity,
                    confidence: .estimated,
                    headline: "\(f.providerName) has ~\(QuotaFormat.percent(unused)) resetting in \(QuotaFormat.duration(reset.timeIntervalSince(now)))",
                    detail: "Good candidate if you already have queued work on \(f.windowLabel).",
                    deadline: reset
                ))
            }
        }

        // 4. Expiring banked resets or promotional credits within 72h
        for ev in expiringSoon(readings: readings, banked: banked, now: now, within: 72 * 3600, macSilent: macSilent) {
            let left = ev.date.timeIntervalSince(now)
            alerts.append(GuardianAlert(
                id: "exp|\(ev.id)",
                providerID: ev.providerID,
                providerName: ev.providerName,
                category: .promoExpiring,
                severity: left <= 24 * 3600 ? .critical : .warning,
                confidence: ev.confidence,
                headline: "\(ev.title) expires in \(QuotaFormat.duration(left))",
                detail: ev.detail,
                deadline: ev.date
            ))
        }

        // 5. Stale telemetry warning when Mac is silent or key readings are stale
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        let stalePools = pools.filter { $0.capacityState == .staleUnverified }
        if macSilent || !stalePools.isEmpty {
            let names = stalePools.prefix(2).map(\.reading.quota.name).joined(separator: ", ")
            alerts.append(GuardianAlert(
                id: "stale|telemetry",
                providerID: stalePools.first?.id,
                providerName: macSilent ? "Mac Sync" : names,
                category: .staleTelemetry,
                severity: .info,
                confidence: .stale,
                headline: macSilent ? "Mac telemetry delayed" : "\(stalePools.count) provider(s) showing stale data",
                detail: "Availability is unverified until a fresh reading arrives.",
                deadline: nil
            ))
        }

        return alerts.sorted { a, b in
            if a.severity != b.severity { return a.severity < b.severity }
            return (a.deadline ?? .distantFuture) < (b.deadline ?? .distantFuture)
        }
    }

    // MARK: 5. Subscription Intelligence (P2)

    public static func subscriptionIntelligence(
        readings: [ProviderReading],
        banked: [BankedReset] = [],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> SubscriptionIntelligenceReport {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        var items: [SubscriptionAuditItem] = []
        var knownSpend = 0.0
        var totalMonthlyVal = 0.0
        var underusedPaid: [String] = []

        for pool in pools {
            let q = pool.reading.quota
            let hasDaily = q.windows.contains { $0.period == .day }
            let val = UsageCost.planValuation(vendorRaw: q.id.rawValue, plan: q.plan ?? "", hasDailyWindow: hasDaily)
            let primaryCycleWindow = q.windows.first { $0.period == .week }
                ?? q.windows.first { $0.period == .month }
                ?? q.headline
            let cycleUsed = (primaryCycleWindow?.resetPassed(at: now) == true) ? nil : primaryCycleWindow?.usedPercent
            let isMonthlyWindow = primaryCycleWindow?.period == .month

            // Project full-cycle utilization by normalizing against elapsed cycle time when reset is known,
            // so early-in-the-month usage isn't falsely flagged as "Underused".
            let elapsedFraction: Double? = {
                guard let w = primaryCycleWindow, let r = w.effectiveReset, r > now, let len = w.period.length, len > 0 else { return nil }
                let left = min(r.timeIntervalSince(now), len)
                return max(0, min(1, (len - left) / len))
            }()
            let projectedCycleUsed: Double? = {
                guard let used = cycleUsed else { return nil }
                if let ef = elapsedFraction, ef >= 0.15 { return min(100, used / ef) }
                return used
            }()

            let synced = SyncedUsageSummary.from(balances: q.balances)
            let weeklyValueUSD: Double?
            if pool.confidence == .stale || pool.confidence == .unavailable {
                weeklyValueUSD = nil
            } else if let synced, synced.weekUSD > 0 {
                weeklyValueUSD = synced.weekUSD
            } else if let val, let pct = cycleUsed {
                let clamped = min(max(pct, 0), 100) / 100.0
                if isMonthlyWindow {
                    // Convert month-to-date quota usage into weekly run-rate using elapsed days (min 7d to avoid early-cycle spikes)
                    let elapsedDays = max(7.0, (elapsedFraction ?? 1.0) * 30.4375)
                    weeklyValueUSD = (val.monthly * clamped) * (7.0 / elapsedDays)
                } else {
                    weeklyValueUSD = (val.monthly * 12.0 / 52.0) * clamped
                }
            } else {
                weeklyValueUSD = nil
            }
            let monthlyValueUSD = weeklyValueUSD.map { $0 * (52.0 / 12.0) }

            let paidMonthly: Double? = (val != nil && !val!.isFreeQuota) ? val!.monthly : nil
            // Only count explicitly discovered (non-inferred) plans toward known monthly spend.
            if let pm = paidMonthly, val?.inferred == false { knownSpend += pm }
            if let mv = monthlyValueUSD { totalMonthlyVal += mv }

            let tier: SubscriptionAuditItem.UtilizationTier
            let note: String
            if let val, val.isFreeQuota {
                tier = .freeTier
                note = "Free tier · no recurring spend"
            } else if let pm = paidMonthly, pm > 0 {
                let ratio = (monthlyValueUSD ?? 0) / pm
                let effectivePct = projectedCycleUsed ?? cycleUsed ?? 0
                let earlyInCycle = (elapsedFraction ?? 1.0) < 0.35
                if ratio >= 1.1 || effectivePct >= 65 {
                    tier = .highValue
                    note = monthlyValueUSD.map { "Est. \(UsageCost.formatWholeUSD($0))/mo value vs $\(Int(pm))/mo" } ?? "Heavy quota utilization"
                } else if ratio >= 0.35 || effectivePct >= 25 || earlyInCycle {
                    tier = .balanced
                    note = earlyInCycle ? "Early in cycle · pacing on track" : "Steady usage against $\(Int(pm))/mo plan"
                } else if pool.confidence == .verified {
                    tier = .underused
                    underusedPaid.append(q.name)
                    note = "Low verified utilization — review at renewal"
                } else {
                    tier = .unknown
                    note = "Plan $\(Int(pm))/mo · utilization unverified"
                }
            } else {
                tier = .unknown
                note = q.plan?.isEmpty == false ? "\(q.plan!) · price not inferred" : "Plan not reported"
            }

            let displayPlan: String = {
                if let p = q.plan, !p.isEmpty { return p }
                if let inferred = val?.inferredTierName { return "\(inferred) (est.)" }
                return "Plan unknown"
            }()

            items.append(SubscriptionAuditItem(
                id: q.id,
                providerName: q.name,
                planName: displayPlan,
                monthlyPlanUSD: paidMonthly,
                isPlanInferred: val?.inferred ?? true,
                isFreeTier: val?.isFreeQuota ?? false,
                estimatedWeeklyValueUSD: weeklyValueUSD,
                estimatedMonthlyValueUSD: monthlyValueUSD,
                weeklyUsedPercent: cycleUsed,
                renewalAt: q.subscriptionRenewalAt,
                tier: tier,
                confidence: weeklyValueUSD != nil ? .estimated : pool.confidence,
                note: note
            ))
        }

        let renewals = lifecycleEvents(readings: readings, banked: banked, now: now, macSilent: macSilent, policy: policy)
            .filter { $0.kind == .subscriptionRenewal }
        let avoided = max(0, totalMonthlyVal - knownSpend)
        let redundancy: String? = underusedPaid.count >= 2
            ? "\(underusedPaid.count) paid tools underused (\(underusedPaid.prefix(2).joined(separator: ", "))) — possible overlap."
            : nil

        // Surface underused subscriptions first so any underused badge immediately explains which providers triggered it.
        let sortedItems = items.sorted { a, b in
            let au = a.tier == .underused ? 0 : 1
            let bu = b.tier == .underused ? 0 : 1
            if au != bu { return au < bu }
            return (a.monthlyPlanUSD ?? -1) > (b.monthlyPlanUSD ?? -1)
        }

        return SubscriptionIntelligenceReport(
            items: sortedItems,
            knownMonthlySpendUSD: knownSpend,
            estimatedMonthlyValueUSD: totalMonthlyVal,
            estimatedAvoidedSpendUSD: avoided,
            underusedCount: underusedPaid.count,
            nextRenewal: renewals.first,
            redundancyHint: redundancy
        )
    }

    // MARK: 6. Usage History

    public static func usageHistory(
        readings: [ProviderReading],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> UsageHistoryReport {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        var items: [UsageHistoryItem] = []
        var totalToday = 0.0
        var totalWeek = 0.0
        var totalTokens = 0
        var hasTokens = false

        for pool in pools {
            let q = pool.reading.quota
            let synced = SyncedUsageSummary.from(balances: q.balances)
            let headlineUsed = (q.headline?.resetPassed(at: now) == true) ? nil : q.headline?.usedPercent

            // Hard invariant #4: Never fold stale/carried-over/unavailable provider readings into live totals.
            if pool.confidence == .stale || pool.confidence == .unavailable {
                items.append(UsageHistoryItem(
                    id: q.id,
                    providerName: q.name,
                    todayUSD: nil,
                    weekUSD: nil,
                    todayTokens: nil,
                    weekTokens: nil,
                    weekCalls: nil,
                    headlineUsedPercent: nil,
                    confidence: pool.confidence
                ))
                continue
            }

            if let synced {
                hasTokens = true
                totalToday += synced.todayUSD
                totalWeek += synced.weekUSD
                totalTokens += synced.weekTokens
                items.append(UsageHistoryItem(
                    id: q.id,
                    providerName: q.name,
                    todayUSD: synced.todayUSD,
                    weekUSD: synced.weekUSD,
                    todayTokens: synced.todayTokens,
                    weekTokens: synced.weekTokens,
                    weekCalls: synced.weekCalls,
                    headlineUsedPercent: headlineUsed,
                    confidence: .estimated
                ))
            } else {
                let weekWin = q.windows.first { $0.period == .week }
                let monthWin = q.windows.first { $0.period == .month }
                let hasDaily = q.windows.contains { $0.period == .day }
                let wUSD: Double?
                if let weekWin, !weekWin.resetPassed(at: now), let pct = weekWin.usedPercent {
                    wUSD = UsageCost.quotaWeeklyShareUSD(
                        vendorRaw: q.id.rawValue, plan: q.plan ?? "",
                        weeklyUsedPercent: pct, hasDailyWindow: hasDaily
                    )?.usd
                } else if let monthWin, !monthWin.resetPassed(at: now), let pct = monthWin.usedPercent,
                          let val = UsageCost.planValuation(vendorRaw: q.id.rawValue, plan: q.plan ?? "", hasDailyWindow: hasDaily) {
                    // Convert month-to-date % into a conservative 7-day share rather than treating monthly % as weekly
                    wUSD = (val.monthly * min(max(pct, 0), 100) / 100.0) * (7.0 / 30.4375)
                } else {
                    wUSD = nil
                }
                let tUSD = wUSD.map { $0 / 7.0 }
                if let wUSD { totalWeek += wUSD }
                if let tUSD { totalToday += tUSD }
                items.append(UsageHistoryItem(
                    id: q.id,
                    providerName: q.name,
                    todayUSD: tUSD,
                    weekUSD: wUSD,
                    todayTokens: nil,
                    weekTokens: nil,
                    weekCalls: nil,
                    headlineUsedPercent: headlineUsed,
                    confidence: wUSD != nil ? .estimated : pool.confidence
                ))
            }
        }

        return UsageHistoryReport(
            items: items.sorted { ($0.weekUSD ?? -1) > ($1.weekUSD ?? -1) },
            totalTodayUSD: totalToday,
            totalWeekUSD: totalWeek,
            totalWeekTokens: totalTokens,
            hasTokenTelemetry: hasTokens
        )
    }

    // MARK: 7. Model Availability (independently verifiable model-specific windows only)

    public static func modelAvailability(
        readings: [ProviderReading],
        now: Date,
        macSilent: Bool = false,
        policy: FreshnessPolicy = .standard
    ) -> [ModelAllowanceItem] {
        let pools = evaluatePools(readings: readings, now: now, macSilent: macSilent, policy: policy)
        var out: [ModelAllowanceItem] = []

        for pool in pools {
            let q = pool.reading.quota
            let labelCounts = q.windows.reduce(into: [String: Int]()) { acc, win in
                acc[win.label.lowercased(), default: 0] += 1
            }
            for w in q.windows where w.period != .credit {
                let labelLower = w.label.lowercased()
                let isModelSpecific: Bool = {
                    if q.id == .gemini { return true } // Antigravity reports per-model groups
                    if q.id == .copilot { return true } // Chat vs Completions vs Premium requests
                    if q.id == .cursor && (labelLower.contains("auto") || labelLower.contains("named")) { return true }
                    if labelLower.contains("opus") || labelLower.contains("sonnet") || labelLower.contains("haiku")
                        || labelLower.contains("pro") || labelLower.contains("flash") { return true }
                    return false
                }()
                guard isModelSpecific else { continue }
                let passed = w.resetPassed(at: now)
                let used = passed ? nil : w.usedPercent
                let conf: TelemetryConfidence = (passed || used == nil) ? .unavailable : pool.confidence
                let displayModelLabel: String = {
                    guard (labelCounts[labelLower] ?? 0) > 1 else { return w.label }
                    let tag: String = switch w.period {
                    case .fiveHour: "5h"
                    case .day: "24h"
                    case .week: "wk"
                    case .month: "mo"
                    default: w.shortLabel.isEmpty ? "pool" : w.shortLabel
                    }
                    return "\(w.label) (\(tag))"
                }()
                out.append(ModelAllowanceItem(
                    id: "\(q.id.rawValue)|\(w.id)",
                    providerID: q.id,
                    providerName: q.name,
                    modelLabel: displayModelLabel,
                    usedPercent: used,
                    remainingPercent: used.map { max(0, 100 - $0) },
                    resetsAt: w.resetsAt,
                    resetIsDateOnly: w.resetIsDateOnly,
                    confidence: conf
                ))
            }
        }
        return out
    }
}
