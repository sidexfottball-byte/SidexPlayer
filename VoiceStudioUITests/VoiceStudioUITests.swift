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
        row.press(forDuration: 1.0)
        // iOS may expose SwiftUI's native context menu as MenuItem rather than Button.
        let menu = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "voice.studio.open", "Обработать запись")).firstMatch
        let visible = menu.waitForExistence(timeout: 15)
        print("SIDEX_CONTEXT_HIERARCHY_BEGIN\n" + app.debugDescription + "\nSIDEX_CONTEXT_HIERARCHY_END")
        screenshot("00-context-menu", app)
        XCTAssertTrue(visible && menu.isHittable, "No accessible editor action after long press")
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
        let bass = app.sliders["voice.studio.slider.bass"].firstMatch
        XCTAssertTrue(waitForHittable(bass, in: app, scroll: true))
        let initialValue = String(describing: bass.value)
        bass.adjust(toNormalizedSliderPosition: 0.94)
        XCTAssertNotEqual(initialValue, String(describing: bass.value))
        screenshot("02-voice-studio-effects", app)
        let header = byID("voice.studio.advanced", in: app)
        XCTAssertTrue(waitForHittable(header, in: app, scroll: true))
        let attack = app.sliders["voice.studio.slider.attack"].firstMatch
        XCTAssertFalse(attack.exists, "Extra controls should be collapsed by default")
        header.tap()
        for name in ["attack", "multiband", "saturation", "formant"] {
            let item = app.sliders["voice.studio.slider." + name].firstMatch
            XCTAssertTrue(waitForHittable(item, in: app, scroll: true), "Cannot reach " + name)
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
