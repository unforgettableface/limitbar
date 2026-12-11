import XCTest

/// Not a check: captures the App Store screenshots from the in-memory demo data (`-RoomiesScreenshots`, DEBUG only).
/// Nothing on the device is changed. Run alone: -only-testing:LimitBarCompanionUITests/AppStoreScreenshotTests
final class AppStoreScreenshotTests: XCTestCase {
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        let now = Date().timeIntervalSinceReferenceDate
        let resets = """
        [{"id":"6F1C2A52-8C1B-4E0A-9C61-2B7F0F9A0001","provider":"Codex","count":2,"date":\(now + 30 * 3600),"includesTime":true,"timeZoneID":"\(TimeZone.current.identifier)"},
         {"id":"6F1C2A52-8C1B-4E0A-9C61-2B7F0F9A0002","provider":"Claude","count":1,"date":\(now + 2.5 * 86_400),"includesTime":true,"timeZoneID":"\(TimeZone.current.identifier)"}]
        """
        let hex = Data(resets.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-RoomiesScreenshots", "-dashboard.bankedResets.v1", "<\(hex)>"]
        app.launch()
        return app
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        sleep(1)
        let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }

    func testCaptureListingScreens() throws {
        let app = launch()
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10))
        sleep(6)                                         // pill fades; clean first frame
        keep(app, "01-dashboard")

        list.swipeUp(velocity: .slow)
        keep(app, "02-dashboard-scrolled")
        list.swipeDown(velocity: .fast)
        sleep(6)

        let card = list.cells.element(boundBy: 2)
        if card.waitForExistence(timeout: 3) {
            card.tap()
            keep(app, "03-provider-detail")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            sleep(1)
        }

        let banked = app.buttons["Banked resets"]
        if banked.waitForExistence(timeout: 3) {
            banked.tap()
            keep(app, "04-banked-resets")
            app.swipeDown(velocity: .fast)
            sleep(1)
        }

        list.swipeUp()
        let settings = app.buttons["Settings"]
        if settings.waitForExistence(timeout: 2) {
            settings.tap()
            keep(app, "05-settings")
        }
    }
}
