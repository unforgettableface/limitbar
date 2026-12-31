import Foundation
import LimitBarKit

extension Vendor {
    var legacyAccount: ProviderAccountID { ProviderAccountID(provider: ProviderID(rawValue)) }
    var allowsAdditionalAccounts: Bool { kind == .web }

    func account(_ id: ProviderAccountID?) -> ProviderAccountID {
        guard let id, id.provider == legacyAccount.provider else { return legacyAccount }
        return id
    }
}

/// The original slots continue to use their exact existing UserDefaults keys, including the original
/// WebKit store UUID, without copying session data or changing a working login.
struct CollectorAccounts: Codable {
    private(set) var extras: [ProviderAccount] = []
    private(set) var selections: [String: ProviderAccountID] = [:]
    private(set) var primaryPools: [String: UUID] = [:]
    private var nextNumber: [String: Int] = [:]
    private static let key = "provider.accounts.v1"

    static func load(defaults: UserDefaults = .standard) -> Self {
        guard let data = defaults.data(forKey: key),
              let accounts = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return accounts
    }

    func save(defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    func accounts(for v: Vendor) -> [ProviderAccount] {
        if v.kind == .accountFree { return [ProviderAccount(id: v.legacyAccount, nickname: "Original")] }
        let primary = ProviderAccount(id: v.legacyAccount, nickname: "Original", sharedPool: primaryPools[v.rawValue])
        return [primary] + extras.filter { $0.id.provider == primary.id.provider }
    }

    func selected(for v: Vendor) -> ProviderAccountID {
        let id = selections[v.rawValue] ?? v.legacyAccount
        return contains(id, for: v) ? id : v.legacyAccount
    }

    func contains(_ id: ProviderAccountID, for v: Vendor) -> Bool {
        accounts(for: v).contains { $0.id == id }
    }

    mutating func select(_ id: ProviderAccountID, for v: Vendor) {
        guard contains(id, for: v) else { return }
        selections[v.rawValue] = id.slot == nil ? nil : id
    }

    mutating func add(for v: Vendor) -> ProviderAccountID {
        let id = ProviderAccountID(provider: v.legacyAccount.provider, slot: UUID())
        let number = nextNumber[v.rawValue, default: 2]
        extras.append(ProviderAccount(id: id, nickname: "Account \(number)"))
        nextNumber[v.rawValue] = number + 1
        select(id, for: v)
        return id
    }

    mutating func remove(_ id: ProviderAccountID, for v: Vendor) {
        extras.removeAll { $0.id == id }
        if id.slot == nil { primaryPools[v.rawValue] = nil }
        if selections[v.rawValue] == id { selections[v.rawValue] = nil }
    }

    mutating func setPool(_ pool: UUID?, for id: ProviderAccountID, vendor v: Vendor) {
        guard v.kind != .accountFree, contains(id, for: v) else { return }
        if id.slot == nil {
            primaryPools[v.rawValue] = pool
        } else if let index = extras.firstIndex(where: { $0.id == id }) {
            extras[index].sharedPool = pool
        }
    }
}
