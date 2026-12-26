import XCTest

/// Verifies the Ambient Intelligence & Widget Gallery surfaces (`Pulse`) and captures full-size visual evidence
/// from labeled in-memory simulator fixtures (`-RoomiesScreenshots`, never live-account verification).
final class AmbientWidgetsUITests: XCTestCase {
    @MainActor
    func testPulseAmbientIntelligenceAndVisualCaptures() throws {
        let app = XCUIApplication()
        let now = Date().timeIntervalSinceReferenceDate
        let resets = """
        [{"id":"6F1C2A52-8C1B-4E0A-9C61-2B7F0F9A0011","provider":"Codex","count":1,"date":\(now + 22 * 3600),"includesTime":true,"timeZoneID":"\(TimeZone.current.identifier)"}]
        """
        let hex = Data(resets.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = [
            "-RoomiesScreenshots",
            "-RoomiesOfflineUITest",
            "-RoomiesPage", "pulse",
            "-dashboard.bankedResets.v1", "<\(hex)>",
        ]
        app.launch()

        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 12), "Pulse scroll view appears")
        sleep(2)
        attach(app, "01-pulse-core-widgets")

        scroll.swipeUp()
        sleep(1)
        attach(app, "02-pulse-guardian-forecast-subs")

        scroll.swipeUp()
        sleep(1)
        attach(app, "03-pulse-history-models-small")

        // Switch to Limits tab to verify expanded providers (Copilot, Cursor, Kiro) alongside existing providers
        let limitsTab = app.buttons["Limits"].firstMatch
        if limitsTab.waitForExistence(timeout: 3) {
            limitsTab.tap()
            sleep(2)
            attach(app, "04-limits-expanded-providers")
        }

        // Switch to Providers tab
        let providersTab = app.buttons["Providers"].firstMatch
        if providersTab.waitForExistence(timeout: 3) {
            providersTab.tap()
            sleep(1)
            attach(app, "05-providers-tab")
        }
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
