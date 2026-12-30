import Foundation

/// The normalized quota contract the Mac publishes and every other surface (iPhone app, widgets, later Watch,
/// Live Activities, notifications) consumes. Normalized quota only: provider identity, windows, % used, resets,
/// plan and balance labels, status and timestamps. Never a token, cookie, account e-mail, raw response or log.
///
/// Versioning: `version` is the MAJOR version. Adding optional fields or new enum values is not a new version —
/// readers ignore unknown keys and map unknown enum values to `.unknown`. Renaming, removing or changing the
/// meaning of a field is a new major version; readers refuse majors they do not know (`QuotaCodecError`).
public enum QuotaContract {
    public static let schema = "limitbar.quota"
    public static let version = 1
    /// CloudKit records hold at most 1 MB; a normal envelope is a few KB.
    public static let maxPayloadBytes = 256 * 1024
    /// 4-digit UTC ISO-8601 timestamp bounds (`0001-01-01T00:00:00Z` ..< `10000-01-01T00:00:00Z` under Foundation ICU).
    public static let minEpochSeconds: TimeInterval = -62_135_769_600
    public static let maxEpochSecondsExclusive: TimeInterval = 253_402_300_800
}

// MARK: - Open string enums (unknown values decode instead of failing)

/// A provider, by the Mac's stable raw id ("claude", "codex", "gemini", "grok", "muse", "devin", "geminiapp",
/// "duet"). Open-ended: a provider added on a newer Mac still decodes on an older iPhone.
public struct ProviderID: RawRepresentable, Codable, Hashable, Sendable, Comparable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ raw: String) { self.rawValue = raw }
    public init(from decoder: Decoder) throws { rawValue = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(rawValue) }
    public static func < (a: ProviderID, b: ProviderID) -> Bool { a.rawValue < b.rawValue }
    public var description: String { rawValue }

    public static let claude = ProviderID("claude"), codex = ProviderID("codex"), gemini = ProviderID("gemini"),
                      grok = ProviderID("grok"), grokBot = ProviderID("grokbot"),
                      copilot = ProviderID("copilot"), kiro = ProviderID("kiro"),
                      amp = ProviderID("amp"), cursor = ProviderID("cursor"),
                      openRouter = ProviderID("openrouter"),
                      muse = ProviderID("muse"), devin = ProviderID("devin"),
                      geminiApp = ProviderID("geminiapp"), duet = ProviderID("duet")
    /// Display order when nothing else decides it (matches the Mac's own order).
    public static let knownOrder: [ProviderID] = [
        .claude, .gemini, .codex, .grok, .grokBot, .copilot, .kiro, .amp, .cursor, .openRouter,
        .muse, .devin, .geminiApp, .duet
    ]
}

/// Why a provider shows (or does not show) numbers on the Mac. Mirrors the Mac's VendorState.
public enum ProviderStatus: String, Codable, Sendable, CaseIterable {
    case ok, missing, untrusted, signedOut, failed, expired, disabled, unknown
    public init(from decoder: Decoder) throws {
        self = ProviderStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// How the Mac obtains the provider: a local CLI, a signed-in web session, or another provider's pool.
public enum ProviderKind: String, Codable, Sendable {
    case cli, web, shared, unknown
    public init(from decoder: Decoder) throws {
        self = ProviderKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// Where an envelope came from. Only `.collector` is a real reading; the others are always labelled in the UI.
public enum DataOrigin: String, Codable, Sendable {
    case collector      // LimitBar on a Mac, from real provider readings
    case sample         // built-in demo data on the phone ("Show sample data")
    case fixture        // tests and development fixtures
    case unknown
    public init(from decoder: Decoder) throws {
        self = DataOrigin(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
    public var isReal: Bool { self == .collector }
}

/// The length of a quota window, derived from the Mac's labels. Drives ring grouping and colour later.
public enum WindowPeriod: String, Codable, Sendable {
    case fiveHour, day, week, month, credit, other
    public init(from decoder: Decoder) throws {
        self = WindowPeriod(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }
}

// MARK: - Payload

/// Identifies the publishing Mac. `id` is a random UUID made once per Mac by LimitBar, not a hardware id.
public struct SourceDevice: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var appVersion: String?
    public init(id: String, name: String, appVersion: String? = nil) {
        self.id = id; self.name = name; self.appVersion = appVersion
    }
}

/// One limit window. `usedPercent` is percent USED, 0–100, or nil when the vendor gave no number.
public struct QuotaWindow: Codable, Hashable, Sendable, Identifiable {
    public var id: String               // stable within a provider: "5-hour", "week", "promo-credit", …
    public var label: String            // "5-hour", "Week", "Weekly credits"
    public var shortLabel: String       // "5h", "w"
    public var period: WindowPeriod
    public var usedPercent: Double?
    public var resetsAt: Date?
    /// The vendor gave only a calendar day: `resetsAt` is that day's start and must be shown as a date.
    public var resetIsDateOnly: Bool

    public init(id: String, label: String, shortLabel: String, period: WindowPeriod, usedPercent: Double?,
                resetsAt: Date?, resetIsDateOnly: Bool = false) {
        self.id = id; self.label = label; self.shortLabel = shortLabel; self.period = period
        self.usedPercent = usedPercent.flatMap(QuotaWindow.validPercent); self.resetsAt = resetsAt
        self.resetIsDateOnly = resetIsDateOnly
    }

    enum CodingKeys: String, CodingKey { case id, label, shortLabel, period, usedPercent, resetsAt, resetIsDateOnly }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? QuotaWindow.slug(label)
        shortLabel = try c.decodeIfPresent(String.self, forKey: .shortLabel) ?? ""
        period = try c.decodeIfPresent(WindowPeriod.self, forKey: .period) ?? .other
        // A percentage outside 0…100 is dropped, never clamped (the Mac's own rule).
        usedPercent = try c.decodeIfPresent(Double.self, forKey: .usedPercent).flatMap(QuotaWindow.validPercent)
        resetsAt = try c.decodeIfPresent(Date.self, forKey: .resetsAt)
        resetIsDateOnly = try c.decodeIfPresent(Bool.self, forKey: .resetIsDateOnly) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(label, forKey: .label)
        try c.encode(shortLabel, forKey: .shortLabel)
        try c.encode(period, forKey: .period)
        try c.encodeIfPresent(usedPercent.flatMap(QuotaWindow.validPercent), forKey: .usedPercent)
        try c.encodeIfPresent(resetsAt, forKey: .resetsAt)
        try c.encode(resetIsDateOnly, forKey: .resetIsDateOnly)
    }

    public var remainingPercent: Double? { usedPercent.flatMap(QuotaWindow.validPercent).map { max(0, 100 - $0) } }

    /// The reset has happened since the reading: the old % is obsolete (not 0 %).
    public func resetPassed(at now: Date) -> Bool {
        guard let r = effectiveReset else { return false }
        return r <= now
    }

    /// The moment the reset counts as over: a date-only reset lasts through its day.
    public var effectiveReset: Date? { resetIsDateOnly ? resetsAt?.addingTimeInterval(86_400) : resetsAt }

    public static func validPercent(_ v: Double) -> Double? {
        guard v.isFinite, v >= 0, v <= 100 else { return nil }
        return v == 0 ? 0.0 : v
    }

    /// "5-hour" → "5-hour", "Weekly credits" → "weekly-credits".
    public static func slug(_ s: String) -> String {
        let parts = s.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.isEmpty ? "window" : parts.joined(separator: "-")
    }

    /// The period from the Mac's short and long labels.
    public static func period(label: String, short: String) -> WindowPeriod {
        let l = label.lowercased(), s = short.lowercased()
        if s == "5h" || l.contains("5-hour") || l.contains("5 hour") || l.contains("session") { return .fiveHour }
        if l.contains("credit") || l == "duet" { return .credit }      // "Duet": Claude Duet's promotional credit
        if s == "w" || l.contains("week") || l == "7d" || s == "7d" { return .week }
        if s == "d" || l.contains("day") || l.contains("daily") { return .day }
        if l.contains("month") { return .month }
        return .other
    }
}

/// A balance that is not a quota window ("$12.40", "9.8B tokens left"). `usedPercent` only with a real total.
public struct QuotaBalance: Codable, Hashable, Sendable {
    public var label: String
    public var value: String
    public var usedPercent: Double?
    public var footnote: String?
    public init(label: String, value: String, usedPercent: Double? = nil, footnote: String? = nil) {
        self.label = label; self.value = value; self.usedPercent = usedPercent.flatMap(QuotaWindow.validPercent)
        self.footnote = footnote
    }

    enum CodingKeys: String, CodingKey { case label, value, usedPercent, footnote }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        label = try c.decode(String.self, forKey: .label)
        value = try c.decode(String.self, forKey: .value)
        usedPercent = try c.decodeIfPresent(Double.self, forKey: .usedPercent).flatMap(QuotaWindow.validPercent)
        footnote = try c.decodeIfPresent(String.self, forKey: .footnote)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(label, forKey: .label)
        try c.encode(value, forKey: .value)
        try c.encodeIfPresent(usedPercent.flatMap(QuotaWindow.validPercent), forKey: .usedPercent)
        try c.encodeIfPresent(footnote, forKey: .footnote)
    }
}

/// One provider's normalized state as the Mac last knew it.
public struct ProviderQuota: Codable, Hashable, Sendable, Identifiable {
    public var id: ProviderID
    /// Optional extension for a collector-managed login slot and explicitly shared allowance.
    public var accountSlot: UUID?
    public var sharedBillingPool: UUID?
    public var accountID: ProviderAccountID { ProviderAccountID(provider: id, slot: accountSlot) }
    public var selectionID: ProviderID { ProviderID(accountID.storageKey) }
    public var billingPool: ProviderBillingPool { ProviderBillingPool(account: accountID, shared: sharedBillingPool) }
    public var name: String              // "Claude", "Gemini App"
    public var product: String?          // "Claude Code", "Gemini app subscription"
    public var kind: ProviderKind
    public var status: ProviderStatus
    public var plan: String?
    /// The window the Mac's menu bar shows for this provider: the headline ring.
    public var headlineWindowID: String?
    public var windows: [QuotaWindow]
    public var balances: [QuotaBalance]
    public var notes: [String]
    /// When the provider's numbers were taken (not when they were published).
    public var measuredAt: Date?
    /// The Mac's last failure text for this provider, if any (fixed texts, never a response body).
    public var issue: String?
    /// The Mac could not refresh and is re-sending its last good reading (failed read or expired session).
    public var isCarriedOver: Bool
    /// This entry is another provider's pool (Claude Duet → Claude, Grok Build ↔ Grok Bot), not an extra allowance.
    public var sharedWith: ProviderID?
    /// Stable shared billing pool identifier (e.g. `"xai-unified"` when Grok Build & Grok Bot draw from one xAI pool).
    /// Optional v1 field; older readers ignore unknown keys and decode missing keys as `nil`.
    public var billingPoolID: String?
    /// When each banked free reset this provider reports expires, one entry per reset. Nil = it doesn't report them
    /// (or a Mac older than V14); empty = it reports none left.
    public var bankedResets: [Date]?
    /// Billing-cycle / subscription renewal timestamp when explicitly reported by the provider.
    /// Kept distinct from quota window resets (`QuotaWindow.resetsAt`) and promotional credit expiration.
    public var subscriptionRenewalAt: Date?
    /// Promotional / temporary bonus credit expiration timestamp when explicitly reported by the provider.
    /// Kept distinct from recurring quota window resets and subscription renewal dates.
    public var promoExpiresAt: Date?

    public init(id: ProviderID, name: String, product: String? = nil, kind: ProviderKind, status: ProviderStatus,
                plan: String? = nil, headlineWindowID: String? = nil, windows: [QuotaWindow] = [],
                balances: [QuotaBalance] = [], notes: [String] = [], measuredAt: Date? = nil, issue: String? = nil,
                isCarriedOver: Bool = false, sharedWith: ProviderID? = nil, billingPoolID: String? = nil,
                bankedResets: [Date]? = nil,
                subscriptionRenewalAt: Date? = nil, promoExpiresAt: Date? = nil,
                accountSlot: UUID? = nil, sharedBillingPool: UUID? = nil) {
        self.accountSlot = accountSlot; self.sharedBillingPool = sharedBillingPool
        self.id = id; self.name = name; self.product = product; self.kind = kind; self.status = status
        self.plan = plan; self.headlineWindowID = headlineWindowID; self.windows = windows; self.balances = balances
        self.notes = notes; self.measuredAt = measuredAt; self.issue = issue; self.isCarriedOver = isCarriedOver
        self.sharedWith = sharedWith; self.billingPoolID = billingPoolID; self.bankedResets = bankedResets
        self.subscriptionRenewalAt = subscriptionRenewalAt; self.promoExpiresAt = promoExpiresAt
    }

    enum CodingKeys: String, CodingKey {
        case id, name, product, kind, status, plan, headlineWindowID, windows, balances, notes, measuredAt, issue,
             isCarriedOver, sharedWith, billingPoolID, bankedResets, subscriptionRenewalAt, promoExpiresAt,
             accountSlot, sharedBillingPool
    }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = try c.decode(ProviderID.self, forKey: .id)
        accountSlot = try c.decodeIfPresent(UUID.self, forKey: .accountSlot)
        sharedBillingPool = try c.decodeIfPresent(UUID.self, forKey: .sharedBillingPool)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? id.rawValue
        product = try c.decodeIfPresent(String.self, forKey: .product)
        kind = try c.decodeIfPresent(ProviderKind.self, forKey: .kind) ?? .unknown
        status = try c.decodeIfPresent(ProviderStatus.self, forKey: .status) ?? .unknown
        plan = try c.decodeIfPresent(String.self, forKey: .plan)
        headlineWindowID = try c.decodeIfPresent(String.self, forKey: .headlineWindowID)
        windows = try c.decodeIfPresent([QuotaWindow].self, forKey: .windows) ?? []
        balances = try c.decodeIfPresent([QuotaBalance].self, forKey: .balances) ?? []
        notes = try c.decodeIfPresent([String].self, forKey: .notes) ?? []
        measuredAt = try c.decodeIfPresent(Date.self, forKey: .measuredAt)
        issue = try c.decodeIfPresent(String.self, forKey: .issue)
        isCarriedOver = try c.decodeIfPresent(Bool.self, forKey: .isCarriedOver) ?? false
        sharedWith = try c.decodeIfPresent(ProviderID.self, forKey: .sharedWith)
        billingPoolID = try c.decodeIfPresent(String.self, forKey: .billingPoolID)
        bankedResets = try c.decodeIfPresent([Date].self, forKey: .bankedResets)
        subscriptionRenewalAt = try c.decodeIfPresent(Date.self, forKey: .subscriptionRenewalAt)
        promoExpiresAt = try c.decodeIfPresent(Date.self, forKey: .promoExpiresAt)
    }

    /// The headline window: the Mac's bar window, else the most-used window.
    public var headline: QuotaWindow? {
        if let h = headlineWindowID, let w = windows.first(where: { $0.id == h }) { return w }
        return windows.max { ($0.usedPercent ?? -1) < ($1.usedPercent ?? -1) }
    }

    /// Numbers worth drawing exist (a good reading, or the last good one carried over).
    public var hasReading: Bool { (status == .ok || status == .expired) && !windows.isEmpty }
}

/// What one Mac publishes: every enabled provider's normalized state at `generatedAt`.
public struct QuotaEnvelope: Codable, Hashable, Sendable {
    public var schema: String
    public var version: Int
    public var origin: DataOrigin
    /// When the Mac assembled this envelope. The Mac re-publishes at least every `heartbeat` even when nothing
    /// changed, so an old `generatedAt` means the Mac (or its sync) is offline.
    public var generatedAt: Date
    public var source: SourceDevice
    /// Legacy projection: at most one original slot per vendor.
    public var providers: [ProviderQuota]
    public var additionalAccounts: [ProviderQuota]?
    /// A modern collector's original slots belong to that collector. Historical envelopes omitted this
    /// declaration and treated a vendor as one cross-Mac reading.
    public var accountScoped: Bool?
    public var allAccounts: [ProviderQuota] { providers + (additionalAccounts ?? []) }

    public init(origin: DataOrigin, generatedAt: Date, source: SourceDevice, providers: [ProviderQuota],
                additionalAccounts: [ProviderQuota]? = nil, accountScoped: Bool? = nil) {
        self.schema = QuotaContract.schema; self.version = QuotaContract.version
        self.origin = origin; self.generatedAt = generatedAt; self.source = source; self.providers = providers
        self.additionalAccounts = additionalAccounts
        self.accountScoped = accountScoped
    }

    /// The same content, ignoring when it was assembled: used to skip publishing identical state.
    public func sameContent(as other: QuotaEnvelope) -> Bool {
        origin == other.origin && source == other.source && providers == other.providers && additionalAccounts == other.additionalAccounts && accountScoped == other.accountScoped
    }
}
