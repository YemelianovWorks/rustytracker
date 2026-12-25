import XCTest

/// Drives the real file picker. `scripts/ios.sh test <song>` puts the song into
/// the app's folder first.
final class OpenSongTests: XCTestCase {
    @MainActor
    func testOpensASongFromFilesAndPlaysIt() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Open song"].firstMatch.tap()

        // The picker opens on the last folder used, or on Recents.
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'ui-test-song'")).firstMatch
        if !file.waitForExistence(timeout: 3) {
            let device = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'On My iP'")).firstMatch
            XCTAssertTrue(device.waitForExistence(timeout: 20), "no device folder in the picker")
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
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
