import XCTest

final class VoiceStudioUITests: XCTestCase {
    private let title = "Тестовый битбокс"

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

    func testLibraryLongPressPreviewAndSaveCopy() {
        let app = XCUIApplication()
        app.launchArguments = ["-appTheme", "dark", "-tab", "0"]
        app.launch()
        enterStudio(app)

        let preset = byID("voice.studio.preset.Битбокс", in: app)
        XCTAssertTrue(waitForHittable(preset, in: app, scroll: true))
        preset.tap()

        let original = app.buttons["Оригинал"].firstMatch
        let processed = app.buttons["С эффектами"].firstMatch
        XCTAssertTrue(original.exists && processed.exists, "Missing A/B preview modes")
        let preview = byID("voice.studio.preview", in: app)
        XCTAssertTrue(waitForHittable(preview, in: app))
        let playing = NSPredicate(format: "label CONTAINS %@", "Пауза")
        original.tap()
        XCTAssertTrue(original.isSelected, "Original A/B mode was not selected")
        preview.tap()
        let dryPlaying = expectation(for: playing, evaluatedWith: preview, handler: nil)
        wait(for: [dryPlaying], timeout: 15)
        preview.tap()
        processed.tap()
        XCTAssertTrue(processed.isSelected, "Processed A/B mode was not selected")
        preview.tap()
        let reachedPlaying = expectation(for: playing, evaluatedWith: preview, handler: nil)
        wait(for: [reachedPlaying], timeout: 15)
        preview.tap()
        screenshot("01-voice-studio-overview", app)

        let bass = app.sliders["voice.studio.slider.bass"].firstMatch
        XCTAssertTrue(waitForHittable(bass, in: app, scroll: true), "Bass slider is not accessible")
        let initialValue = String(describing: bass.value)
        bass.adjust(toNormalizedSliderPosition: 0.94)
        XCTAssertNotEqual(initialValue, String(describing: bass.value), "Bass slider did not change")
        screenshot("02-voice-studio-effects", app)

        let save = byID("voice.studio.saveCopy", in: app)
        XCTAssertTrue(waitForHittable(save, in: app, scroll: true), "Save-copy action missing")
        save.tap()

        // The script separately checks the original hash and decoded persisted file.
        let closed = expectation(for: NSPredicate(format: "exists == false"),
                                 evaluatedWith: byID("voice.studio.preview", in: app), handler: nil)
        wait(for: [closed], timeout: 45)
        let copy = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@ AND label != %@", title, title)).firstMatch
        XCTAssertTrue(waitForHittable(copy, in: app, scroll: true), "No processed recording appeared")
        XCTAssertTrue(app.staticTexts[title].exists, "Original no longer appears in library")
        screenshot("03-voice-studio-saved-copy", app)
        app.terminate()
        app.launch()
        XCTAssertTrue(waitForHittable(copy, in: app, scroll: true), "Copy did not persist across app restart")
        XCTAssertTrue(app.staticTexts[title].exists, "Original missing after app restart")
        app.terminate()
    }
}
