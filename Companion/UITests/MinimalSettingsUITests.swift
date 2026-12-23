import XCTest

/// Local fixtures exercise native Settings without reading or writing CloudKit.
final class MinimalSettingsUITests: XCTestCase {
    @MainActor func testSettingsSummaryAndDestinations() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesScreenshots", "-RoomiesPage", "usage"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let resets = app.buttons["settings-banked-resets"]
        let providers = app.buttons["settings-providers"]
        XCTAssertTrue(resets.waitForExistence(timeout: 5))
        XCTAssertTrue(providers.exists)
        XCTAssertLessThan(resets.frame.midY, providers.frame.midY)
        XCTAssertFalse(app.buttons["settings-copy-diagnostic-receipt"].exists)
        XCTAssertFalse(app.staticTexts["Cloud environment"].exists)
        XCTAssertFalse(app.switches["Show sample data"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["settings-resets-claude"].firstMatch.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Roomies-minimal-settings"; screenshot.lifetime = .keepAlways; add(screenshot)
        resets.tap()
        let banked = app.navigationBars["Banked resets"]
        XCTAssertTrue(banked.waitForExistence(timeout: 5))
        banked.buttons["Done"].tap()
        let status = app.buttons["settings-sync-status"]
        XCTAssertTrue(status.exists)
        XCTAssertFalse((status.value as? String ?? "").isEmpty, "VoiceOver reads age and health, not just dot color")
        status.tap()
        XCTAssertTrue(app.navigationBars["Sync details"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settings-copy-diagnostic-receipt"].exists)
        app.navigationBars.buttons.firstMatch.tap()
        providers.tap()
        XCTAssertTrue(app.navigationBars["Tracked providers"].waitForExistence(timeout: 5))
        let claude = app.buttons["settings-provider-claude"].firstMatch
        XCTAssertTrue(claude.exists)
        let reset = app.descendants(matching: .any)["settings-resets-claude"].firstMatch
        XCTAssertTrue(reset.exists)
        let resetBefore = reset.value as? String
        let before = claude.value as? String
        reset.tap()
        XCTAssertNotEqual(reset.value as? String, resetBefore)
        XCTAssertEqual(claude.value as? String, before, "Reset eligibility never changes tracking")
        reset.tap()
        claude.tap()
        XCTAssertNotEqual(claude.value as? String, before)
        claude.tap()
        XCTAssertEqual(claude.value as? String, before)
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Roomies Pro"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Restore purchases"].waitForExistence(timeout: 5))
    }

    @MainActor func testEmptyAndExplicitSampleExit() throws {
        let app = XCUIApplication()
        // Suppress the historical Dec 11 reset seed. A real manual reset correctly
        // keeps the Limits list visible even before the first Mac snapshot.
        app.launchArguments = ["-RoomiesOfflineUITest", "-dashboard.bankedResets.seed.20261211", "YES",
                               "-dashboard.bankedResets.v1", "<5b5d>"]
        app.launch()
        let enter = app.buttons["Show sample data"].firstMatch
        XCTAssertTrue(enter.waitForExistence(timeout: 8))
        enter.tap()
        let exit = app.buttons["dashboard-exit-sample"].firstMatch
        XCTAssertTrue(exit.waitForExistence(timeout: 8))
        app.terminate()
        app.launch()
        XCTAssertTrue(exit.waitForExistence(timeout: 8))
        exit.tap()
        XCTAssertTrue(enter.waitForExistence(timeout: 8))
        app.buttons["Settings"].firstMatch.tap()
        XCTAssertTrue(app.buttons["settings-sync-status"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["settings-providers"].exists)
        XCTAssertTrue(app.buttons["Sync now"].exists)
    }
}
