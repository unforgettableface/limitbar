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
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDemo"]
        app.launch()
        let choose = app.buttons["benchmark-choose-providers"]
        XCTAssertTrue(choose.waitForExistence(timeout: 20))
        saveShot(app, "iphone-01-choose-providers")
        choose.tap()
        XCTAssertTrue(app.buttons["benchmark-confirm-providers"].waitForExistence(timeout: 5))
        saveShot(app, "iphone-02-provider-setup")
        app.buttons["benchmark-confirm-providers"].tap()
        let add = app.buttons["benchmark-add-model"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        saveShot(app, "iphone-03-comparison")
        add.tap()
        app.buttons["benchmark-expand-provider-openai"].tap()
        app.buttons["benchmark-family-openai-gpt-6-2-sol"].tap()
        XCTAssertTrue(app.sliders["benchmark-effort-slider"].waitForExistence(timeout: 5))
        saveShot(app, "iphone-04-model-effort")
        app.buttons["benchmark-close-picker"].tap()
        openComparisonEvidence(app)
        app.swipeUp()
        saveShot(app, "iphone-05-benchmark-evidence")
    }

    func testPublishedBenchmarksProviderPickerAndAdHocComparison() throws {
        let dir = try makeChartFixture(configured: false)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", dir]
        app.launch()

        let choose = app.buttons["benchmark-choose-providers"]
        XCTAssertTrue(choose.waitForExistence(timeout: 20))
        choose.tap()
        let anthropic = app.switches["benchmark-provider-anthropic"]
        XCTAssertTrue(anthropic.waitForExistence(timeout: 5))
        // The original roster is proposed, with a confirmation step.
        XCTAssertEqual(anthropic.value as? String, "1")
        XCTAssertEqual(app.switches["benchmark-provider-openai"].value as? String, "1")
        app.buttons["benchmark-confirm-providers"].tap()
        XCTAssertTrue(app.buttons["Side-by-side"].waitForExistence(timeout: 5))
        app.buttons["Side-by-side"].tap()
        XCTAssertTrue(app.buttons["benchmark-edit-m1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["benchmark-edit-m2"].exists)

        app.buttons["benchmark-edit-m2"].tap()
        let effort = app.sliders["benchmark-effort-slider"]
        XCTAssertTrue(effort.waitForExistence(timeout: 5))
        // Slider adjust is best-effort; retry until the top effort sticks.
        for _ in 0..<3 where effort.value as? String != "High" {
            effort.adjust(toNormalizedSliderPosition: 1)
        }
        XCTAssertEqual(effort.value as? String, "High")
        app.buttons["benchmark-close-picker"].tap()
        XCTAssertTrue(app.buttons["benchmark-edit-m3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["benchmark-edit-m2"].exists)
        let scoreTarget = app.buttons["Score target"]
        for _ in 0..<4 where !scoreTarget.isHittable { app.swipeUp() }
        XCTAssertTrue(scoreTarget.waitForExistence(timeout: 5))
        scoreTarget.tap()
        let applyTarget = app.buttons["benchmark-score-target-enabled"]
        for _ in 0..<3 where !applyTarget.isHittable { app.swipeUp() }
        XCTAssertTrue(applyTarget.waitForExistence(timeout: 5))
        applyTarget.tap()
        XCTAssertEqual(applyTarget.value as? String, "On")
        let scoreFloor = app.sliders["benchmark-score-floor"]
        XCTAssertTrue(scoreFloor.waitForExistence(timeout: 5), "Enabled score target must expose its slider")
        // Mid-range keeps every fixture score below the floor; slider adjust is best-effort.
        for _ in 0..<3 where !app.staticTexts["Below target"].exists {
            scoreFloor.adjust(toNormalizedSliderPosition: 0.5)
        }
        XCTAssertTrue(app.staticTexts["Below target"].waitForExistence(timeout: 5))
        applyTarget.tap()
        XCTAssertEqual(applyTarget.value as? String, "Off")
        XCTAssertTrue(app.staticTexts["Below target"].waitForNonExistence(timeout: 5))

        for _ in 0..<4 where !app.buttons["benchmark-add-model"].isHittable { app.swipeDown() }
        app.buttons["benchmark-add-model"].tap()
        app.buttons["Other providers · compare once"].tap()
        app.buttons["benchmark-expand-provider-xai"].tap()
        XCTAssertFalse(app.buttons["benchmark-family-xai-archived"].exists)
        app.buttons["benchmark-family-xai-gamma"].tap()
        app.buttons["benchmark-close-picker"].tap()
        XCTAssertTrue(app.buttons["benchmark-edit-m4"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["This session"].exists)

        app.buttons["benchmark-task-role"].tap()
        app.buttons["Executor"].tap()
        XCTAssertTrue(app.staticTexts["Model Coding Index"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["benchmark-edit-m3"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Model Coding Index"].exists)
        XCTAssertFalse(app.buttons["benchmark-edit-m4"].exists)
        XCTAssertFalse(choose.exists)

        openBenchmarkProviderSettings(app)
        let openAI = app.switches["benchmark-provider-openai"]
        XCTAssertTrue(openAI.waitForExistence(timeout: 5))
        setSwitch(openAI, to: false)
        closeSettings(app)
        XCTAssertTrue(app.buttons["benchmark-edit-m1"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["benchmark-edit-m3"].exists)

        openBenchmarkProviderSettings(app)
        setSwitch(app.switches["benchmark-provider-openai"], to: true)
        closeSettings(app)
        XCTAssertTrue(app.buttons["benchmark-edit-m3"].waitForExistence(timeout: 5))
    }

    func testRankedBarsMultiSelectionAndRadar() throws {
        let dir = try makeChartFixture()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", dir]
        app.launch()
        let alpha = app.buttons["benchmark-select-m1"]
        let beta = app.buttons["benchmark-select-m2"]
        XCTAssertTrue(alpha.waitForExistence(timeout: 20))
        XCTAssertTrue(beta.exists)
        XCTAssertTrue(alpha.label.contains("Remove"))
        alpha.tap()
        XCTAssertTrue(alpha.waitForExistence(timeout: 5))
        XCTAssertTrue(alpha.label.contains("Select"))
        alpha.tap()
        XCTAssertTrue(alpha.label.contains("Remove"))
        saveShot(app, "ranked-intelligence-bars")
        app.buttons["Radar"].tap()
        XCTAssertTrue(app.staticTexts["Capability profile"].waitForExistence(timeout: 5))
        for _ in 0..<3 where !app.buttons["benchmark-radar-axis"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.buttons["benchmark-radar-axis"].exists)
        saveShot(app, "radar-selected-models")
        for _ in 0..<3 where !app.buttons["Side-by-side"].isHittable { app.swipeDown() }
        app.buttons["Side-by-side"].tap()
        XCTAssertTrue(app.buttons["benchmark-edit-m1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["benchmark-edit-m2"].exists)
    }

    // SwiftUI can expose the full label row as a Switch; its midpoint may be
    // blank space. Target the native thumb, then verify the actual state.
    private func setSwitch(_ control: XCUIElement, to enabled: Bool,
                           file: StaticString = #filePath, line: UInt = #line) {
        let expected = enabled ? "1" : "0"
        XCTAssertTrue(control.waitForExistence(timeout: 5), file: file, line: line)
        guard control.exists else { return }
        // The thumb coordinate tap is best-effort; retry until the value flips.
        for _ in 0..<3 where control.value as? String != expected {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.94, dy: 0.5)).tap()
        }
        let changed = NSPredicate(format: "value == %@", expected)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: changed, object: control)], timeout: 5)
        XCTAssertEqual(result, .completed, "Switch must change to \(expected)", file: file, line: line)
    }

    private func openBenchmarkProviderSettings(_ app: XCUIApplication) {
        app.buttons["Usage"].tap()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        app.buttons["settings-benchmark-providers"].tap()
    }

    private func closeSettings(_ app: XCUIApplication) {
        let done = app.buttons["Done"]
        if !done.isHittable { app.navigationBars["Benchmark providers"].buttons["Settings"].tap() }
        done.tap()
        app.buttons["Models"].tap()
    }

    private func openComparisonEvidence(_ app: XCUIApplication) {
        let evidence = app.buttons["Benchmarks & evidence"].firstMatch
        if !evidence.isHittable { app.swipeUp() }
        XCTAssertTrue(evidence.waitForExistence(timeout: 5))
        evidence.tap()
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

    private func makeChartFixture(configured: Bool = true) throws -> String {
        let dir = NSTemporaryDirectory() + "roomies-mi-persist-\(UUID().uuidString)"
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)

        let catJSON = """
        {"models":[
          {"id":"m1","name":"Alpha (High)","slug":"alpha-high","release_date":"2026-12-20","model_creator":{"id":"anthropic","name":"Anthropic"},"evaluations":{"artificial_analysis_intelligence_index":65,"artificial_analysis_coding_index":63,"artificial_analysis_engineering_index":62,"artificial_analysis_economics_index":51,"artificial_analysis_legal_index":42},"artificial_analysis_intelligence_index_cost":{"cost_per_task":{"total_cost":2.2}},"pricing":{"price_1m_input_tokens":4,"price_1m_output_tokens":20},"performance_v3":{"mean_output_tokens_per_second":60}},
          {"id":"m2","name":"Beta (Low)","slug":"beta-low","release_date":"2026-12-22","model_creator":{"id":"openai","name":"OpenAI"},"evaluations":{"artificial_analysis_intelligence_index":58,"artificial_analysis_coding_index":64,"artificial_analysis_engineering_index":65,"artificial_analysis_economics_index":48,"artificial_analysis_legal_index":55},"artificial_analysis_intelligence_index_cost":{"cost_per_task":{"total_cost":0.42}},"pricing":{"price_1m_input_tokens":1,"price_1m_output_tokens":5},"performance_v3":{"mean_output_tokens_per_second":120}},
          {"id":"m3","name":"Beta (High)","slug":"beta-high","release_date":"2026-12-22","model_creator":{"id":"openai","name":"OpenAI"},"evaluations":{"artificial_analysis_intelligence_index":64,"artificial_analysis_coding_index":70,"artificial_analysis_engineering_index":69,"artificial_analysis_economics_index":52,"artificial_analysis_legal_index":60},"artificial_analysis_intelligence_index_cost":{"cost_per_task":{"total_cost":0.83}},"pricing":{"price_1m_input_tokens":1,"price_1m_output_tokens":5},"performance_v3":{"mean_output_tokens_per_second":90}},
          {"id":"m4","name":"Gamma","slug":"gamma","release_date":"2026-12-24","model_creator":{"id":"xai","name":"xAI"},"evaluations":{"artificial_analysis_intelligence_index":59},"pricing":{},"performance_v3":{"mean_output_tokens_per_second":180}},
          {"id":"m5","name":"Archived","slug":"archived","release_date":"2024-12-24","model_creator":{"id":"xai","name":"xAI"},"evaluations":{"artificial_analysis_intelligence_index":44},"pricing":{},"performance_v3":null}
        ],"fetchedAt":\(Date().timeIntervalSinceReferenceDate),"indexVersion":5.1}
        """
        try Data(catJSON.utf8).write(to: URL(fileURLWithPath: dir).appendingPathComponent("catalog.json"))
        let published = configured ? #","publishedProviderIDs":["anthropic","openai"],"publishedComparisonIDs":["m1","m2"]"# : ""
        let prefsJSON = """
        {"roster":["m1","m2"],"baselineModelID":"m1","defaultScope":"overview","defaultChartMode":"valueFrontier"\(published)}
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
        openFocusedCharts(app)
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
        openFocusedCharts(app)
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

    private func openFocusedCharts(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["benchmark-add-model"].waitForExistence(timeout: 20))
        openComparisonEvidence(app)
        let charts = app.buttons["benchmark-open-charts"]
        for _ in 0..<3 where !charts.isHittable { app.swipeUp() }
        XCTAssertTrue(charts.waitForExistence(timeout: 5))
        charts.tap()
    }

    func testPreferencesPersistAcrossRelaunch() throws {
        let dir = try makeChartFixture()
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let app = XCUIApplication()
        app.launchArguments = ["-RoomiesPage", "models", "-RoomiesScreenshots", "-RoomiesModelDataDir", dir]
        app.launch()
        let options = app.buttons["benchmark-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 20))
        options.tap()
        app.buttons["Value"].tap()
        XCTAssertTrue(app.staticTexts["Representative Workload"].waitForExistence(timeout: 5))
        app.terminate()

        // Relaunch against the same directory: must reopen directly on Value tab!
        app.launch()
        XCTAssertTrue(app.staticTexts["Representative Workload"].waitForExistence(timeout: 20))
        app.terminate()
    }
}
