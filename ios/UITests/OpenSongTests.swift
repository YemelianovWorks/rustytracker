import XCTest

/// Drives the real file picker. `scripts/ios.sh test <song>` puts the song into
/// the app's folder first.
final class OpenSongTests: XCTestCase {
    @MainActor
    func testOpensASongFromFilesAndPlaysIt() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["Open song"].firstMatch.tap()

        // The picker opens on the last folder used, or on Recents.
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'ui-test-song'")).firstMatch
        if !file.waitForExistence(timeout: 3) {
            // On iPhone the folders are behind a tab.
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap() }
            let device = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'On My iP'")).firstMatch
            if !device.waitForExistence(timeout: 20) { attach("picker") }
            XCTAssertTrue(device.exists, "no device folder in the picker")
            device.tap()
            let folder = app.cells.matching(NSPredicate(format: "label BEGINSWITH 'RustyTracker'")).firstMatch
            if folder.waitForExistence(timeout: 10) { folder.tap() }
        }
        guard file.waitForExistence(timeout: 10) else {
            attach("picker")
            print(app.debugDescription)
            return XCTFail("ui-test-song is not in the app's folder")
        }
        file.tap()

        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20), "the song did not start")
        let row = app.staticTexts["row"]
        let moved = expectation(for: NSPredicate(format: "label != %@", row.label), evaluatedWith: row)
        wait(for: [moved], timeout: 10)
        XCTAssertNotEqual(app.otherElements["pattern"].value as? String ?? "", "", "the pattern is empty")
        attach("playing")

        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "Pause did nothing")
        app.buttons["Stop"].tap()
        XCTAssertTrue(row.wait(for: \.label, toEqual: "Row 0", timeout: 10), "Stop did not go back to the start")
        attach("stopped")

        // Edit: scroll, pick a cell, enter a note, undo it and enter it again.
        let pattern = app.otherElements["pattern"]
        pattern.swipeUp(velocity: .slow)
        XCTAssertNotEqual(row.label, "Row 0", "dragging did not scroll the pattern")
        pattern.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.6)).tap()
        let picked = row.label
        app.buttons["C-4"].tap()
        XCTAssertNotEqual(row.label, picked, "entering a note did not move on")
        app.buttons["Undo"].tap()
        XCTAssertFalse(app.buttons["Undo"].isEnabled)
        app.buttons["Redo"].tap()
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"))
        attach("edited")

        // Give the cell below a volume and an effect.
        app.buttons["Volume"].tap()
        app.sliders["Volume"].adjust(toNormalizedSliderPosition: 0.5)
        let volume = /C[1-3][0-9A-F]/ // the slider is not placed exactly
        XCTAssertNotNil((pattern.value as? String ?? "").firstMatch(of: volume), "the volume was not set")
        attach("volume")
        app.buttons["Effect"].tap()
        app.buttons["effect"].tap()
        app.buttons["A Volume slide"].firstMatch.tap()
        app.buttons["digit-0"].tap()
        app.buttons["digit-4"].tap()
        attach("effect")
        let cells = pattern.value as? String ?? ""
        XCTAssertNotNil(cells.firstMatch(of: /C[1-3][0-9A-F] A04/), cells)

        // iOS closes the app: the change is still there, and the song waits.
        sleep(2)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["details"].waitForExistence(timeout: 20), "the changed song did not come back")
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"))
        XCTAssertTrue(app.buttons["Play"].exists)
        attach("restored")

        app.buttons["Save as XM"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Move', 'Save', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "no save dialog")
        attach("saving")
        let details = app.staticTexts["details"]
        save.tap()
        // The system asks before replacing the file, from a process of its own.
        let hosts = [app] + ["com.apple.DocumentManagerUICore.Service", "com.apple.springboard"].map(XCUIApplication.init(bundleIdentifier:))
        let replace = hosts.map { $0.buttons["Replace"].firstMatch }
        var asked = false
        for _ in 0..<15 {
            // A tap is lost while the question is still sliding in, so repeat it.
            if let button = replace.first(where: { $0.exists && $0.isHittable }) {
                asked = true
                button.tap()
            } else if asked {
                break
            }
            sleep(1)
        }
        let saved = expectation(for: NSPredicate(format: "NOT label CONTAINS 'Edited'"), evaluatedWith: details)
        wait(for: [saved], timeout: 20)
        attach("saved")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
