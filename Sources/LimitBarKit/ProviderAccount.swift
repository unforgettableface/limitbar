import Foundation

/// Identifies a configured login slot. A nil UUID is the provider's original slot.
public struct ProviderAccountID: Codable, Hashable, Sendable, Comparable {
    public let provider: ProviderID
    public let slot: UUID?

    public init(provider: ProviderID, slot: UUID? = nil) {
        self.provider = provider
        self.slot = slot
    }

    /// Keeps the original key readable by existing preferences, caches and reconnect callers.
    public var storageKey: String {
        slot.map { "\(provider.rawValue)/\($0.uuidString.lowercased())" } ?? provider.rawValue
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.storageKey < rhs.storageKey }
}

public struct ProviderAccount: Codable, Hashable, Sendable, Identifiable {
    public let id: ProviderAccountID
    /// User-defined non-sensitive nickname, kept on the collector.
    public var nickname: String
    public var sharedPool: UUID?

    public init(id: ProviderAccountID, nickname: String, sharedPool: UUID? = nil) {
        self.id = id
        self.nickname = nickname
        self.sharedPool = sharedPool
    }
}

/// Explicit pool membership is separate from login/session identity. Plan names and quota similarity
/// cannot establish that two accounts draw from the same allowance.
public enum ProviderBillingPool: Hashable, Sendable {
    /// Deterministic pool UUID used when live xAI/Grok telemetry proves `grok` and `grokbot` share unified xAI billing.
    public static let xaiUnifiedPoolID = UUID(uuidString: "7E7A1000-0000-4000-8000-584149504F4F")!

    case account(ProviderAccountID)
    case shared(UUID)

    public init(account: ProviderAccountID, shared: UUID?) {
        self = shared.map { .shared($0) } ?? .account(account)
    }
}


extension ProviderID {
    /// Branding and adapter checks use the vendor component of an account-scoped UI key.
    public var vendorID: ProviderID {
        guard let separator = rawValue.lastIndex(of: "/"),
              UUID(uuidString: String(rawValue[rawValue.index(after: separator)...])) != nil else { return self }
        return ProviderID(String(rawValue[..<separator]))
    }
}
