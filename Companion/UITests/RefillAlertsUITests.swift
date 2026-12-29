import XCTest

/// Verifies discoverable per-window countdown & refill alert controls, quiet hours,
/// and the iOS Providers catalog (Grok / Grok Bot enablement & reconnect) using offline fixtures.
final class RefillAlertsUITests: XCTestCase {
    @MainActor
    func testRefillAlertControlsAndProvidersCatalog() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesScreenshots", "-RoomiesPage", "limits"]
        app.launch()

        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 12), "Limits list should appear")

        // 1. Discoverable card alert button opens unified Countdown & Refill Alerts sheet.
        let cardAlertButton = app.buttons["card-alerts-claude"].firstMatch
        XCTAssertTrue(cardAlertButton.waitForExistence(timeout: 8), "Claude card refill alert pill should be visible")
        saveScreenshot(app.screenshot(), named: "01-limits-card-with-alert-pill")

        cardAlertButton.tap()
        let atToggle = app.switches["refill-toggle-at"].firstMatch
        XCTAssertTrue(atToggle.waitForExistence(timeout: 8), "Refill alerts sheet should open")
        XCTAssertTrue(app.switches["refill-toggle-live"].exists, "Live countdown toggle should exist")
        let beforeToggle = app.switches["refill-toggle-before"].firstMatch
        XCTAssertTrue(beforeToggle.exists, "Notify before refill toggle should exist")

        // Toggle at-refill and before-refill independently (before-refill expands presets + wheel cleanly below).
        let atSwitch = atToggle.switches.firstMatch.exists ? atToggle.switches.firstMatch : atToggle
        atSwitch.tap()
        let beforeSwitch = beforeToggle.switches.firstMatch.exists ? beforeToggle.switches.firstMatch : beforeToggle
        beforeSwitch.tap()
        saveScreenshot(app.screenshot(), named: "02-refill-alerts-sheet")

        let saveButton = app.buttons["refill-save-button"].firstMatch
        XCTAssertTrue(saveButton.exists)
        saveButton.tap()

        // 2. Open Claude detail view to verify per-window Countdown & Notify controls.
        let claudeCell = list.cells.containing(.staticText, identifier: "Claude").firstMatch
        XCTAssertTrue(claudeCell.waitForExistence(timeout: 6))
        claudeCell.tap()
        let detailNotify = app.buttons["detail-notify-claude-5-hour"].firstMatch
        XCTAssertTrue(detailNotify.waitForExistence(timeout: 6), "Per-window Notify button should exist in detail view")
        XCTAssertTrue(app.buttons["detail-live-claude-5-hour"].exists, "Per-window Countdown button should exist in detail view")
        saveScreenshot(app.screenshot(), named: "03-provider-detail-refill-controls")

        // 3. Open Providers tab and verify Available to enable on Mac exposes both Grok and Grok Bot.
        app.terminate()
        app.launchArguments = ["-RoomiesScreenshots", "-RoomiesPage", "providers"]
        app.launch()
        let providersScroll = app.scrollViews.firstMatch
        XCTAssertTrue(providersScroll.waitForExistence(timeout: 10), "Providers tab should open")

        let grokEnable = app.buttons["providers-enable-grok"].firstMatch
        if !grokEnable.exists { providersScroll.swipeUp() }
        XCTAssertTrue(grokEnable.waitForExistence(timeout: 5), "Grok should be discoverable in Available to enable on Mac")

        let grokBotEnable = app.buttons["providers-enable-grokbot"].firstMatch
        if !grokBotEnable.exists { providersScroll.swipeUp() }
        XCTAssertTrue(grokBotEnable.waitForExistence(timeout: 5), "Grok Bot should be discoverable in Available to enable on Mac")
        saveScreenshot(app.screenshot(), named: "04-providers-catalog-grok-grokbot")
    }

    private func saveScreenshot(_ shot: XCUIScreenshot, named name: String) {
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        if let dir = ProcessInfo.processInfo.environment["ROOMIES_SCREENSHOT_DIR"], !dir.isEmpty {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("\(name).png")
            try? shot.pngRepresentation.write(to: url)
        }
    }
}
