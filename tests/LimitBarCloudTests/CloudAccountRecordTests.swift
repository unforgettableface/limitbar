import CloudKit
import Foundation
import LimitBarKit
import XCTest
@testable import LimitBarCloud

final class CloudAccountRecordTests: XCTestCase {
    func testAdditionalAccountSurvivesExistingPrivateRecordShape() throws {
        let source = SourceDevice(id: "fixture", name: "Fixture")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let pool = UUID()
        let legacy = ProviderQuota(id: .muse, name: "Muse", kind: .web, status: .expired, sharedBillingPool: pool)
        let extra = ProviderQuota(id: .muse, name: "Muse · Account 2", kind: .web, status: .ok,
                                  accountSlot: UUID(), sharedBillingPool: pool)
        let envelope = QuotaEnvelope(origin: .collector, generatedAt: now, source: source,
                                     providers: [legacy], additionalAccounts: [extra])
        let record = try CloudQuotaRecord.makeRecord(envelope)
        XCTAssertEqual(record.recordID, CloudQuotaRecord.recordID(sourceID: source.id))
        XCTAssertEqual(record.recordType, "QuotaEnvelope")
        XCTAssertEqual(try CloudQuotaRecord.envelope(from: record), envelope)
    }
}
