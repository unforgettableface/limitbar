import Foundation

public enum HostBudgetContract {
    public static let schema = "limitbar.host-budget"
    public static let version = 1
    public static let maxPayloadBytes = 65_536
    /// Snapshots older than 10 minutes are dimmed and explicitly labeled stale, never presented as live.
    public static let defaultStaleAfter: TimeInterval = 10 * 60
    /// Tolerated forward clock drift before a snapshot is flagged as clock-skewed rather than live.
    public static let maxFutureSkew: TimeInterval = 2 * 60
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
        self.internalFreeGiB = max(0, internalFreeGiB)
        self.seagateMounted = seagateMounted
        self.seagateFreeGiB = max(0, seagateFreeGiB)
        self.swapUsedGiB = max(0, swapUsedGiB)
        self.swapTotalGiB = max(0, swapTotalGiB)
        self.load1 = max(0, load1)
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
        self.physFootprintMiB = max(0, physFootprintMiB)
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
        self.poolFootprintMiB = max(0, poolFootprintMiB)
        self.savedMiB = max(0, savedMiB)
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

public struct HostBudgetSnapshot: Codable, Sendable, Equatable {
    public var schema: String
    public var version: Int
    public var generatedAt: Date
    public var tier: HostBudgetTier
    public var reason: String
    public var builds: HostBudgetBuilds
    public var host: HostBudgetHost
    public var mcpPool: HostBudgetMCPPool?

    public init(
        schema: String = HostBudgetContract.schema,
        version: Int = HostBudgetContract.version,
        generatedAt: Date,
        tier: HostBudgetTier,
        reason: String,
        builds: HostBudgetBuilds,
        host: HostBudgetHost,
        mcpPool: HostBudgetMCPPool? = nil
    ) {
        self.schema = schema
        self.version = version
        self.generatedAt = generatedAt
        self.tier = tier
        self.reason = reason
        self.builds = builds
        self.host = host
        self.mcpPool = mcpPool
    }

    public func isFutureSkewed(
        now: Date = Date(),
        maxSkew: TimeInterval = HostBudgetContract.maxFutureSkew
    ) -> Bool {
        generatedAt.timeIntervalSince(now) > maxSkew
    }

    public func isStale(
        now: Date = Date(),
        staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    ) -> Bool {
        if isFutureSkewed(now: now) { return true }
        return now.timeIntervalSince(generatedAt) > staleAfter
    }

    public func freshnessLabel(
        now: Date = Date(),
        staleAfter: TimeInterval = HostBudgetContract.defaultStaleAfter
    ) -> String {
        if isFutureSkewed(now: now) { return "clock skew" }
        let age = max(0, Int(now.timeIntervalSince(generatedAt)))
        let humanAge: String
        if age < 60 {
            humanAge = "just now"
        } else if age < 3600 {
            humanAge = "\(age / 60) min ago"
        } else if age < 86_400 {
            humanAge = "\(age / 3600) h ago"
        } else {
            humanAge = "\(age / 86_400) d ago"
        }
        if age > Int(staleAfter) {
            return "stale · \(humanAge)"
        }
        return "updated \(humanAge)"
    }

    /// Compact menu-bar tray reading (e.g. "0/2", "1/1", or "Held").
    public var traySlotLabel: String {
        if tier == .held || builds.allowedSlots <= 0 {
            return "Held"
        }
        return "\(builds.activeSlots)/\(builds.allowedSlots)"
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
        if tier == .held || builds.allowedSlots <= 0 {
            if builds.activeSlots > 0 {
                return "\(builds.activeSlots) finishing · held"
            }
            return "Queue held"
        }
        return "\(builds.activeSlots) of \(builds.allowedSlots) active"
    }

    public var storageSubtitleLabel: String {
        if builds.scratchTarget == .seagate && host.seagateMounted {
            return "Seagate scratch · \(Int(host.seagateFreeGiB.rounded())) GB free"
        }
        return "Internal SSD · \(Int(host.internalFreeGiB.rounded())) GB free"
    }

    public var swapSummaryLabel: String {
        String(format: "Swap %.1f GB", host.swapUsedGiB)
    }

    public var pressureSummaryLabel: String {
        "\(swapSummaryLabel) · \(storageSubtitleLabel)"
    }

    public var mcpHeadlineLabel: String? {
        guard let pool = mcpPool, pool.totalBackends > 0 else { return nil }
        if pool.hasActiveBrowserSession {
            let tabs = pool.openBrowserPages
            let browserPart = tabs > 0
                ? "Browser awake (\(tabs) \(tabs == 1 ? "tab" : "tabs"))"
                : "Browser awake"
            if pool.hibernatedBackends > 0 {
                return "\(browserPart) · \(pool.hibernatedBackends) hibernated"
            }
            return browserPart
        }
        if pool.allHibernated {
            if pool.savedMiB >= 1.0 {
                return "\(pool.hibernatedBackends) hibernated · \(Int(pool.savedMiB.rounded())) MB freed"
            }
            return "\(pool.hibernatedBackends) hibernated"
        }
        let fp = Int(pool.poolFootprintMiB.rounded())
        if pool.hibernatedBackends > 0 {
            return "\(pool.activeBackends) active (\(fp) MB) · \(pool.hibernatedBackends) hibernated"
        }
        return "\(pool.activeBackends) active · \(fp) MB"
    }

    public func accessibilitySummary(now: Date = Date()) -> String {
        var parts = [
            "Host budget \(tier.title.lowercased())",
            slotsDetailLabel,
            builds.scratchTarget.badgeLabel,
            pressureSummaryLabel,
        ]
        if let mcp = mcpHeadlineLabel {
            parts.append("MCP pool \(mcp)")
        }
        if isStale(now: now) {
            parts.append(freshnessLabel(now: now))
        }
        return parts.joined(separator: ", ")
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

    public var description: String {
        switch self {
        case .tooLarge(let n): return "host budget payload too large (\(n) bytes)"
        case .malformed: return "payload is not a host budget snapshot"
        case .wrongSchema(let s): return "unknown host budget schema \(s)"
        case .unsupportedVersion(let v): return "unsupported host budget version \(v)"
        }
    }
}

public enum HostBudgetCodec {
    public static func encode(_ snapshot: HostBudgetSnapshot) throws -> Data {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.sortedKeys]
        let data = try enc.encode(snapshot)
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
        do {
            return try dec.decode(HostBudgetSnapshot.self, from: data)
        } catch {
            throw HostBudgetCodecError.malformed
        }
    }
}
