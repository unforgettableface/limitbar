import Foundation

@inline(__always)
private func normalizeZero(_ value: Double) -> Double {
    value == 0 ? 0.0 : value
}

public enum HostBudgetContract {
    public static let schema = "limitbar.host-budget"
    public static let version = 1
    public static let maxPayloadBytes = 65_536
    /// Snapshots older than 10 minutes are dimmed and explicitly labeled stale, never presented as live.
    public static let defaultStaleAfter: TimeInterval = 10 * 60
    /// Tolerated forward clock drift before a snapshot is flagged as clock-skewed rather than live.
    public static let maxFutureSkew: TimeInterval = 2 * 60
    /// Upper telemetry bounds (1 EiB storage/memory, 1M load/counts, 1y idle duration, years 0001...9999 timestamps).
    public static let maxStorageGiB: Double = 1_048_576
    public static let maxMemoryMiB: Double = 1_073_741_824
    public static let maxLoadAverage: Double = 1_000_000
    public static let maxCount: Int = 1_000_000
    public static let maxBackendsCount: Int = 256
    public static let maxGatewayNameUTF8Bytes: Int = 128
    public static let maxDurationSeconds: Int = 31_536_000
    public static let minEpochSeconds: TimeInterval = -62_135_769_600
    public static let maxEpochSeconds: TimeInterval = 253_402_300_799
    public static let maxEpochSecondsExclusive: TimeInterval = 253_402_300_800
}

public enum HostBudgetTier: String, Codable, Sendable, Equatable {
    case normal
    case pressured
    case held

    public var title: String {
        switch self {
        case .normal: return "Normal"
        case .pressured: return "Pressured"
        case .held: return "Held"
        }
    }
}

public enum HostBudgetScratchTarget: String, Codable, Sendable, Equatable {
    case seagate
    case `internal`

    public var badgeLabel: String {
        switch self {
        case .seagate: return "Seagate .noindex"
        case .internal: return "Internal SSD"
        }
    }
}

public struct HostBudgetBuilds: Codable, Sendable, Equatable {
    public var activeSlots: Int
    public var allowedSlots: Int
    public var activeTargets: Int
    public var compilerJobs: Int
    public var scratchTarget: HostBudgetScratchTarget

    public init(
        activeSlots: Int,
        allowedSlots: Int,
        activeTargets: Int,
        compilerJobs: Int,
        scratchTarget: HostBudgetScratchTarget
    ) {
        self.activeSlots = max(0, activeSlots)
        self.allowedSlots = max(0, allowedSlots)
        self.activeTargets = max(0, activeTargets)
        self.compilerJobs = max(0, compilerJobs)
        self.scratchTarget = scratchTarget
    }
}

public struct HostBudgetHost: Codable, Sendable, Equatable {
    public var internalFreeGiB: Double
    public var seagateMounted: Bool
    public var seagateFreeGiB: Double
    public var swapUsedGiB: Double
    public var swapTotalGiB: Double
    public var load1: Double
    public var ncpu: Int

    public init(
        internalFreeGiB: Double,
        seagateMounted: Bool,
        seagateFreeGiB: Double,
        swapUsedGiB: Double,
        swapTotalGiB: Double,
        load1: Double,
        ncpu: Int
    ) {
        self.internalFreeGiB = internalFreeGiB.isNaN ? .nan : normalizeZero(max(0, internalFreeGiB))
        self.seagateMounted = seagateMounted
        self.seagateFreeGiB = seagateFreeGiB.isNaN ? .nan : normalizeZero(max(0, seagateFreeGiB))
        self.swapUsedGiB = swapUsedGiB.isNaN ? .nan : normalizeZero(max(0, swapUsedGiB))
        self.swapTotalGiB = swapTotalGiB.isNaN ? .nan : normalizeZero(max(0, swapTotalGiB))
        self.load1 = load1.isNaN ? .nan : normalizeZero(max(0, load1))
        self.ncpu = max(1, ncpu)
    }
}

public enum HostBudgetMCPBackendState: String, Codable, Sendable, Equatable {
    case active
    case hibernated
    case pinnedBrowser = "pinned_browser"
    case stopped
}

public struct HostBudgetMCPBackend: Codable, Sendable, Equatable {
    public var name: String
    public var kind: String
    public var state: HostBudgetMCPBackendState
    public var physFootprintMiB: Double
    public var openBrowserPages: Int

    public init(
        name: String,
        kind: String,
        state: HostBudgetMCPBackendState,
        physFootprintMiB: Double,
        openBrowserPages: Int = 0
    ) {
        self.name = name
        self.kind = kind
        self.state = state
        self.physFootprintMiB = physFootprintMiB.isNaN ? .nan : normalizeZero(max(0, physFootprintMiB))
        self.openBrowserPages = max(0, openBrowserPages)
    }
}

public struct HostBudgetMCPPool: Codable, Sendable, Equatable {
    public var totalBackends: Int
    public var activeBackends: Int
    public var hibernatedBackends: Int
    public var pinnedBrowserBackends: Int
    public var openBrowserPages: Int
    public var poolFootprintMiB: Double
    public var savedMiB: Double
    public var backends: [HostBudgetMCPBackend]

    public init(
        totalBackends: Int,
        activeBackends: Int,
        hibernatedBackends: Int,
        pinnedBrowserBackends: Int,
        openBrowserPages: Int,
        poolFootprintMiB: Double,
        savedMiB: Double,
        backends: [HostBudgetMCPBackend] = []
    ) {
        self.totalBackends = max(0, totalBackends)
        self.activeBackends = max(0, activeBackends)
        self.hibernatedBackends = max(0, hibernatedBackends)
        self.pinnedBrowserBackends = max(0, pinnedBrowserBackends)
        self.openBrowserPages = max(0, openBrowserPages)
        self.poolFootprintMiB = poolFootprintMiB.isNaN ? .nan : normalizeZero(max(0, poolFootprintMiB))
        self.savedMiB = savedMiB.isNaN ? .nan : normalizeZero(max(0, savedMiB))
        self.backends = backends
    }

    /// True whenever any browser backend is pinned active by a live client socket, open tab, or active trace.
    public var hasActiveBrowserSession: Bool {
        pinnedBrowserBackends > 0
            || openBrowserPages > 0
            || backends.contains(where: { $0.state == .pinnedBrowser || $0.openBrowserPages > 0 })
    }

    public var allHibernated: Bool {
        totalBackends > 0 && hibernatedBackends == totalBackends && !hasActiveBrowserSession
    }
}

/// Optional read-only self-host MCP gateway session capacity, idle age, and HTTP 503 saturation telemetry
/// derived from existing gateway config/status metadata (`maxSessions`, `sessionTimeout`, active/idle session
/// counts, and post-OAuth `503` session-cap refusals). Additive v1 field; omitted when unconfigured.
public struct HostBudgetGatewaySessions: Codable, Sendable, Equatable {
    public var name: String
    public var activeSessions: Int
    public var maxSessions: Int
    public var idleSessions: Int
    public var sessionTimeoutSeconds: Int?
    public var oldestIdleAgeSeconds: Int?
    public var recent503Count: Int
    public var last503At: Date?

    public init(
        name: String,
        activeSessions: Int,
        maxSessions: Int,
        idleSessions: Int = 0,
        sessionTimeoutSeconds: Int? = nil,
        oldestIdleAgeSeconds: Int? = nil,
        recent503Count: Int = 0,
        last503At: Date? = nil
    ) {
        self.name = name
        self.activeSessions = activeSessions
        self.maxSessions = maxSessions
        self.idleSessions = idleSessions
        self.sessionTimeoutSeconds = sessionTimeoutSeconds
        self.oldestIdleAgeSeconds = oldestIdleAgeSeconds
        self.recent503Count = recent503Count
        self.last503At = last503At
    }

    /// True when the gateway's stateful session table is at or above `maxSessions` (new OAuth-authenticated
    /// session requests are refused with HTTP `503` until an active session closes or an idle session expires).
    public var isSaturated: Bool {
        maxSessions > 0 && activeSessions >= maxSessions
    }

    /// True when >= 85% of `maxSessions` are occupied without yet hitting full saturation.
    public var isNearCapacity: Bool {
        guard maxSessions > 0, !isSaturated else { return false }
        let clampedActive = min(max(0, activeSessions), HostBudgetContract.maxCount)
        let clampedMax = min(max(1, maxSessions), HostBudgetContract.maxCount)
        return Double(clampedActive) / Double(clampedMax) >= 0.85
    }

    /// Estimated seconds remaining before the oldest idle session reaches `sessionTimeoutSeconds` and frees a slot.
    public var estimatedNextExpirySeconds: Int? {
        guard idleSessions > 0,
              let rawTimeout = sessionTimeoutSeconds, rawTimeout > 0,
              let rawOldest = oldestIdleAgeSeconds, rawOldest >= 0 else {
            return nil
        }
        let timeout = min(rawTimeout, HostBudgetContract.maxDurationSeconds)
        let oldest = min(rawOldest, HostBudgetContract.maxDurationSeconds)
        return max(0, timeout - oldest)
    }
}

public struct HostBudgetSnapshot: Codable, Sendable, Equatable {
    public var schema: String
    public var version: Int
    public var generatedAt: Date
    public var tier: HostBudgetTier
    public var reason: String
    public var builds: HostBudgetBuilds
    public var host: HostBudgetHost
    public var mcpPool: HostBudgetMCPPool?
    public var gatewaySessions: HostBudgetGatewaySessions?

    public init(
        schema: String = HostBudgetContract.schema,
        version: Int = HostBudgetContract.version,
        generatedAt: Date,
        tier: HostBudgetTier,
        reason: String,
        builds: HostBudgetBuilds,
        host: HostBudgetHost,
        mcpPool: HostBudgetMCPPool? = nil,
        gatewaySessions: HostBudgetGatewaySessions? = nil
    ) {
        self.schema = schema
        self.version = version
        self.generatedAt = generatedAt
        self.tier = tier
        self.reason = reason
        self.builds = builds
        self.host = host
        self.mcpPool = mcpPool
        self.gatewaySessions = gatewaySessions
    }

    private static func formatWholeMetric(_ value: Double, cap: Int) -> String {
        guard value.isFinite else { return "—" }
        if value <= 0 { return "0" }
        let rounded = value.rounded()
        if rounded >= Double(cap) { return "\(cap)+" }
        return "\(Int(rounded))"
    }

    public func isFutureSkewed(
        now: Date = Date(),
        maxSkew: TimeInterval = HostBudgetContract.maxFutureSkew
    ) -> Bool {
        let delta = generatedAt.timeIntervalSince(now)
        guard delta.isFinite, maxSkew.isFinite else { return false }
        return delta > max(0, maxSkew)
    }

    public func isStale(
        now: Date = Date(),
        staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    ) -> Bool {
        let genEpoch = generatedAt.timeIntervalSince1970
        let nowEpoch = now.timeIntervalSince1970
        guard genEpoch.isFinite, nowEpoch.isFinite, staleAfter.isFinite else { return true }
        if isFutureSkewed(now: now) { return true }
        return now.timeIntervalSince(generatedAt) > max(0, staleAfter)
    }

    public func freshnessLabel(
        now: Date = Date(),
        staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    ) -> String {
        let genEpoch = generatedAt.timeIntervalSince1970
        let nowEpoch = now.timeIntervalSince1970
        guard genEpoch.isFinite, nowEpoch.isFinite, staleAfter.isFinite else { return "stale" }
        if isFutureSkewed(now: now) { return "clock skew" }
        let rawAge = max(0, now.timeIntervalSince(generatedAt))
        guard rawAge.isFinite else { return "stale" }
        let isOld = rawAge > max(0, staleAfter)
        let maxDays = 365_000
        let humanAge: String
        if rawAge < 60 {
            humanAge = "just now"
        } else if rawAge < 3600 {
            humanAge = "\(Int(rawAge / 60)) min ago"
        } else if rawAge < 86_400 {
            humanAge = "\(Int(rawAge / 3600)) h ago"
        } else if rawAge / 86_400 >= Double(maxDays) {
            humanAge = "\(maxDays)+ d ago"
        } else {
            humanAge = "\(Int(rawAge / 86_400)) d ago"
        }
        if isOld {
            return "stale · \(humanAge)"
        }
        return "updated \(humanAge)"
    }

    /// Compact menu-bar tray reading (e.g. "0/2", "1/1", or "Held").
    public var traySlotLabel: String {
        if tier == .held || builds.allowedSlots <= 0 {
            return "Held"
        }
        let active = min(max(0, builds.activeSlots), HostBudgetContract.maxCount)
        let allowed = min(max(0, builds.allowedSlots), HostBudgetContract.maxCount)
        return "\(active)/\(allowed)"
    }

    /// Non-normal state badge for the Limits card header (`nil` when healthy/normal).
    public var nonNormalBadgeLabel: String? {
        switch tier {
        case .normal: return nil
        case .pressured: return "Pressured"
        case .held: return "Held"
        }
    }

    public var headerBadgeLabel: String {
        nonNormalBadgeLabel ?? builds.scratchTarget.badgeLabel
    }

    public var slotsDetailLabel: String {
        let active = min(max(0, builds.activeSlots), HostBudgetContract.maxCount)
        let allowed = min(max(0, builds.allowedSlots), HostBudgetContract.maxCount)
        if tier == .held || allowed <= 0 {
            if active > 0 {
                return "\(active) finishing · held"
            }
            return "Queue held"
        }
        return "\(active) of \(allowed) active"
    }

    public var storageSubtitleLabel: String {
        let cap = Int(HostBudgetContract.maxStorageGiB)
        if builds.scratchTarget == .seagate && host.seagateMounted {
            return "Seagate scratch · \(Self.formatWholeMetric(host.seagateFreeGiB, cap: cap)) GB free"
        }
        return "Internal SSD · \(Self.formatWholeMetric(host.internalFreeGiB, cap: cap)) GB free"
    }

    public var swapSummaryLabel: String {
        guard host.swapUsedGiB.isFinite else { return "Swap — GB" }
        let clamped = normalizeZero(max(0, host.swapUsedGiB))
        if clamped > HostBudgetContract.maxStorageGiB {
            return "Swap \(Int(HostBudgetContract.maxStorageGiB)).0+ GB"
        }
        let roundedTenth = (clamped * 10).rounded() / 10
        return String(format: "Swap %.1f GB", normalizeZero(roundedTenth))
    }

    public var pressureSummaryLabel: String {
        "\(swapSummaryLabel) · \(storageSubtitleLabel)"
    }

    public var mcpHeadlineLabel: String? {
        guard let pool = mcpPool, pool.totalBackends > 0 else { return nil }
        let maxCount = HostBudgetContract.maxCount
        let active = min(max(0, pool.activeBackends), maxCount)
        let hibernated = min(max(0, pool.hibernatedBackends), maxCount)
        let memCap = Int(HostBudgetContract.maxMemoryMiB)
        if pool.hasActiveBrowserSession {
            let tabs = min(max(0, pool.openBrowserPages), maxCount)
            let browserPart = tabs > 0
                ? "Browser awake (\(tabs) \(tabs == 1 ? "tab" : "tabs"))"
                : "Browser awake"
            if hibernated > 0 {
                return "\(browserPart) · \(hibernated) hibernated"
            }
            return browserPart
        }
        if pool.allHibernated {
            if pool.savedMiB.isFinite, pool.savedMiB >= 1.0 {
                let freed = Self.formatWholeMetric(pool.savedMiB, cap: memCap)
                return "\(hibernated) hibernated · \(freed) MB freed"
            }
            return "\(hibernated) hibernated"
        }
        let fp = Self.formatWholeMetric(pool.poolFootprintMiB, cap: memCap)
        if hibernated > 0 {
            return "\(active) active (\(fp) MB) · \(hibernated) hibernated"
        }
        return "\(active) active · \(fp) MB"
    }

    private static func formatCompactSessionAge(_ rawSeconds: Int) -> String {
        let s = min(max(0, rawSeconds), HostBudgetContract.maxDurationSeconds)
        if s < 60 { return "\(s)s" }
        if s < 3600 { return "\(s / 60)m" }
        if s < 86_400 {
            let h = s / 3600
            let m = (s % 3600) / 60
            return m > 0 ? "\(h)h \(m)m" : "\(h)h"
        }
        return "\(s / 86_400)d"
    }

    public var gatewayHeadlineLabel: String? {
        guard let gw = gatewaySessions, gw.maxSessions > 0 else { return nil }
        let maxCount = HostBudgetContract.maxCount
        let active = min(max(0, gw.activeSessions), maxCount)
        let cap = min(max(1, gw.maxSessions), maxCount)
        let idle = min(max(0, gw.idleSessions), active)
        let refused503 = min(max(0, gw.recent503Count), maxCount)

        let idlePart: String? = {
            guard idle > 0 else { return nil }
            if let oldest = gw.oldestIdleAgeSeconds, oldest >= 0 {
                return "\(idle) idle (\(Self.formatCompactSessionAge(oldest)))"
            }
            return "\(idle) idle"
        }()

        if gw.isSaturated {
            let head = refused503 > 0 ? "\(active)/\(cap) full (503)" : "\(active)/\(cap) full"
            if let idlePart {
                return "\(head) · \(idlePart)"
            }
            return head
        }
        if gw.isNearCapacity {
            let head = "\(active)/\(cap) near cap"
            if let idlePart {
                return "\(head) · \(idlePart)"
            }
            return head
        }
        let head = "\(active)/\(cap) active"
        if let idlePart {
            return "\(head) · \(idlePart)"
        }
        return head
    }

    public func accessibilitySummary(
        now: Date = Date(),
        staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    ) -> String {
        var parts = [
            "Host budget \(tier.title.lowercased())",
            slotsDetailLabel,
            builds.scratchTarget.badgeLabel,
            pressureSummaryLabel,
        ]
        if let mcp = mcpHeadlineLabel {
            parts.append("MCP pool \(mcp)")
        }
        if let gw = gatewayHeadlineLabel {
            parts.append("Gateway \(gw)")
        }
        if isStale(now: now, staleAfter: staleAfter) {
            parts.append(freshnessLabel(now: now, staleAfter: staleAfter))
        }
        return parts.joined(separator: ", ")
    }

    fileprivate mutating func normalizeNegativeZeros() {
        host.internalFreeGiB = normalizeZero(host.internalFreeGiB)
        host.seagateFreeGiB = normalizeZero(host.seagateFreeGiB)
        host.swapUsedGiB = normalizeZero(host.swapUsedGiB)
        host.swapTotalGiB = normalizeZero(host.swapTotalGiB)
        host.load1 = normalizeZero(host.load1)
        if var pool = mcpPool {
            pool.poolFootprintMiB = normalizeZero(pool.poolFootprintMiB)
            pool.savedMiB = normalizeZero(pool.savedMiB)
            for idx in pool.backends.indices {
                pool.backends[idx].physFootprintMiB = normalizeZero(pool.backends[idx].physFootprintMiB)
            }
            mcpPool = pool
        }
    }

    public func validateTelemetry() throws {
        let epoch = generatedAt.timeIntervalSince1970
        guard epoch.isFinite,
              epoch >= HostBudgetContract.minEpochSeconds,
              epoch < HostBudgetContract.maxEpochSecondsExclusive else {
            throw HostBudgetCodecError.invalidTelemetry("generatedAt")
        }

        func checkCount(_ value: Int, _ field: String, min lower: Int = 0, max upper: Int = HostBudgetContract.maxCount) throws {
            guard value >= lower, value <= upper else {
                throw HostBudgetCodecError.invalidTelemetry(field)
            }
        }
        func checkMetric(_ value: Double, _ field: String, max upper: Double) throws {
            guard value.isFinite, value >= 0, value <= upper else {
                throw HostBudgetCodecError.invalidTelemetry(field)
            }
        }

        try checkCount(builds.activeSlots, "builds.activeSlots")
        try checkCount(builds.allowedSlots, "builds.allowedSlots")
        try checkCount(builds.activeTargets, "builds.activeTargets")
        try checkCount(builds.compilerJobs, "builds.compilerJobs")

        try checkMetric(host.internalFreeGiB, "host.internalFreeGiB", max: HostBudgetContract.maxStorageGiB)
        try checkMetric(host.seagateFreeGiB, "host.seagateFreeGiB", max: HostBudgetContract.maxStorageGiB)
        try checkMetric(host.swapUsedGiB, "host.swapUsedGiB", max: HostBudgetContract.maxStorageGiB)
        try checkMetric(host.swapTotalGiB, "host.swapTotalGiB", max: HostBudgetContract.maxStorageGiB)
        try checkMetric(host.load1, "host.load1", max: HostBudgetContract.maxLoadAverage)
        try checkCount(host.ncpu, "host.ncpu", min: 1)

        if let pool = mcpPool {
            try checkCount(pool.totalBackends, "mcpPool.totalBackends")
            try checkCount(pool.activeBackends, "mcpPool.activeBackends")
            try checkCount(pool.hibernatedBackends, "mcpPool.hibernatedBackends")
            try checkCount(pool.pinnedBrowserBackends, "mcpPool.pinnedBrowserBackends")
            try checkCount(pool.openBrowserPages, "mcpPool.openBrowserPages")
            try checkMetric(pool.poolFootprintMiB, "mcpPool.poolFootprintMiB", max: HostBudgetContract.maxMemoryMiB)
            try checkMetric(pool.savedMiB, "mcpPool.savedMiB", max: HostBudgetContract.maxMemoryMiB)
            try checkCount(pool.backends.count, "mcpPool.backends", max: HostBudgetContract.maxBackendsCount)
            for (idx, backend) in pool.backends.enumerated() {
                try checkMetric(backend.physFootprintMiB, "mcpPool.backends[\(idx)].physFootprintMiB", max: HostBudgetContract.maxMemoryMiB)
                try checkCount(backend.openBrowserPages, "mcpPool.backends[\(idx)].openBrowserPages")
            }
        }

        if let gw = gatewaySessions {
            let trimmedName = gw.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty, gw.name.utf8.count <= HostBudgetContract.maxGatewayNameUTF8Bytes else {
                throw HostBudgetCodecError.invalidTelemetry("gatewaySessions.name")
            }
            try checkCount(gw.maxSessions, "gatewaySessions.maxSessions", min: 1)
            try checkCount(gw.activeSessions, "gatewaySessions.activeSessions")
            try checkCount(gw.idleSessions, "gatewaySessions.idleSessions", min: 0, max: gw.activeSessions)
            try checkCount(gw.recent503Count, "gatewaySessions.recent503Count")
            if let timeout = gw.sessionTimeoutSeconds {
                try checkCount(timeout, "gatewaySessions.sessionTimeoutSeconds", min: 1, max: HostBudgetContract.maxDurationSeconds)
            }
            if let oldest = gw.oldestIdleAgeSeconds {
                try checkCount(oldest, "gatewaySessions.oldestIdleAgeSeconds", min: 0, max: HostBudgetContract.maxDurationSeconds)
            }
            if let last503 = gw.last503At {
                let ts = last503.timeIntervalSince1970
                guard ts.isFinite,
                      ts >= HostBudgetContract.minEpochSeconds,
                      ts < HostBudgetContract.maxEpochSecondsExclusive else {
                    throw HostBudgetCodecError.invalidTelemetry("gatewaySessions.last503At")
                }
            }
        }
    }
}

public enum HostBudgetPolicy {
    public struct Evaluation: Sendable, Equatable {
        public var tier: HostBudgetTier
        public var reason: String
        public var allowedSlots: Int
        public var compilerJobs: Int
        public var scratchTarget: HostBudgetScratchTarget
    }

    /// Evaluates host telemetry using the same non-destructive admission thresholds as `relay/build_admission.py`.
    public static func evaluate(
        internalFreeGiB: Double,
        seagateMounted: Bool,
        seagateFreeGiB: Double,
        swapUsedGiB: Double,
        load1: Double,
        ncpu: Int
    ) -> Evaluation {
        guard internalFreeGiB.isFinite, internalFreeGiB >= 0,
              seagateFreeGiB.isFinite, seagateFreeGiB >= 0,
              swapUsedGiB.isFinite, swapUsedGiB >= 0,
              load1.isFinite, load1 >= 0 else {
            return Evaluation(tier: .held, reason: "defer_invalid_telemetry", allowedSlots: 0, compilerJobs: 0, scratchTarget: .internal)
        }
        let useSeagate = seagateMounted && seagateFreeGiB >= 25.0
        let scratch: HostBudgetScratchTarget = useSeagate ? .seagate : .internal

        if internalFreeGiB < 10.0 {
            return Evaluation(tier: .held, reason: "defer_low_internal_disk", allowedSlots: 0, compilerJobs: 0, scratchTarget: scratch)
        }
        if swapUsedGiB >= 16.0 {
            return Evaluation(tier: .held, reason: "defer_critical_swap", allowedSlots: 0, compilerJobs: 0, scratchTarget: scratch)
        }
        if swapUsedGiB >= 12.0 || load1 >= Double(max(1, ncpu)) || (!useSeagate && internalFreeGiB < 15.0) {
            return Evaluation(tier: .pressured, reason: "ok_pressured", allowedSlots: 1, compilerJobs: 2, scratchTarget: scratch)
        }
        return Evaluation(tier: .normal, reason: "ok_normal", allowedSlots: 2, compilerJobs: 4, scratchTarget: scratch)
    }
}

public enum HostBudgetCodecError: Error, Equatable, CustomStringConvertible {
    case tooLarge(Int)
    case malformed
    case wrongSchema(String)
    case unsupportedVersion(Int)
    case invalidTelemetry(String)

    public var description: String {
        switch self {
        case .tooLarge(let n): return "host budget payload too large (\(n) bytes)"
        case .malformed: return "payload is not a host budget snapshot"
        case .wrongSchema(let s): return "unknown host budget schema \(s)"
        case .unsupportedVersion(let v): return "unsupported host budget version \(v)"
        case .invalidTelemetry(let field): return "invalid or out-of-range host budget field \(field)"
        }
    }
}

public enum HostBudgetCodec {
    public static func encode(_ snapshot: HostBudgetSnapshot) throws -> Data {
        guard snapshot.schema == HostBudgetContract.schema else {
            throw HostBudgetCodecError.wrongSchema(snapshot.schema)
        }
        guard snapshot.version == HostBudgetContract.version else {
            throw HostBudgetCodecError.unsupportedVersion(snapshot.version)
        }
        var normalized = snapshot
        normalized.normalizeNegativeZeros()
        try normalized.validateTelemetry()
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(normalized)
        guard data.count <= HostBudgetContract.maxPayloadBytes else {
            throw HostBudgetCodecError.tooLarge(data.count)
        }
        return data
    }

    public static func decode(_ data: Data) throws -> HostBudgetSnapshot {
        guard data.count <= HostBudgetContract.maxPayloadBytes else {
            throw HostBudgetCodecError.tooLarge(data.count)
        }
        struct Header: Decodable {
            var schema: String?
            var version: Int?
        }
        guard let header = try? JSONDecoder().decode(Header.self, from: data),
              let schema = header.schema,
              let version = header.version else {
            throw HostBudgetCodecError.malformed
        }
        guard schema == HostBudgetContract.schema else {
            throw HostBudgetCodecError.wrongSchema(schema)
        }
        guard version == HostBudgetContract.version else {
            throw HostBudgetCodecError.unsupportedVersion(version)
        }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .custom { decoder in
            let s = try decoder.singleValueContainer().decode(String.self)
            if let d = QuotaCodec.parseDate(s) { return d }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "invalid ISO-8601 date \(s)"))
        }
        var decoded: HostBudgetSnapshot
        do {
            decoded = try dec.decode(HostBudgetSnapshot.self, from: data)
        } catch {
            throw HostBudgetCodecError.malformed
        }
        try decoded.validateTelemetry()
        decoded.normalizeNegativeZeros()
        return decoded
    }
}
