import LimitBarKit
import XCTest
@testable import LimitBarCompanion

/// App-side checks that need the iOS target (Info.plist wiring, sample data labelling).
final class CompanionTests: XCTestCase {
    func testConfigComesFromInfoPlist() {
        XCTAssertTrue(CompanionConfig.appGroup.hasPrefix("group."))
        XCTAssertTrue(CompanionConfig.cloudContainer.hasPrefix("iCloud."))
        XCTAssertEqual(CompanionConfig.cloudEnvironment, .development)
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

/// The Live Activity is redrawn by iOS without the app: its rings must age and reset on their own.
final class LiveActivityFreshnessTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func ring(taken: Date?, reset: Date?, used: Double = 62) -> RoomActivityAttributes.Ring {
        .init(id: "claude", name: "Claude", window: "5-hour", usedPercent: used, resetsAt: reset,
              color: .orange, stale: false, takenAt: taken)
    }

    func testFreshRingIsShownAsIs() {
        let r = ring(taken: t0, reset: t0.addingTimeInterval(3600)).asOf(t0.addingTimeInterval(60))
        XCTAssertEqual(r.usedPercent, 62); XCTAssertFalse(r.stale); XCTAssertEqual(r.window, "5-hour")
    }

    func testPassedResetHidesTheOldPercentage() {
        let r = ring(taken: t0, reset: t0.addingTimeInterval(600)).asOf(t0.addingTimeInterval(601))
        XCTAssertNil(r.usedPercent); XCTAssertNil(r.resetsAt); XCTAssertEqual(r.window, "Reset")
    }

    func testOldReadingOrSystemStaleIsDimmed() {
        XCTAssertTrue(ring(taken: t0, reset: nil).asOf(t0.addingTimeInterval(36 * 60)).stale)
        XCTAssertFalse(ring(taken: t0, reset: nil).asOf(t0.addingTimeInterval(34 * 60)).stale)
        XCTAssertTrue(ring(taken: t0.addingTimeInterval(3600), reset: nil).asOf(t0).stale)
        XCTAssertTrue(ring(taken: nil, reset: nil).asOf(t0, systemStale: true).stale)
    }

    func testNextChangeIsTheEarliestAgeingOrReset() {
        let s = RoomActivityAttributes.ContentState(rings: [
            ring(taken: t0, reset: t0.addingTimeInterval(20 * 60)),
            ring(taken: t0, reset: t0.addingTimeInterval(4 * 3600)),
        ])
        XCTAssertEqual(s.nextChange(after: t0), t0.addingTimeInterval(20 * 60))
        XCTAssertEqual(s.nextChange(after: t0.addingTimeInterval(25 * 60)), t0.addingTimeInterval(35 * 60))
        XCTAssertEqual(RoomActivityAttributes.ContentState(rings: []).nextChange(after: t0), t0.addingTimeInterval(45 * 60))
        XCTAssertEqual(s.nextChange(after: t0.addingTimeInterval(20 * 60 - 1)), t0.addingTimeInterval(21 * 60 - 1), "never sooner than a minute")
    }

    func testOlderActivityPayloadWithoutTakenAtStillDecodes() throws {
        let json = #"{"rings":[{"id":"claude","name":"Claude","window":"Week","usedPercent":10,"color":"blue","stale":false}]}"#
        let s = try JSONDecoder().decode(RoomActivityAttributes.ContentState.self, from: Data(json.utf8))
        XCTAssertNil(s.rings[0].takenAt)
    }
}

extension CompanionTests {
    @MainActor
    func testBankedExpiryKeepsMinutesSeparateFromRenewal() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiry = now.addingTimeInterval(7140)
        for age in [60.0, 86400.0] {
            let quota = ProviderQuota(id: .codex, name: "Codex", kind: .cli, status: .ok,
                windows: [QuotaWindow(id: "5h", label: "5-hour", shortLabel: "5h", period: .fiveHour,
                                      usedPercent: 10, resetsAt: now.addingTimeInterval(3600))],
                measuredAt: now.addingTimeInterval(-age), bankedResets: [expiry])
            let source = SourceDevice(id: "fixture", name: "Mac", appVersion: nil)
            let reading = ProviderReading(quota: quota, source: source, generatedAt: now, origin: .collector)
            let banked = BankedReset.reported(by: [quota])
            XCTAssertEqual(banked.map(\.date), [expiry])
            guard let reset = banked.first else { return }
            for sort in ProviderSort.allCases {
                let rows = ResetDashboardRow.ordered([reading], banked: banked, sort: sort, now: now)
                XCTAssertEqual(rows.map(\.id), [.banked(reset.id), .provider(.codex)])
            }
            XCTAssertEqual(BankedResetRow.timeLeft(reset, at: now), "1h 59m")
            XCTAssertEqual(BankedResetRow.timeLeft(reset, at: expiry.addingTimeInterval(-3600)), "1h")
            XCTAssertEqual(BankedResetRow.timeLeft(reset, at: expiry.addingTimeInterval(-60)), "1 min")
            XCTAssertEqual(BankedResetRow.timeLeft(reset, at: expiry.addingTimeInterval(-1)), "<1 min")
            XCTAssertNil(BankedResetRow.timeLeft(reset, at: expiry))
        }
    }
}
