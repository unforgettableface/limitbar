import LimitBarKit
import XCTest
@testable import LimitBarCompanion

/// App-side checks that need the iOS target (Info.plist wiring, sample data labelling).
final class CompanionTests: XCTestCase {
    func testConfigComesFromInfoPlist() {
        XCTAssertTrue(CompanionConfig.appGroup.hasPrefix("group."))
        XCTAssertTrue(CompanionConfig.cloudContainer.hasPrefix("iCloud."))
        XCTAssertNotNil(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: CompanionConfig.appGroup),
                        "App Group entitlement missing: widgets could not read the synced state")
    }

    func testSampleDataIsAlwaysLabelled() {
        let s = SampleData.snapshot()
        XCTAssertEqual(s.nonRealOrigin, .sample)
        XCTAssertFalse(s.hasRealData)
        XCTAssertTrue(s.readings.allSatisfy { $0.origin == .sample })
    }

    func testSampleEnvelopeSurvivesTheContractCodec() throws {
        let e = SampleData.envelope()
        XCTAssertEqual(try QuotaCodec.decode(try QuotaCodec.encode(e)).providers.count, e.providers.count)
    }
}
