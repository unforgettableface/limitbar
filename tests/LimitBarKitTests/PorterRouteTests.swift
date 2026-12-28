import XCTest
@testable import LimitBarKit

final class PorterRouteTests: XCTestCase {
    func testOnlyExactMuseReconnect() {
        XCTAssertEqual(PorterRoute.parse(URL(string: "roomies-porter://reconnect/muse")!), .reconnectMuse)
        for vendor in PorterWebVendor.allCases {
            XCTAssertEqual(
                PorterRoute.parse(URL(string: "roomies-porter://reconnect/\(vendor.rawValue)")!),
                .reconnect(vendor),
                vendor.rawValue
            )
        }
        for text in ["https://reconnect/muse",
                     "roomies-porter://reconnect/claude",
                     "roomies-porter://reconnect/codex",
                     "roomies-porter://reconnect/unknown",
                     "roomies-porter://reconnect/muse?code=123456",
                     "roomies-porter://reconnect/muse#x",
                     "roomies-porter://user:password@reconnect/muse",
                     "roomies-porter://reconnect/%6duse",
                     "roomies-porter://reconnect:123/muse",
                     "roomies-porter://reconnect/muse/extra",
                     "roomies-porter://signin/muse"] {
            XCTAssertNil(PorterRoute.parse(URL(string: text)!), text)
        }
    }
}
