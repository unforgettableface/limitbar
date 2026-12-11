import Foundation

/// What the user has unlocked. The tier comes from an `EntitlementSource`: on the iPhone, an active Roomies Pro
/// App Store subscription (StoreKit 2, mirrored into `CompanionSettings.storeEntitled` for the widgets).
public enum CompanionTier: String, Codable, Sendable {
    case free, pro
    /// Providers tracked at once on the phone and its widgets; nil = unlimited.
    public var providerLimit: Int? { self == .free ? ProviderSelection.freeLimit : nil }
}

public protocol EntitlementSource: Sendable {
    var tier: CompanionTier { get }
}

/// Which providers the phone tracks (dashboard, widget picker, later notifications and Watch).
/// Free: up to `freeLimit`. Untracked providers are still listed, locked, so nothing synced is hidden silently.
public struct ProviderSelection: Codable, Hashable, Sendable {
    /// Providers the free tier tracks at once; Roomies Pro removes the limit. Jose's call: 2 or 3 (V10: 3).
    public static let freeLimit = 3

    /// The user's explicit choice, in their order. Empty and `isCustomized == false` = "use the default".
    public private(set) var chosen: [ProviderID]
    public private(set) var isCustomized: Bool

    public init(chosen: [ProviderID] = [], isCustomized: Bool = false) {
        self.chosen = chosen; self.isCustomized = isCustomized
    }

    public enum ToggleResult: Equatable, Sendable { case added, removed, limitReached }

    /// The tracked providers. Default: the first providers with readings (most useful first), up to the limit.
    /// After a downgrade the user's first choices within the limit stay; the rest become locked, never deleted.
    public func tracked(available: [ProviderReading], tier: CompanionTier) -> [ProviderID] {
        let ids = ordered(available: available)
        guard let limit = tier.providerLimit else { return ids }
        return Array(ids.prefix(limit))
    }

    /// Every chosen provider in order, including ones beyond the free limit (shown locked).
    func ordered(available: [ProviderReading]) -> [ProviderID] {
        if isCustomized { return chosen }
        let withNumbers = available.filter { $0.quota.hasReading }.map(\.id)
        return withNumbers + available.map(\.id).filter { !withNumbers.contains($0) }
    }

    public func isTracked(_ id: ProviderID, available: [ProviderReading], tier: CompanionTier) -> Bool {
        tracked(available: available, tier: tier).contains(id)
    }

    @discardableResult
    public mutating func toggle(_ id: ProviderID, available: [ProviderReading], tier: CompanionTier) -> ToggleResult {
        let current = tracked(available: available, tier: tier)
        // The first change stores exactly what is tracked now, so untracking one provider never silently
        // promotes another; later, locked (beyond-limit) choices are kept for an upgrade.
        var all = isCustomized ? chosen : current
        if current.contains(id) {
            all.removeAll { $0 == id }
            chosen = all; isCustomized = true
            return .removed
        }
        if let limit = tier.providerLimit, current.count >= limit { return .limitReached }
        // Insert right after the tracked ones, so locked (beyond-limit) choices keep their place for an upgrade.
        all.removeAll { $0 == id }
        all.insert(id, at: min(current.count, all.count))
        chosen = all; isCustomized = true
        return .added
    }
}

/// Settings shared by the app and its widgets (App Group file).
public struct CompanionSettings: Codable, Hashable, Sendable {
    public var selection: ProviderSelection
    /// Development override of the tier (DEBUG builds only honour it).
    public var debugTier: CompanionTier?
    public var showSampleData: Bool
    /// Mirror of the App Store entitlement (Roomies Pro subscription), written by the app after StoreKit checks it,
    /// so widgets can read the tier without StoreKit. nil on files written before V10 (= not entitled).
    public var storeEntitled: Bool?

    public init(selection: ProviderSelection = ProviderSelection(), debugTier: CompanionTier? = nil,
                showSampleData: Bool = false) {
        self.selection = selection; self.debugTier = debugTier; self.showSampleData = showSampleData
    }
}
