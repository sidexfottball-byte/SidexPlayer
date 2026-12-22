import XCTest

final class VoiceStudioUITests: XCTestCase {
    private let title = "Проверка голоса"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func byID(_ id: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func waitForHittable(_ element: XCUIElement, in app: XCUIApplication,
                                 scroll: Bool = false) -> Bool {
        let until = Date().addingTimeInterval(10)
        repeat {
            if element.exists && element.isHittable { return true }
            if scroll {
                app.swipeUp()
            } else {
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            }
        } while Date() < until
        return false
    }

    private func screenshot(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func enterStudio(_ app: XCUIApplication) {
        let row = app.staticTexts[title].firstMatch
        XCTAssertTrue(waitForHittable(row, in: app, scroll: true), "Fixture not visible in real library")
        let listRow = app.cells.containing(.staticText, identifier: title).firstMatch
        let target = listRow.exists ? listRow : row
        let menu = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "voice.studio.open", "Обработать запись")).firstMatch
        target.coordinate(withNormalizedOffset: CGVector(dx: 0.36, dy: 0.5)).press(forDuration: 1.8)
        if !menu.waitForExistence(timeout: 4) {
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.57)).press(forDuration: 1.8)
        }
        let visible = menu.waitForExistence(timeout: 6)
        if !visible { print("SIDEX_CONTEXT_HIERARCHY_BEGIN\n" + app.debugDescription + "\nSIDEX_CONTEXT_HIERARCHY_END") }
        XCTAssertTrue(visible && menu.isHittable, "No accessible editor action after holding the library row")
        menu.tap()
        XCTAssertTrue(app.navigationBars["Обработка записи"].waitForExistence(timeout: 10),
                      "Editor did not open")
    }

    private func ready() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-appTheme", "dark", "-tab", "0", "-voiceStudioQA"]
        app.launch(); enterStudio(app)
        let preset = byID("voice.studio.preset.Битбокс", in: app)
        XCTAssertTrue(waitForHittable(preset, in: app, scroll: true)); XCTAssertTrue(preset.label.contains("Ритм")); preset.tap()
        return app
    }

    private func waitForSound(_ app: XCUIApplication) {
        let peak = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Пик звучания")).firstMatch
        XCTAssertTrue(peak.waitForExistence(timeout: 12), "No active playback clock / output peak")
    }

    func test01WetPlaybackFromZero() {
        let app = ready(); defer { app.terminate() }
        screenshot("01-voice-studio-overview", app)
        byID("voice.studio.preview", in: app).tap()
        waitForSound(app)
    }

    func test02DryToWet() {
        let app = ready(); defer { app.terminate() }
        app.buttons["Оригинал"].tap()
        byID("voice.studio.preview", in: app).tap()
        waitForSound(app)
        app.buttons["С эффектами"].tap()
        waitForSound(app)
    }

    func test03SaveAndReopen() {
        let app = ready()
        let header = app.buttons["voice.studio.advanced"].firstMatch
        XCTAssertTrue(header.waitForExistence(timeout: 6))
        let attack = app.sliders["voice.studio.slider.attack"].firstMatch
        XCTAssertFalse(attack.exists, "Extra controls should be collapsed by default")
        let scroll = app.scrollViews.firstMatch
        func reveal(_ element: XCUIElement) -> Bool {
            for _ in 0..<7 {
                let box = app.frame
                let pos = element.exists ? element.frame.midY : box.maxY
                if element.exists && element.isHittable && pos > 115 && pos < box.maxY-146 { return true }
                let up = pos > box.maxY*0.52
                let origin = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: up ? 0.69 : 0.31))
                let dest = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: up ? 0.38 : 0.61))
                origin.press(forDuration: 0.08, thenDragTo: dest, withVelocity: .slow, thenHoldForDuration: 0.15)
            }
            return false
        }
        XCTAssertTrue(reveal(header), "Advanced section not reachable from presets")
        header.tap()
        let exposed = expectation(for: NSPredicate(format:"value == %@", "Развернуто"), evaluatedWith:header, handler:nil)
        wait(for:[exposed], timeout:6)
        if !attack.exists { print("AFTER DISCLOSURE\n" + app.debugDescription) }
        XCTAssertTrue(attack.waitForExistence(timeout: 4))
        for name in ["attack", "multiband", "saturation", "formant"] {
            let item = app.sliders["voice.studio.slider." + name].firstMatch
            XCTAssertTrue(reveal(item), "Cannot reach " + name)
            let before = String(describing: item.value)
            item.adjust(toNormalizedSliderPosition: 0.32)
            XCTAssertNotEqual(before, String(describing: item.value), name + " did not move")
        }
        screenshot("04-voice-studio-advanced", app)
        let save = byID("voice.studio.saveCopy", in: app)
        XCTAssertTrue(waitForHittable(save, in: app)); save.tap()
        let copy = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", title, title)).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 45), "No saved copy")
        XCTAssertTrue(app.staticTexts[title].exists)
        screenshot("03-voice-studio-saved-copy", app)
        app.terminate(); app.launch()
        XCTAssertTrue(copy.waitForExistence(timeout: 10)); XCTAssertTrue(app.staticTexts[title].exists)
        app.terminate()
    }
}
