import CloudKit
import Foundation
import XCTest
@testable import LimitBarCloud

final class CloudPublishFailureTests: XCTestCase {
    func testInvalidArgumentsDoesNotInventSchemaState() {
        let raw = NSError(domain: CKErrorDomain, code: CKError.Code.invalidArguments.rawValue,
                          userInfo: [NSLocalizedDescriptionKey: "do not disclose record name"])
        let issue = CloudSyncIssue(CloudPublishFailure(stage: .saveRecord, underlying: raw))
        XCTAssertEqual(issue, .invalidArguments)
        XCTAssertEqual(issue.description, "iCloud rejected the request (invalid arguments)")
        XCTAssertEqual(issue.errorKind, .unknown)
    }

    func testPartialFailureRetainsStageAndCodesWithoutNamesOrText() {
        let invalid = NSError(domain: CKErrorDomain, code: CKError.Code.invalidArguments.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: "secret quota text"])
        let raw = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue,
                          userInfo: [CKPartialErrorsByItemIDKey: ["private-record-id": invalid],
                                     NSUnderlyingErrorKey: invalid,
                                     NSLocalizedDescriptionKey: "private iCloud account"])
        let failure = CloudPublishFailure(stage: .ensureZone, underlying: raw)
        XCTAssertEqual(failure.description, "stage=ensure-zone ck=2,12")
        XCTAssertFalse(failure.description.contains("private"))
        XCTAssertFalse(failure.description.contains("secret"))
    }

    func testRequireExpectedResultRejectsEmptyWrongAndRefusedItems() {
        let good: [String: Result<Int, Error>] = ["expected": .success(1)]
        let failure: [String: Result<Int, Error>] = [
            "expected": .failure(NSError(domain: CKErrorDomain, code: 12))
        ]
        XCTAssertNoThrow(try CloudPublishFailure.requireResult(good, for: "expected"))
        XCTAssertThrowsError(try CloudPublishFailure.requireResult(good, for: "other"))
        XCTAssertThrowsError(try CloudPublishFailure.requireResult([String: Result<Int, Error>](), for: "expected"))
        XCTAssertThrowsError(try CloudPublishFailure.requireResult(failure, for: "expected"))
    }
}
