import XCTest

/// Drives the real file picker. `scripts/ios.sh test <song>` puts the song into
/// the app's folder first; without it there is nothing to pick.
final class OpenSongTests: XCTestCase {
    @MainActor
    func testOpensASongFromFilesAndPlaysIt() throws {
        let app = XCUIApplication()
        app.launch()
        app.buttons["Open song"].firstMatch.tap()

        let file = app.cells.matching(NSPredicate(format: "label CONTAINS 'ui-test-song'")).firstMatch
        if !file.waitForExistence(timeout: 10) {
            attach("picker")
            throw XCTSkip("ui-test-song is not in the folder the picker shows")
        }
        file.tap()

        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        let row = app.staticTexts["row"]
        let moved = expectation(for: NSPredicate(format: "label != %@", row.label), evaluatedWith: row)
        wait(for: [moved], timeout: 10)
        attach("playing")

        app.buttons["Pause"].tap()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 5))
        app.buttons["Stop"].tap()
        XCTAssertTrue(row.wait(for: \.label, toEqual: "Row 0", timeout: 5))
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
