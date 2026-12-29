import Foundation
import LimitBarKit

/// Banked resets typed in on this Mac, for providers that don't report their own (Claude). Kept in the app's
/// defaults; sent to the iPhone with the provider's reading.
enum ManualResets {
    private static let key = "banked.manual.v1"

    static func load(now: Date = Date()) -> [BankedReset] {
        let all = UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode([BankedReset].self, from: $0) } ?? []
        return BankedReset.active(all, at: now)
    }

    static func save(_ list: [BankedReset]) {
        guard let d = try? JSONEncoder().encode(list) else { return }
        UserDefaults.standard.set(d, forKey: key)
    }

    /// `providers` with these resets added to the provider each belongs to, one date per reset.
    static func adding(_ manual: [BankedReset], to providers: [ProviderQuota]) -> [ProviderQuota] {
        providers.map { p in
            let dates = manual.filter { reset in
                if let account = reset.accountID { return account == p.accountID }
                return p.accountSlot == nil && reset.provider == p.name
            }.flatMap { Array(repeating: $0.expiryBoundary, count: $0.count) }
            guard !dates.isEmpty else { return p }
            var q = p
            q.bankedResets = (p.bankedResets ?? []) + dates
            return q
        }
    }
}
