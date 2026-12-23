import XCTest

final class FlowUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 900
    }

    func testFullFlow() {
        launch()
        tap("home.job")
        tap("job.menu")
        tap("job.compare")
        dragComparison()
        tap("job.camera")
        tap("camera.stage.after")
        tap("camera.shutter")
        XCTAssertTrue(element("job.report").waitForExistence(timeout: 15))
        let pending = button("job.checkCapture", index: 3)
        reveal(pending)
        pending.tap()
        tap("camera.shutter")
        let evidence = button("job.checkPhoto", index: 3)
        reveal(evidence)
        XCTAssertTrue(evidence.exists)
        tap("job.report", directionUp: true)
        XCTAssertTrue(element("report.screen").waitForExistence(timeout: 15))
        waitForReport()
        tap("report.excel")
        XCTAssertTrue(button("paywall.close").waitForExistence(timeout: 10))
        shot("paid-01-paywall")
    }

    func testHomeStates() {
        let states: [(String, String)] = [
            ("first", "home.first"), ("before", "home.takeAfter"),
            ("compare", "home.report"), ("no-gps", "home.locationSettings"),
            ("new-site", "camera.quickNew"), ("archived", "home.new")
        ]
        for (index, state) in states.enumerated() {
            launch(state: state.0)
            if state.0 == "before" { tap("home.job") }
            XCTAssertTrue(button(state.1).waitForExistence(timeout: 15))
            shot(String(format: "paid-%02d-state-%@", index + 1, state.0))
        }
    }

    func testSiteBoardCapture() {
        app.terminate()
        app.launchArguments = ["-seed", "-pro", "-kokuban", "-state-compare", "-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"]
        app.launchEnvironment["TZ"] = zones["ja"]
        app.launch()
        tap("home.job")
        let pending = button("job.checkCapture", index: 3)
        reveal(pending)
        pending.tap()
        tap("camera.shutter")
        let evidence = button("job.checkPhoto", index: 3)
        reveal(evidence)
        evidence.tap()
        sleep(2)
        shot("paid-07-kokuban-ja")
    }

    func testFourthSiteOpensPaywall() {
        launch(state: "limit")
        tap("home.camera")
        tap("camera.quickNew")
        XCTAssertTrue(button("paywall.close").waitForExistence(timeout: 15))
    }

    func testDeniedLocationCaptureGoesToUnassigned() {
        launch(state: "no-gps")
        tap("home.camera")
        tap("camera.shutter")
        tap("home.unassigned")
        XCTAssertTrue(button("job.photo").waitForExistence(timeout: 15))
    }

    func testStoreScreens() {
        for language in ["en", "zh-Hans", "zh-Hant", "ja", "de"] {
            launch(state: "store", language: language, extra: language == "ja" ? ["-kokuban"] : [])
            tap("home.walls")
            XCTAssertTrue(button("wall.pin.1").waitForExistence(timeout: 15))
            XCTAssertTrue(button("wall.pin.4").exists)
            shot("store-\(language)-01-walls")
            app.navigationBars.buttons.firstMatch.tap()
            tap("home.settings")
            tap("settings.import")
            XCTAssertTrue(element("merge.added").waitForExistence(timeout: 15))
            XCTAssertEqual(element("merge.added").value as? String, "1")
            XCTAssertEqual(element("merge.duplicates").value as? String, "1")
            XCTAssertEqual(element("merge.completed").value as? String, "1")
            XCTAssertEqual(element("merge.photoTotal").value as? String, "7")
            XCTAssertTrue(element("merge.check").exists)
            shot("store-\(language)-02-merge")
            tap("merge.close")
            tap("settings.import")
            XCTAssertTrue(element("merge.added").waitForExistence(timeout: 15))
            XCTAssertEqual(element("merge.added").value as? String, "0")
            XCTAssertEqual(element("merge.duplicates").value as? String, "2")
            XCTAssertEqual(element("merge.completed").value as? String, "0")
            XCTAssertEqual(element("merge.photoTotal").value as? String, "7")
            tap("merge.close")
            app.navigationBars.buttons.firstMatch.tap()
            tap("home.job")
            XCTAssertTrue(button("job.walls").waitForExistence(timeout: 15))
            shot("store-\(language)-03-site")
            tap("job.report")
            XCTAssertTrue(element("report.screen").waitForExistence(timeout: 15))
            waitForReport()
            shot("store-\(language)-04-report")
            tap("report.excel")
            XCTAssertTrue(button("paywall.close").waitForExistence(timeout: 10))
            shot("store-\(language)-05-pro")
        }
    }

    func testReviewDemo() {
        launch(state: "review")
        XCTAssertTrue(button("home.first").waitForExistence(timeout: 15))
        demoPause()

        tap("home.first")
        fill("job.editTitle", "Oak Street Remodel")
        tap("job.editSave")
        XCTAssertTrue(button("wall.newRoom").waitForExistence(timeout: 15))
        demoPause()

        tap("wall.newRoom")
        fill("wall.roomName", "Kitchen")
        for side in ["a", "b", "c", "d"] {
            fill("wall.width." + side, ["a", "c"].contains(side) ? "420" : "330")
            fill("wall.height." + side, "260")
        }
        tap("wall.roomSave")
        let wall = element("wall.diagram.a")
        XCTAssertTrue(wall.waitForExistence(timeout: 15))
        demoPause()

        wall.coordinate(withNormalizedOffset: CGVector(dx: 0.54, dy: 0.52)).tap()
        XCTAssertTrue(button("wall.shutter").waitForExistence(timeout: 15))
        demoPause()
        tap("wall.shutter")
        XCTAssertTrue(button("wall.pin.1").waitForExistence(timeout: 15))
        demoPause()

        tap("wall.pin.1")
        fill("wall.x", "208", replacing: true)
        fill("wall.y", "124", replacing: true)
        tap("wall.pinSave")
        XCTAssertTrue(app.staticTexts["Measured on site"].exists)
        demoPause()
        tap("wall.pinClose")

        tap("wall.export")
        XCTAssertTrue(element("report.pdf").waitForExistence(timeout: 15))
        XCTAssertTrue(button("wall.pdfShare").waitForExistence(timeout: 15))
        demoPause()
        tap("wall.pdfShare")
        demoPause()
    }

    private func fill(_ id: String, _ text: String, replacing: Bool = false) {
        let field = app.textFields[id]
        reveal(field)
        if replacing { field.doubleTap() } else { field.tap() }
        field.typeText(text)
    }

    private func demoPause() { Thread.sleep(forTimeInterval: 2) }

    private let zones = ["en": "America/Chicago", "zh-Hans": "Asia/Shanghai", "zh-Hant": "Asia/Taipei", "ja": "Asia/Tokyo", "de": "Europe/Berlin"]

    private func launch(state: String = "compare", language: String = "en", extra: [String] = []) {
        app.terminate()
        let locale = ["en": "en_US", "zh-Hans": "zh_CN", "zh-Hant": "zh_TW", "ja": "ja_JP", "de": "de_DE"][language] ?? "en_US"
        app.launchArguments = ["-seed", "-state-" + state, "-AppleLanguages", "(\(language))", "-AppleLocale", locale] + extra
        app.launchEnvironment["TZ"] = zones[language]
        app.launch()
    }

    private func dragComparison() {
        let slider = element("home.compare")
        XCTAssertTrue(slider.waitForExistence(timeout: 12))
        let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
        start.press(forDuration: 0.06, thenDragTo: end)
        let value = slider.value as? String
        XCTAssertNotNil(value)
        XCTAssertNotEqual(value, "50%")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func button(_ id: String, index: Int = 0) -> XCUIElement {
        let matches = app.buttons.matching(identifier: id)
        return index == 0 ? matches.firstMatch : matches.element(boundBy: index)
    }

    private func reveal(_ target: XCUIElement, directionUp: Bool = false) {
        _ = target.waitForExistence(timeout: 4)
        for _ in 0..<7 {
            if target.exists && target.isHittable { return }
            if directionUp { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(target.isHittable)
    }

    private func tap(_ id: String, directionUp: Bool = false) {
        let target = button(id)
        reveal(target, directionUp: directionUp)
        target.tap()
    }

    private func waitForReport() {
        let share = button("report.share")
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: share)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 15), .completed)
    }

    private func shot(_ name: String) {
        let capture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        capture.name = name
        capture.lifetime = .keepAlways
        add(capture)
    }
}
