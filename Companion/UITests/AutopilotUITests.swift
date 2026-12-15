import XCTest

/// In-memory quota envelopes only. No account, notifications, StoreKit or cloud setup required.
final class AutopilotUITests: XCTestCase {
    private func launch(_ scenario: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-RoomiesAutopilot", scenario, "-RoomiesOfflineUITest"]
        app.launch()
        XCTAssertTrue(app.staticTexts["autopilot-demo"].waitForExistence(timeout: 25))
        return app
    }

    private func assertPick(_ expected: String, in app: XCUIApplication) {
        let pick = app.staticTexts["autopilot-pick"]
        let check = NSPredicate(format: "label == %@", expected)
        let match = XCTNSPredicateExpectation(predicate: check, object: pick)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 10), .completed)
    }

    private func capture(_ app: XCUIApplication, _ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testTaskSwitchesAndExplanation() {
        let app = launch("surplus")
        assertPick("Codex", in: app)
        XCTAssertTrue(app.staticTexts["autopilot-risk"].exists)
        capture(app, "surplus-coding")
        for (task, provider) in [("tiny", "Gemini"), ("research", "Gemini"), ("overnight", "Devin"), ("coding", "Codex")] {
            let button = app.buttons["autopilot-" + task]
            button.tap()
            XCTAssertTrue(button.isSelected)
            assertPick(provider, in: app)
        }
        app.buttons["autopilot-explain"].tap()
        XCTAssertTrue(app.staticTexts["autopilot-reason"].waitForExistence(timeout: 5))
        capture(app, "explanation")
        app.buttons["autopilot-explain"].tap()
        XCTAssertTrue(app.staticTexts["autopilot-reason"].waitForNonExistence(timeout: 5))
        assertPick("Codex", in: app)
    }

    func testWeeklyBottleneckAndNoReliableRoute() {
        let app = launch("pressure")
        assertPick("Claude", in: app)
        capture(app, "weekly-pressure")
        app.terminate()
        let stale = launch("offline")
        XCTAssertTrue(stale.descendants(matching: .any)["autopilot-wait"].waitForExistence(timeout: 5))
        XCTAssertFalse(stale.staticTexts["autopilot-pick"].exists)
        stale.buttons["autopilot-explain"].tap()
        XCTAssertTrue(stale.staticTexts["autopilot-alternatives"].waitForExistence(timeout: 5))
        capture(stale, "no-route")
    }
}
