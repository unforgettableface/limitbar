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
        #expect(ProviderBillingPool(account: a, shared: pool) != ProviderBillingPool(account: c, shared: nil))
        #expect(ProviderBillingPool(account: a, shared: pool) == ProviderBillingPool(account: c, shared: pool))
        #expect(a != b)
    }
}

extension ProviderAccountTests {
    @Test func additionalAccountsRoundTripWithoutChangingLegacyProjection() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let primary = ProviderQuota(id: .cursor, name: "Cursor", kind: .web, status: .ok)
        var extra = primary
        extra.accountSlot = UUID()
        extra.name = "Cursor · Account 2"
        extra.windows = [QuotaWindow(id: "week", label: "Week", shortLabel: "w", period: .week,
                                     usedPercent: 92, resetsAt: now.addingTimeInterval(3600))]
        let source = SourceDevice(id: "collector", name: "Fixture")
        let e = QuotaEnvelope(origin: .fixture, generatedAt: now, source: source,
                              providers: [primary], additionalAccounts: [extra])
        let data = try QuotaCodec.encode(e)
        #expect(try QuotaCodec.decode(data) == e)
        struct LegacyProjection: Decodable { let providers: [ProviderQuota] }
        let old = JSONDecoder()
        old.dateDecodingStrategy = .iso8601
        #expect(try old.decode(LegacyProjection.self, from: data).providers == [primary])

        var snapshot = CompanionSnapshot()
        QuotaMerge.ingest(e, receivedAt: now, into: &snapshot)
        #expect(snapshot.readings.count == 2)
        #expect(snapshot.reading(extra.selectionID)?.quota.windows.first?.usedPercent == 92)

        var changed = e
        changed.generatedAt = now.addingTimeInterval(1)
        changed.providers[0].status = .expired
        QuotaMerge.ingest(changed, receivedAt: changed.generatedAt, into: &snapshot)
        #expect(snapshot.reading(.cursor)?.quota.status == .expired)
        #expect(snapshot.reading(extra.selectionID)?.quota == extra)

        changed.generatedAt = now.addingTimeInterval(2)
        changed.additionalAccounts = nil
        QuotaMerge.ingest(changed, receivedAt: changed.generatedAt, into: &snapshot)
        #expect(snapshot.readings.map(\.id) == [.cursor])
    }

    @Test func declaredSharedPoolHasOneRepresentativeAndPerAccountReadings() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pool = UUID()
        let primary = ProviderQuota(id: .cursor, name: "Cursor", kind: .web, status: .expired, sharedBillingPool: pool)
        let extra = ProviderQuota(id: .cursor, name: "Cursor · Account 2", kind: .web, status: .ok,
                                  accountSlot: UUID(), sharedBillingPool: pool)
        let e = QuotaEnvelope(origin: .fixture, generatedAt: now, source: SourceDevice(id: "fixture", name: "Fixture"),
                              providers: [primary], additionalAccounts: [extra])
        let snapshot = CompanionSnapshot(envelopes: [StoredEnvelope(envelope: e, receivedAt: now)])
        #expect(snapshot.accountReadings.count == 2)
        #expect(snapshot.readings.map(\.id) == [extra.selectionID])
        #expect(snapshot.reading(primary.selectionID)?.quota.status == .expired)
        #expect(extra.selectionID.vendorID == .cursor)
    }

    @Test func twoCollectorsKeepIndependentOriginalAccountsAndMigrateLegacySelection() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let first = SourceDevice(id: UUID().uuidString, name: "First")
        let second = SourceDevice(id: UUID().uuidString, name: "Second")
        let a = ProviderQuota(id: .cursor, name: "Cursor", kind: .web, status: .ok, plan: "First plan")
        let b = ProviderQuota(id: .cursor, name: "Cursor", kind: .web, status: .ok, plan: "Second plan")
        var snapshot = CompanionSnapshot()
        let legacy = QuotaEnvelope(origin: .collector, generatedAt: now, source: first, providers: [a])
        let modern = QuotaEnvelope(origin: .collector, generatedAt: now.addingTimeInterval(1), source: second,
                                   providers: [b], accountScoped: true)
        QuotaMerge.ingest(legacy, receivedAt: now, into: &snapshot)
        QuotaMerge.ingest(modern, receivedAt: modern.generatedAt, into: &snapshot)
        #expect(snapshot.accountReadings.count == 2)
        #expect(snapshot.reading(.cursor)?.quota.plan == "First plan")
        let secondKey = ProviderID(ProviderAccountID(provider: .cursor, slot: UUID(uuidString: second.id)).storageKey)
        #expect(snapshot.reading(secondKey)?.quota.plan == "Second plan")
        let restored = try JSONDecoder().decode(CompanionSnapshot.self, from: JSONEncoder().encode(snapshot))
        #expect(restored.reading(.cursor)?.quota.plan == "First plan")
        #expect(restored.readings.count == 2)
    }

    @Test func simultaneousResetsHaveDifferentAccountIdentifiers() {
        let expiration = Date(timeIntervalSince1970: 1_800_000_000)
        let a = ProviderQuota(id: .grokBot, name: "Grok Bot", kind: .web, status: .ok, bankedResets: [expiration])
        var b = a
        b.accountSlot = UUID()
        let reported = BankedReset.reported(by: [a, b])
        #expect(Set(reported.map(\.id)).count == 2)
        #expect(Set(reported.compactMap(\.accountID)).count == 2)
    }
}
