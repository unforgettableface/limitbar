import XCTest

final class BankedResetUITests: XCTestCase {
    func testManualBankedResetAppearsAndPersists() throws {
        let app = XCUIApplication()
        app.launch()
        let manager = app.buttons["Banked resets"].firstMatch
        XCTAssertTrue(manager.waitForExistence(timeout: 20))
        manager.tap()
        XCTAssertTrue(app.navigationBars["Banked resets"].waitForExistence(timeout: 5))
        app.buttons["Add a reset"].tap()
        let provider = app.textFields["Provider (e.g. Claude)"]
        XCTAssertTrue(provider.waitForExistence(timeout: 5))
        provider.tap()
        provider.typeText("Test Provider")
        app.buttons["Save"].tap()
        app.navigationBars["Banked resets"].buttons["Done"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "banked-reset-row", "Test Provider")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Independent reset row"
        shot.lifetime = .keepAlways
        add(shot)
        app.terminate()
        app.launch()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
    }
}
