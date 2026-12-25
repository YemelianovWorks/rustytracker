import XCTest

/// Drives the real file picker. `scripts/ios.sh test <song>` puts the song into
/// the app's folder first.
final class OpenSongTests: XCTestCase {
    @MainActor
    func testOpensASongFromFilesAndPlaysIt() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["Songs"].firstMatch.tap()
        app.buttons["Open from Files"].tap()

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
        answer(replace)
        let saved = expectation(for: NSPredicate(format: "NOT label CONTAINS 'Edited'"), evaluatedWith: details)
        wait(for: [saved], timeout: 20)
        attach("saved")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// Also opens a song that comes with the app, and gives up changes.
    @MainActor
    func testStartsANewSong() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["New song"].tap()
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        app.buttons["C-4"].tap()
        app.buttons["Change positions"].tap()
        app.buttons["Add copy of pattern"].tap()
        XCTAssertTrue(app.staticTexts["position"].wait(for: \.label, toEqual: "Position 2 of 2", timeout: 10))
        XCTAssertTrue((app.otherElements["pattern"].value as? String ?? "").hasPrefix("C-4 01"))
        app.buttons["Song settings"].tap()
        let title = app.textFields["Title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        attach("settings")
        app.buttons["Done"].tap()
        attach("new")

        app.buttons["Songs"].firstMatch.tap()
        attach("songs")
        app.buttons["October Chip"].tap()
        answer([app.buttons["Discard and open"]])
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20), "the song did not start")
        app.buttons["Stop"].tap()
        attach("included")
        XCTAssertFalse(app.alerts.firstMatch.exists)
    }

    /// Taps whichever button turns up until it is gone, because a tap is lost
    /// while a question is still sliding in.
    @MainActor
    private func answer(_ buttons: [XCUIElement]) {
        var asked = false
        for _ in 0..<15 {
            if let button = buttons.first(where: { $0.exists && $0.isHittable }) {
                asked = true
                button.tap()
            } else if asked {
                break
            }
            sleep(1)
        }
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
