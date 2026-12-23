import XCTest

/// The sort/settings pill: hidden at launch, shown while the list scrolls, hidden again a few seconds later.
final class DashboardUITests: XCTestCase {
    func testControlPillShowsOnScrollThenHides() throws {
        let app = XCUIApplication()
        // The pill stays up while there is no data, so this needs a filled list. The demo set is in memory only.
        app.launchArguments = ["-RoomiesScreenshots", "-RoomiesPage", "limits"]
        app.launch()
        let settings = app.buttons["Settings"]
        let list = app.collectionViews.firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 10), "dashboard list")
        sleep(6)                                    // let any launch-time reveal time out
        XCTAssertFalse(settings.exists, "pill hidden at launch")

        list.swipeUp()
        XCTAssertTrue(settings.waitForExistence(timeout: 2), "pill shows while scrolling")
        XCTAssertTrue(app.buttons["Sort"].exists, "sort is in the pill")
        let shot = XCTAttachment(screenshot: app.screenshot()); shot.lifetime = .keepAlways; add(shot)

        sleep(2)
        XCTAssertTrue(settings.exists, "pill stays a few seconds")
        sleep(5)
        XCTAssertFalse(settings.exists, "pill hides after scrolling stops")

        list.swipeDown()
        XCTAssertTrue(settings.waitForExistence(timeout: 2), "pill shows again")
        settings.tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 3), "settings opens")
    }

    /// Starts live tracking on the Claude card, captures the Dynamic Island and the Lock Screen card, then stops it.
    func testLiveActivityRings() throws {
        let app = XCUIApplication()
        // Without data there is no card to track and the checks below are skipped, so use the in-memory demo set.
        app.launchArguments = ["-RoomiesScreenshots", "-RoomiesPage", "limits"]
        app.launch()
        let cell = claudeCard(in: app)
        XCTAssertTrue(cell.waitForExistence(timeout: 10), "a provider card")
        cell.swipeLeft()
        let live = app.buttons["Live"]
        let alreadyLive = !live.waitForExistence(timeout: 2)
        if alreadyLive {
            XCTAssertTrue(app.buttons["Stop live"].exists, "the card can be tracked")
        } else {
            live.tap()
        }
        sleep(2)

        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        checkRings(on: springboard, "dynamic-island")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.0))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)))
        sleep(3)
        checkRings(on: springboard, "lock-screen-card")
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        sleep(1)

        app.activate()
        if !alreadyLive {
            let c = claudeCard(in: app)
            XCTAssertTrue(c.waitForExistence(timeout: 5))
            c.swipeLeft()
            let stop = app.buttons["Stop live"]
            XCTAssertTrue(stop.waitForExistence(timeout: 3))
            stop.tap()
        }
    }

    /// Waits for the Claude ring, then takes the picture, so a slow simulator can't give an empty one.
    private func checkRings(on springboard: XCUIApplication, _ name: String) {
        let ring = springboard.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'Claude'")).firstMatch
        let shown = ring.waitForExistence(timeout: 15)
        sleep(1)
        keep(XCUIScreen.main.screenshot(), name)
        if !shown {
            let tree = XCTAttachment(string: springboard.debugDescription)
            tree.name = name + "-tree"; tree.lifetime = .keepAlways; add(tree)
        }
        XCTAssertTrue(shown, "the rings show in \(name)")
    }

    /// By name, because a banked reset that is running out takes the first row and has no "Live" action.
    private func claudeCard(in app: XCUIApplication) -> XCUIElement {
        app.collectionViews.firstMatch.cells.containing(.staticText, identifier: "Claude").firstMatch
    }

    private func keep(_ s: XCUIScreenshot, _ name: String) {
        let a = XCTAttachment(screenshot: s); a.name = name; a.lifetime = .keepAlways; add(a)
    }
}
