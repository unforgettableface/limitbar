import Foundation
import LimitBarKit
import Testing

struct ProviderAccountTests {
    @Test func legacySlotKeepsOriginalPersistenceKey() throws {
        let legacy = ProviderAccountID(provider: .grokBot)
        let other = ProviderAccountID(provider: .grokBot, slot: UUID())
        let decoded = try JSONDecoder().decode(ProviderAccountID.self, from: JSONEncoder().encode(other))
        #expect(legacy.storageKey == "grokbot")
        #expect(decoded == other)
        #expect(decoded.storageKey == other.storageKey)
        #expect(legacy.storageKey != other.storageKey)
    }

    @Test func billingMembershipDoesNotChangeIdentity() {
        let a = ProviderAccountID(provider: .cursor)
        let b = ProviderAccountID(provider: .cursor, slot: UUID())
        let c = ProviderAccountID(provider: .muse, slot: UUID())
        let pool = UUID()
        #expect(ProviderBillingPool(account: a, shared: nil) != ProviderBillingPool(account: b, shared: nil))
        #expect(ProviderBillingPool(account: a, shared: pool) == ProviderBillingPool(account: b, shared: pool))
        #expect(ProviderBillingPool(account: a, shared: pool) != ProviderBillingPool(account: c, shared: pool))
        #expect(a != b)
    }
}
