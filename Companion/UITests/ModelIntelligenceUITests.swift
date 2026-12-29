import XCTest

final class ModelIntelligenceUITests: XCTestCase {
    private var evidenceDir: URL {
        let env = ProcessInfo.processInfo.environment["ROOMIES_SHOTS_DIR"]
        let path = (env?.isEmpty == false)
            ? env!
            : (NSTemporaryDirectory() as NSString).appendingPathComponent("roomies-mi-shots")
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    private func saveShot(_ app: XCUIApplication, _ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        try? FileManager.default.createDirectory(at: evidenceDir, withIntermediateDirectories: true)
        try? shot.pngRepresentation.write(to: evidenceDir.appendingPathComponent("\(name).png"))
    }

    func testCapturePhoneModelIntelligenceSuite() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("iPhone capture suite runs on iPhone simulator")
        }
        let app = XCUIApplication()
        // 1. Onboarding / Setup state (clean isolated temp dir, no catalog)
        let cleanDir = NSTemporaryDirectory() + "roomies-mi-clean-\(UUID().uuidString)"
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", cleanDir]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model Intelligence"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Your personal model dashboard"].waitForExistence(timeout: 10))
        saveShot(app, "iphone-01-setup-empty")
        app.terminate()

        // 2. Demo Catalog: Overview (Value Frontier + Ready Now + Diff Digest + Roster)
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDemo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model Intelligence"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["models-scope-overview"].waitForExistence(timeout: 10))
        sleep(1)
        saveShot(app, "iphone-02-overview-frontier")

        // Switch chart -> Speed
        let speedBtn = app.buttons["chart-mode-speedVsIntelligence"]
        if speedBtn.waitForExistence(timeout: 5) {
            speedBtn.tap()
            sleep(1)
            saveShot(app, "iphone-03-overview-speed")
        }

        // Switch chart -> Reasoning diminishing returns
        let reasoningBtn = app.buttons["chart-mode-reasoningReturns"]
        if reasoningBtn.waitForExistence(timeout: 5) {
            reasoningBtn.tap()
            sleep(2)
            saveShot(app, "iphone-04-overview-reasoning")
        }

        // Scroll slightly to show roster cards with Quota + Council strips + Providers & Tiers trigger
        app.swipeUp()
        sleep(1)
        saveShot(app, "iphone-05-overview-roster-cards")

        // Open Providers & Tiers expandable tree -> unfold Claude + ChatGPT + GPT-6.2 Sol
        let providersBtn = app.buttons["models-providers-tiers-button"]
        if providersBtn.waitForExistence(timeout: 5) {
            providersBtn.tap()
            XCTAssertTrue(app.navigationBars["Providers & Tiers"].waitForExistence(timeout: 5))
            let expandClaude = app.buttons["provider-expand-anthropic"]
            if expandClaude.waitForExistence(timeout: 3) { expandClaude.tap() }
            let expandOpenAI = app.buttons["provider-expand-openai"]
            if expandOpenAI.waitForExistence(timeout: 3) {
                expandOpenAI.tap()
                let expandSol = app.buttons["Expand GPT-6.2 Sol reasoning levels"]
                if expandSol.waitForExistence(timeout: 3) { expandSol.tap() }
            }
            sleep(1)
            saveShot(app, "iphone-12-providers-tiers-tree")
            app.buttons["Done"].tap()
        }

        // Open Customize Benchmarks sheet
        let customizeBtn = app.buttons["models-customize-button"]
        if customizeBtn.waitForExistence(timeout: 5) {
            customizeBtn.tap()
            XCTAssertTrue(app.navigationBars["Personalize"].waitForExistence(timeout: 5))
            sleep(1)
            saveShot(app, "iphone-06-customize-benchmarks")
            app.buttons["Done"].tap()
        }

        // Compare scope -> Load my roster
        app.buttons["models-scope-compare"].tap()
        sleep(1)
        let loadRoster = app.buttons["Load my roster"]
        if loadRoster.waitForExistence(timeout: 3) {
            loadRoster.tap()
            sleep(1)
        }
        saveShot(app, "iphone-07-compare-matrix")

        // Releases scope
        app.buttons["models-scope-releases"].tap()
        sleep(1)
        saveShot(app, "iphone-08-releases-radar")

        // Value scope
        app.buttons["models-scope-value"].tap()
        sleep(1)
        saveShot(app, "iphone-09-value-workloads")

        // Catalog scope (scroll horizontal scope bar before querying offscreen hittability)
        app.buttons["models-scope-releases"].swipeLeft()
        sleep(1)
        let discoverBtn = app.buttons["models-scope-discover"]
        XCTAssertTrue(discoverBtn.waitForExistence(timeout: 5))
        discoverBtn.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.textFields["Search models or creators"].waitForExistence(timeout: 5))
        sleep(1)
        saveShot(app, "iphone-10-catalog-discover")
        app.terminate()
    }

    func testCaptureDuoPostures() throws {
        guard UIDevice.current.userInterfaceIdiom == .phone else {
            throw XCTSkip("Duo posture captures run on iPhone simulator")
        }
        XCUIDevice.shared.orientation = .portrait

        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesDuoPosture", "book", "-RoomiesDuoExactFrame", "-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDemo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model Intelligence"].waitForExistence(timeout: 20))
        sleep(1)
        saveShot(app, "duo-01-book-models-two-leaf")
        app.terminate()

        app.launchArguments = ["-RoomiesDuoPosture", "cover", "-RoomiesDuoExactFrame", "-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDemo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model Intelligence"].waitForExistence(timeout: 20))
        sleep(1)
        saveShot(app, "duo-02-cover-models")
        app.terminate()
    }

    func testCapturePadAdaptiveOrientations() throws {
        guard UIDevice.current.userInterfaceIdiom == .pad else {
            throw XCTSkip("iPad adaptive orientation capture runs on iPad simulator")
        }
        addTeardownBlock { XCUIDevice.shared.orientation = .portrait }

        let app = XCUIApplication()
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDemo"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Model Intelligence"].waitForExistence(timeout: 20))
        sleep(1)
        saveShot(app, "ipad-01-models-portrait")

        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(2)
        saveShot(app, "ipad-02-models-landscape-split")
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }

    private func makeChartFixture() throws -> String {
        let dir = NSTemporaryDirectory() + "roomies-mi-persist-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let catJSON = """
        {"models":[
          {"id":"m1","name":"Alpha (High)","slug":"alpha-high","release_date":"2026-12-20","model_creator":{"id":"anthropic","name":"Anthropic"},"evaluations":{"artificial_analysis_intelligence_index":65},"pricing":{"price_1m_input_tokens":4,"price_1m_output_tokens":20},"performance_v3":{"mean_output_tokens_per_second":60}},
          {"id":"m2","name":"Beta (Low)","slug":"beta-low","release_date":"2026-12-22","model_creator":{"id":"openai","name":"OpenAI"},"evaluations":{"artificial_analysis_intelligence_index":58},"pricing":{"price_1m_input_tokens":1,"price_1m_output_tokens":5},"performance_v3":{"mean_output_tokens_per_second":120}}
        ],"fetchedAt":\(Date().timeIntervalSinceReferenceDate),"indexVersion":5.1}
        """
        try Data(catJSON.utf8).write(to: URL(fileURLWithPath: dir).appendingPathComponent("catalog.json"))
        let prefsJSON = """
        {"roster":["m1","m2"],"baselineModelID":"m1","defaultScope":"overview","defaultChartMode":"valueFrontier"}
        """
        try Data(prefsJSON.utf8).write(to: URL(fileURLWithPath: dir).appendingPathComponent("preferences.json"))

        return dir
    }

    func testChartRangesAndPointDetails() throws {
        let dir = try makeChartFixture()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", dir]
        app.launch()
        let zoomIn = app.buttons["chart-zoom-in"]
        let zoom = app.buttons["chart-zoom-levels"]
        let reset = app.buttons["chart-reset"]
        let axis = app.staticTexts["chart-y-axis"]
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 20))
        XCTAssertTrue(axis.exists)
        XCTAssertFalse(reset.isEnabled)

        app.buttons["X"].tap()
        zoomIn.tap()
        XCTAssertTrue(zoom.label.contains("X 1.6× · Y 1×"))
        let beforePan = try XCTUnwrap(axis.value as? String)
        zoom.tap()
        app.buttons["Pan X left"].tap()
        let afterPan = try XCTUnwrap(axis.value as? String)
        XCTAssertNotEqual(beforePan, afterPan)
        XCTAssertEqual(beforePan.components(separatedBy: ", Y ").last, afterPan.components(separatedBy: ", Y ").last)
        app.buttons["Y"].tap()
        zoomIn.tap()
        XCTAssertTrue(zoom.label.contains("X 1.6× · Y 1.6×"))
        let beforeYPan = try XCTUnwrap(axis.value as? String)
        zoom.tap()
        app.buttons["Pan Y down"].tap()
        let afterYPan = try XCTUnwrap(axis.value as? String)
        XCTAssertNotEqual(beforeYPan, afterYPan)
        XCTAssertEqual(beforeYPan.components(separatedBy: ", Y ").first, afterYPan.components(separatedBy: ", Y ").first)
        saveShot(app, "after-frontier-zoom")

        let speed = app.buttons["chart-mode-speedVsIntelligence"]
        speed.tap()
        XCTAssertFalse(zoom.exists)
        app.buttons["chart-mode-valueFrontier"].tap()
        XCTAssertTrue(zoom.label.contains("X 1.6× · Y 1.6×"))

        app.terminate()
        app.launch()
        XCTAssertTrue(zoom.waitForExistence(timeout: 20))
        XCTAssertTrue(zoom.label.contains("X 1.6× · Y 1.6×"))
        XCTAssertEqual(axis.value as? String, afterYPan)
        reset.tap()
        XCTAssertFalse(zoom.exists)
        XCTAssertFalse(reset.isEnabled)

        // Beta is the low-cost, lower-scoring point in this fixture.
        let plot = app.descendants(matching: .any).matching(identifier: "chart-value-frontier").firstMatch
        XCTAssertTrue(plot.exists)
        plot.coordinate(withNormalizedOffset: CGVector(dx: 0.21, dy: 0.74)).tap()
        XCTAssertTrue(app.staticTexts["chart-selection-m2"].exists)
        XCTAssertTrue(app.buttons["chart-point-details"].exists)
        saveShot(app, "after-frontier-point")

        plot.pinch(withScale: 1.7, velocity: 1)
        XCTAssertTrue(zoom.waitForExistence(timeout: 5))
        XCTAssertTrue(reset.isEnabled)
        reset.tap()
        XCTAssertFalse(zoom.exists)

        app.buttons["chart-mode-benchmarkBars"].tap()
        XCTAssertTrue(app.staticTexts["Benchmark score"].waitForExistence(timeout: 5))
        saveShot(app, "after-benchmark-bars")
        app.terminate()
    }

    func testPreferencesPersistAcrossRelaunch() throws {
        let dir = try makeChartFixture()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", dir]
        app.launch()
        XCTAssertTrue(app.buttons["models-scope-value"].waitForExistence(timeout: 20))
        app.buttons["models-scope-value"].tap()
        XCTAssertTrue(app.staticTexts["Representative Workload"].waitForExistence(timeout: 5))
        app.terminate()

        // Relaunch against the same directory: must reopen directly on Value tab!
        app.launch()
        XCTAssertTrue(app.staticTexts["Representative Workload"].waitForExistence(timeout: 20))
        app.terminate()
    }
}
