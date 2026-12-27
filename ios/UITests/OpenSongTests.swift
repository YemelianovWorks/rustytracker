import XCTest

/// Drives the real file picker. `scripts/ios.sh test <song>` puts the song into
/// the app's folder first.
final class OpenSongTests: XCTestCase {
    /// Faders are the app's own, which XCTest cannot adjust: the cap goes where it is touched.
    @MainActor
    private func slide(_ fader: XCUIElement, to place: CGFloat) {
        fader.coordinate(withNormalizedOffset: CGVector(dx: place, dy: 0.5)).tap()
    }

    /// A test that failed may leave the device on its side.
    override func setUp() async throws {
        continueAfterFailure = false
        await MainActor.run { XCUIDevice.shared.orientation = .portrait }
    }

    @MainActor
    func testOpensASongFromFilesAndPlaysIt() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["Songs"].firstMatch.tap()
        app.buttons["Open from Files"].tap()

        pickFile("ui-test-song", in: app)
        answer([app.buttons["Discard and open"]], patience: 3)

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
        for _ in 0..<2 { app.buttons["Right"].tap() }
        slide(app.sliders["Volume"], to: 0.5)
        let volume = /C[1-3][0-9A-F]/ // the slider is not placed exactly
        XCTAssertNotNil((pattern.value as? String ?? "").firstMatch(of: volume), "the volume was not set")
        attach("volume")
        app.buttons["Right"].tap()
        app.buttons["effect"].tap()
        app.descendants(matching: .any)["menu"].buttons["A Volume slide"].tap()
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

        app.buttons["Save or export"].tap()
        app.buttons["Save as XM"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Move', 'Save', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "no save dialog")
        attach("saving")
        let details = app.staticTexts["details"]
        save.tap()
        answerReplace(app)
        let saved = expectation(for: NSPredicate(format: "NOT label CONTAINS 'Edited'"), evaluatedWith: details)
        wait(for: [saved], timeout: 20)
        attach("saved")
        XCTAssertFalse(question(app).exists)
    }

    /// Also opens a song that comes with the app, and gives up changes.
    @MainActor
    func testStartsANewSong() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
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
        sleep(1)
        attach("songs")
        app.buttons["October Chip"].tap()
        answer([app.buttons["Discard and open"]])
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20), "the song did not start")
        sleep(1)
        attach("scopes")
        app.buttons["Scope 1"].tap()
        XCTAssertEqual(app.buttons["Channel 1"].value as? String, "Muted")
        app.buttons["Stop"].tap()
        attach("included")
        XCTAssertFalse(question(app).exists)
    }

    /// Changes the pattern's length and the number of channels, and repeats the pattern.
    @MainActor
    func testResizesAndRepeatsAPattern() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        let positions = app.buttons["Change positions"]
        positions.tap()
        app.buttons["Pattern length: 64"].tap()
        attach("length-menu")
        app.buttons["16 rows"].tap()
        positions.tap()
        app.buttons["Pattern length: 16"].tap()
        app.buttons["Other…"].tap()
        let field = question(app).textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 2) + "4")
        attach("length-other")
        question(app).buttons["Change"].tap()

        app.buttons["Block"].tap()
        app.buttons["Channels"].tap()
        app.buttons["Add channel after 1"].tap()
        let details = app.staticTexts["details"]
        XCTAssertTrue(details.wait(for: \.label, toEqual: "XM, 9 channels, Edited", timeout: 5), details.label)
        app.buttons["Channel 2"].press(forDuration: 1)
        app.buttons["Delete channel 2"].tap()
        XCTAssertTrue(details.wait(for: \.label, toEqual: "XM, 8 channels, Edited", timeout: 5), details.label)

        app.buttons["Repeat"].tap()
        app.buttons["Repeat this pattern"].tap()
        XCTAssertEqual(app.buttons["Repeat"].value as? String, "Repeat this pattern")
        app.buttons["Play"].tap()
        // Four rows last half a second.
        sleep(3)
        XCTAssertTrue(app.buttons["Pause"].exists, "the pattern did not repeat")
        attach("repeating")
        app.buttons["Stop"].tap()
        XCTAssertFalse(question(app).exists)
    }

    /// Saves a MOD after a warning, and makes a WAV.
    @MainActor
    func testExports() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        app.buttons["C-4"].tap()

        app.buttons["Save or export"].tap()
        attach("save-menu")
        app.buttons["Export as WAV"].tap()
        XCTAssertTrue(app.buttons["Share or save"].waitForExistence(timeout: 30), "no file")
        XCTAssertTrue(app.staticTexts["export details"].label.hasPrefix("0:0"), app.staticTexts["export details"].label)
        attach("wav")
        app.buttons["Close"].tap()

        app.buttons["Save or export"].tap()
        app.buttons["Save as MOD"].tap()
        let warning = question(app)
        XCTAssertTrue(warning.waitForExistence(timeout: 10), "no warning")
        attach("mod-losses")
        warning.buttons["Save anyway"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Move', 'Save', 'Export'}")).firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20), "no save dialog")
        sleep(2)
        attach("mod-saving")
        save.tap()
        answerReplace(app)
        XCTAssertTrue(save.waitForNonExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"), "a lossy MOD is not the song")
        XCTAssertFalse(question(app).exists)
    }

    /// Changes notes over a pattern and the song, and cleans the song up.
    @MainActor
    func testUsesSongTools() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        app.buttons["C-4"].tap()
        let pattern = app.otherElements["pattern"]
        func choose(_ tool: String) {
            app.buttons["Block"].tap()
            app.buttons["Tools"].tap()
            app.buttons[tool].tap()
            XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5))
        }
        choose("Transpose…")
        attach("song-transpose")
        app.buttons["Song"].tap()
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.buttons["Apply"].waitForNonExistence(timeout: 5))
        app.buttons["Up"].tap()
        XCTAssertTrue((pattern.value as? String ?? "").hasPrefix("C-5 01"), "\(pattern.value ?? "")")

        choose("Change instrument…")
        attach("song-instrument")
        app.buttons["Apply"].tap()
        XCTAssertTrue(app.buttons["Apply"].waitForNonExistence(timeout: 5))
        XCTAssertTrue((pattern.value as? String ?? "").hasPrefix("C-5 02"), "\(pattern.value ?? "")")

        choose("Fade volume…")
        attach("song-fade")
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["Apply"].waitForNonExistence(timeout: 5))

        app.buttons["Change positions"].tap()
        app.buttons["Pattern length: 64"].tap()
        app.buttons["Twice as long, spread out"].tap()
        app.buttons["Change positions"].tap()
        XCTAssertTrue(app.buttons["Pattern length: 128"].waitForExistence(timeout: 5))
        app.buttons["Pattern length: 128"].tap()
        app.buttons["Half as long, every other row"].tap()

        app.buttons["Channel 1"].press(forDuration: 1)
        app.buttons["Move channel 1 right"].tap()

        app.buttons["Song settings"].tap()
        app.buttons["Clean up"].tap()
        let clean = app.buttons["Clean up"].firstMatch
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5))
        attach("song-clean")
        app.swipeUp()
        app.collectionViews.buttons["Clean up"].firstMatch.tap()
        XCTAssertTrue(clean.exists)
        attach("song-cleaned")
        XCTAssertFalse(question(app).exists)
    }

    /// Copies, resamples and filters a sample, and makes one from a wave.
    @MainActor
    func testUsesSampleTools() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        app.buttons["Edit instrument"].tap()
        let caption = app.staticTexts["sample"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10))
        let change = app.buttons["Change sample"]
        func expect(_ frames: Int) {
            let found = expectation(for: NSPredicate(format: "label BEGINSWITH %@", "\(frames) frames"), evaluatedWith: caption)
            wait(for: [found], timeout: 10)
        }
        change.tap()
        attach("tools-menu")
        app.buttons["Copy"].tap()
        change.tap()
        app.buttons["Paste"].tap()
        expect(128)
        change.tap()
        app.buttons["Resample…"].tap()
        XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5))
        attach("tools-resample")
        app.buttons["Apply"].tap()
        expect(64)
        change.tap()
        app.buttons["Effects"].tap()
        attach("tools-effects")
        app.buttons["Equalizer…"].tap()
        XCTAssertTrue(app.buttons["Apply"].waitForExistence(timeout: 5))
        app.buttons["Less Low"].tap()
        attach("tools-equalizer")
        app.buttons["Apply"].tap()

        app.buttons["Samples"].tap()
        app.buttons["Add a sample"].tap()
        XCTAssertTrue(caption.label.hasPrefix("No sample"), caption.label)
        change.tap()
        app.buttons["Make a wave…"].tap()
        XCTAssertTrue(app.buttons["Make"].waitForExistence(timeout: 5))
        app.buttons["Square"].tap()
        attach("tools-wave")
        app.buttons["Make"].tap()
        expect(64)
        attach("tools-made")
        XCTAssertFalse(question(app).exists)
    }

    /// Loads a second sample from Files and splits the keys between the two.
    @MainActor
    func testGivesKeysToSamples() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        app.buttons["Edit instrument"].tap()
        let caption = app.staticTexts["sample"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10))
        app.buttons["Samples"].tap()
        app.buttons["Add a sample"].tap()
        XCTAssertTrue(caption.wait(for: \.label, toEqual: "No sample yet. Load a sound or record one.", timeout: 5), caption.label)
        app.buttons["Load a sound"].tap()
        pickFile("ui-test-sound", in: app)
        XCTAssertTrue(caption.wait(for: \.label, toEqual: "2000 frames ui-test-sound", timeout: 15), caption.label)
        app.buttons["Keys"].tap()
        let keys = app.otherElements["Keys"]
        XCTAssertTrue(keys.waitForExistence(timeout: 10))
        XCTAssertEqual(keys.value as? String, "Sample 1 from C-0 to B-7")

        app.buttons["Sample 2"].tap()
        func drag(_ from: CGVector, _ to: CGVector) {
            keys.coordinate(withNormalizedOffset: from).press(forDuration: 0.1, thenDragTo: keys.coordinate(withNormalizedOffset: to))
        }
        // From the number of octave 4 to that of octave 7.
        drag(CGVector(dx: 0.02, dy: 0.44), CGVector(dx: 0.02, dy: 0.06))
        XCTAssertEqual(keys.value as? String, "Sample 1 from C-0 to B-3, sample 2 from C-4 to B-7")
        app.buttons["Sample 1"].tap()
        keys.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.06)).tap()
        XCTAssertEqual(keys.value as? String, "Sample 1 from C-0 to B-3, sample 2 from C-4 to A#7, sample 1 from B-7 to B-7")
        app.buttons["Sample 2"].tap()
        attach("keys")
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        sleep(2)
        XCTAssertTrue(app.buttons["All keys to this sample"].isHittable)
        XCTAssertTrue(app.buttons["Change instruments"].isHittable)
        attach("keys-landscape")

        // The page of the sample opens the one picked here.
        app.buttons["Sample"].tap()
        app.buttons["Samples"].tap()
        app.buttons["Remove this sample"].tap()
        app.buttons["Keys"].tap()
        XCTAssertEqual(keys.value as? String, "Sample 1 from C-0 to B-7")
        XCTAssertFalse(app.buttons["Sample 2"].exists)
        XCTAssertFalse(question(app).exists)
    }

    /// Turns the phone and works with blocks, channels and a playing song.
    @MainActor
    func testWorksInLandscape() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        XCUIDevice.shared.orientation = .landscapeLeft
        defer { XCUIDevice.shared.orientation = .portrait }
        app.launch()
        startNewSong(app)
        attach("landscape-opening")
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        attach("landscape-start")
        let pattern = app.otherElements["pattern"]
        func cells() -> String { pattern.value as? String ?? "" }
        for control in ["Undo", "Erase", "Block", "Channel 1", "C-4", "Play", "Position 1, pattern 0"] {
            XCTAssertTrue(app.buttons[control].isHittable, control)
        }

        app.buttons["C-4"].tap()
        app.buttons["E-4"].tap()
        app.buttons["Up"].tap()
        XCTAssertTrue(cells().hasPrefix("E-4"), cells())
        app.buttons["Block"].tap()
        app.buttons["Mark channel"].tap()
        attach("landscape-block")
        app.buttons["Block"].tap()
        app.buttons["Copy"].tap()
        for _ in 0..<4 { app.buttons["Right"].tap() }
        app.buttons["Up"].tap()
        app.buttons["Block"].tap()
        app.buttons["Paste"].tap()
        XCTAssertTrue(cells().dropFirst(16).hasPrefix("C-4"), cells())

        app.buttons["Channel 1"].tap()
        XCTAssertEqual(app.buttons["Channel 1"].value as? String, "Muted")
        app.buttons["Play"].tap()
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 10))
        app.buttons["G-4"].tap()
        app.buttons["Pause"].tap()
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"))
        attach("landscape")
        app.buttons["Hide keyboard"].tap()
        attach("landscape-pattern")
        XCTAssertFalse(question(app).exists)
    }

    /// Draws the notes as tubes instead of figures, and edits among them.
    @MainActor
    func testDrawsTheNotes() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["Songs"].firstMatch.tap()
        app.buttons["Open from Files"].tap()
        pickFile("ui-test-song", in: app)
        answer([app.buttons["Discard and open"]], patience: 3)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 20), "the song did not start")
        let key = app.buttons["Draw the notes"]
        if key.value as? String == "On" { key.tap() }
        let width = app.buttons["Channel 2"].frame.width
        key.tap()
        XCTAssertEqual(key.value as? String, "On")
        XCTAssertLessThan(app.buttons["Channel 2"].frame.width, width / 2)
        sleep(2)
        attach("segments-playing")
        app.buttons["Pause"].tap()
        let second = app.buttons["Channel 2"].frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: second.midX, dy: app.otherElements["pattern"].frame.midY)).tap()
        sleep(1)
        XCTAssertGreaterThan(app.buttons["Channel 2"].frame.width, app.buttons["Channel 1"].frame.width, "the cursor is not in the channel touched")
        app.buttons["C-4"].tap()
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"))
        sleep(1)
        attach("segments-edited")
        for look in ["Glass", "Segments"] {
            app.buttons["Song settings"].tap()
            app.buttons["App settings"].tap()
            XCTAssertTrue(app.buttons[look].wait(for: \.isHittable, toEqual: true, timeout: 5))
            app.buttons[look].tap()
            attach("look-\(look)")
            app.buttons["Back"].tap()
            app.buttons["Done"].tap()
            sleep(1)
            attach("notes-\(look)")
        }
        key.tap()
        XCTAssertEqual(key.value as? String, "Off")

        // The disc: a touch below its middle is half the song away.
        app.buttons["Stop"].tap()
        app.buttons["Song disc"].tap()
        let disc = app.descendants(matching: .any)["disc"].firstMatch
        XCTAssertTrue(disc.waitForExistence(timeout: 5))
        sleep(2)
        XCTAssertEqual(disc.value as? String, "Position 1, row 0")
        attach("disc")
        disc.coordinate(withNormalizedOffset: CGVector(dx: 0.72, dy: 0.5)).tap()
        let touched = disc.value as? String
        XCTAssertNotEqual(touched, "Position 1, row 0", "a touch does not go anywhere")
        attach("disc-touched")
        disc.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: disc.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.25)))
        XCTAssertNotEqual(disc.value as? String, touched, "the disc does not turn")
        attach("disc-turned")
        app.buttons["Done"].tap()
        XCTAssertTrue(disc.waitForNonExistence(timeout: 5))
    }

    /// Changes a sample, draws an envelope and adds an instrument. Loading and
    /// recording need the system's file picker and microphone and are left out.
    @MainActor
    func testEditsAnInstrument() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        app.buttons["Edit instrument"].tap()

        let caption = app.staticTexts["sample"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10))
        XCTAssertTrue(caption.label.contains("64 frames"), caption.label)
        attach("instrument")
        let wave = app.otherElements["Waveform"]
        func drag(_ element: XCUIElement, _ from: CGVector, _ to: CGVector) {
            element.coordinate(withNormalizedOffset: from).press(forDuration: 0.1, thenDragTo: element.coordinate(withNormalizedOffset: to))
        }
        drag(wave, CGVector(dx: 0.25, dy: 0.5), CGVector(dx: 0.75, dy: 0.5))
        XCTAssertTrue((wave.value as? String ?? "").hasPrefix("Selected"), "\(wave.value ?? "")")
        attach("instrument-selection")
        app.buttons["Change sample"].tap()
        app.buttons["Keep only this"].tap()
        XCTAssertFalse(caption.label.contains("64 frames"), caption.label)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(caption.wait(for: \.label, toEqual: "64 frames Square lead", timeout: 5), caption.label)
        app.buttons["More Semitones"].tap()

        app.buttons["Volume"].tap()
        let graph = app.otherElements["Envelope"]
        for place in [CGVector(dx: 0.1, dy: 0.1), CGVector(dx: 0.4, dy: 0.5), CGVector(dx: 0.8, dy: 0.9)] {
            graph.coordinate(withNormalizedOffset: place).tap()
        }
        XCTAssertEqual(graph.value as? String, "3 points")
        app.buttons["Sustain"].tap()
        XCTAssertTrue(app.buttons["Sustain"].isSelected)
        // The piano of the pattern screen lies underneath, but not that high.
        for _ in 0..<3 { app.buttons["Octave up"].tap() }
        app.buttons["C-7"].tap()
        attach("instrument-envelope")
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Sustain"].waitForExistence(timeout: 5))
        sleep(1)
        attach("instrument-envelope-landscape")
        app.buttons["Sample"].tap()
        for control in ["Load a sound", "Record", "Loop", "Done", "Octave down"] { XCTAssertTrue(app.buttons[control].isHittable, control) }
        attach("instrument-landscape")
        app.buttons["Vibrato"].tap()
        let curve = app.otherElements["Vibrato"]
        XCTAssertEqual(curve.value as? String, "Off")
        app.buttons["Falling"].tap()
        slide(app.sliders["Depth"], to: 0.6)
        slide(app.sliders["Speed"], to: 0.2)
        let vibrates = expectation(for: NSPredicate(format: "value BEGINSWITH 'Depth'"), evaluatedWith: curve)
        wait(for: [vibrates], timeout: 5)
        XCTAssertTrue(app.buttons["Falling"].isSelected)
        attach("instrument-vibrato-landscape")
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        attach("instrument-vibrato")

        app.buttons["Change instruments"].tap()
        app.buttons["Save as XI file"].tap()
        let save = app.buttons.matching(NSPredicate(format: "label IN {'Move', 'Save', 'Export'}")).firstMatch
        // The system's sheet can stay empty for a while on a busy simulator.
        XCTAssertTrue(save.waitForExistence(timeout: 60))
        sleep(2) // a tap is lost while the buttons still move
        attach("instrument-save")
        save.tap()
        // Another run may have left a file of this name.
        answerReplace(app)
        XCTAssertTrue(app.buttons["Vibrato"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertFalse(question(app).exists)
        app.buttons["Sample"].tap()

        app.buttons["Change instruments"].tap()
        app.buttons["New instrument"].tap()
        XCTAssertTrue(caption.wait(for: \.label, toEqual: "No sample yet. Load a sound or record one.", timeout: 5), caption.label)
        attach("instrument-new")
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["details"].waitForExistence(timeout: 5))
        XCTAssertTrue((app.buttons["Instrument"].value as? String ?? "").hasPrefix("0A"))
        XCTAssertFalse(question(app).exists)
    }

    /// Starts a new song, also when another test left one with changes.
    @MainActor
    private func startNewSong(_ app: XCUIApplication) {
        app.buttons["Songs"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Open from Files"].waitForExistence(timeout: 10))
        sleep(1) // rows still move while the sheet slides in
        app.collectionViews.buttons["New song"].tap()
        answer([app.buttons["Discard and open"]], patience: 3)
    }

    /// Finds a file in the app's folder with the system's file picker.
    @MainActor
    private func pickFile(_ name: String, in app: XCUIApplication) {
        // The picker opens on the last folder used, or on Recents.
        let file = app.cells.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        if !file.waitForExistence(timeout: 10) {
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
            return XCTFail("\(name) is not in the app's folder")
        }
        file.tap()
    }

    /// The system asks before replacing a file, from a process of its own.
    @MainActor
    private func answerReplace(_ app: XCUIApplication) {
        let hosts = [app] + ["com.apple.DocumentManagerUICore.Service", "com.apple.springboard"].map(XCUIApplication.init(bundleIdentifier:))
        answer(hosts.map { $0.buttons["Replace"].firstMatch })
    }

    /// What the app asks or tells.
    @MainActor
    private func question(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["question"].firstMatch }

    /// Goes from the start screen straight to the radio and the online library.
    @MainActor
    func testStartsWithRadioOrLibrary() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        // A song without changes is not kept, so the next launch has none open.
        startNewSong(app)
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["RustyTracker"].waitForExistence(timeout: 10), "a song is still open")
        attach("start")
        app.buttons["Radio"].tap()
        XCTAssertTrue(app.buttons["Chiptune"].waitForExistence(timeout: 5))
        attach("start-radio")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Online library"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Online library"].tap()
        XCTAssertTrue(app.searchFields["Artist or song"].waitForExistence(timeout: 5))
        attach("start-online")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Settings"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["Surround sound"].waitForExistence(timeout: 5))
        attach("start-settings")
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Songs"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(1)
        attach("start-landscape")
        app.buttons["New song"].tap()
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
    }

    /// Goes through the pages of the sheets, with the key and with a swipe.
    @MainActor
    func testPagesGoBack() throws {
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        startNewSong(app)
        XCTAssertTrue(app.staticTexts["title"].waitForExistence(timeout: 10))
        app.buttons["C-4"].tap()
        app.buttons["Songs"].firstMatch.tap()
        app.collectionViews.buttons["Radio"].tap()
        let back = app.buttons["Back"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        attach("page-radio")
        back.tap()
        XCTAssertTrue(app.buttons["New song"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        attach("page-songs")
        app.collectionViews.buttons["Online library"].tap()
        XCTAssertTrue(app.searchFields["Artist or song"].waitForExistence(timeout: 5))
        attach("page-online")
        let start = back.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: 2, dy: 300))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(.init(dx: 300, dy: 0)))
        XCTAssertTrue(back.waitForNonExistence(timeout: 5), "the swipe did not go back")
        app.buttons["New song"].tap()
        XCTAssertTrue(question(app).waitForExistence(timeout: 5), "the changes would be lost")
        attach("question")
        question(app).buttons["Cancel"].tap()
        XCTAssertTrue(question(app).waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["details"].label.contains("Edited"))
    }

    /// Reads "1:05".
    private static func seconds(_ clock: Any?) -> Int {
        ((clock as? String) ?? "").split(separator: ":").reduce(0) { $0 * 60 + (Int($1) ?? 0) }
    }

    /// Turns the radio on, and controls it from outside the app. Uses the
    /// network, so it only runs when RUSTYTRACKER_ONLINE is set.
    @MainActor
    func testPlaysTheRadio() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["RUSTYTRACKER_ONLINE"] != nil, "needs the network")
        let app = XCUIApplication()
        app.launchEnvironment["RUSTYTRACKER_MUTED"] = "1"
        app.launch()
        app.buttons["Songs"].firstMatch.tap()
        app.collectionViews.buttons["Radio"].tap()
        sleep(1)
        attach("radio-stations")
        // Chiptunes are small, so this is about a megabyte.
        app.buttons["Download Chiptune"].tap()
        let fifty = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Download 50 songs'")).firstMatch
        XCTAssertTrue(fifty.waitForExistence(timeout: 60), "no list of songs")
        attach("offline")
        fifty.tap()
        XCTAssertTrue(app.buttons["Stop downloading"].waitForExistence(timeout: 5))
        attach("offline-downloading")
        XCTAssertTrue(app.buttons["Remove downloads"].waitForExistence(timeout: 120), "the songs were not downloaded")
        attach("offline-done")
        app.buttons["Remove downloads"].tap()
        app.buttons["Remove"].tap()
        XCTAssertTrue(app.buttons["Remove downloads"].waitForNonExistence(timeout: 10))
        app.buttons["Back"].tap()
        app.buttons["Chiptune"].tap()
        answer([app.buttons["Discard and open"]], patience: 3)
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 60), "no song was found")
        XCTAssertTrue(app.descendants(matching: .any)["radio"].firstMatch.exists)
        XCTAssertFalse(app.descendants(matching: .any)["position"].firstMatch.exists, "the radio looks like the editor")
        sleep(2)
        attach("radio")
        let wheel = app.descendants(matching: .any)["Cue wheel"].firstMatch
        let turned = wheel.value as? String
        // Around the right side, half a turn.
        for places in [(0.5, 0.15, 0.85, 0.5), (0.85, 0.5, 0.5, 0.85)] {
            wheel.coordinate(withNormalizedOffset: CGVector(dx: places.0, dy: places.1))
                .press(forDuration: 0.05, thenDragTo: wheel.coordinate(withNormalizedOffset: CGVector(dx: places.2, dy: places.3)))
        }
        XCTAssertGreaterThanOrEqual(Self.seconds(wheel.value), Self.seconds(turned) + 7, "the wheel does not wind the song")
        attach("radio-wound")
        let tuner = app.descendants(matching: .any)["Tuner"].firstMatch
        XCTAssertEqual(tuner.value as? String, "Chiptune")
        tuner.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).press(forDuration: 0.1, thenDragTo: tuner.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)))
        XCTAssertEqual(tuner.value as? String, "Impulse Tracker IT")
        attach("radio-tuned")
        // Back to small songs.
        tuner.coordinate(withNormalizedOffset: CGVector(dx: 0.11, dy: 0.5)).tap()
        XCTAssertEqual(tuner.value as? String, "Chiptune")
        XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 60), "the other station does not play")
        let picture = app.descendants(matching: .any)["visualizer"].firstMatch
        let opening = app.staticTexts["title"].label
        let meter = app.descendants(matching: .any)["VU meter, left"].firstMatch
        // The app remembers the picture from last time.
        for _ in 0..<6 where !meter.exists { picture.swipeDown(); sleep(1) }
        XCTAssertTrue(meter.exists, "no meters")
        assertMoves(picture, "meters")
        for name in ["disc", "spectrum", "wave"] {
            picture.swipeUp()
            sleep(2)
            XCTAssertTrue(meter.waitForNonExistence(timeout: 3), "a swipe up does not lead to \(name)")
            assertMoves(picture, name)
            attach("radio-\(name)")
            if name == "disc" {
                let before = Self.seconds(wheel.value)
                picture.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25))
                    .press(forDuration: 0.05, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.25)))
                sleep(1)
                // Back, as a short song could end the other way.
                XCTAssertLessThan(Self.seconds(wheel.value), before - 2, "the disc does not wind the song")
                attach("radio-disc-turned")
                app.buttons["Next song"].tap()
                sleep(4)
                tuner.coordinate(withNormalizedOffset: CGVector(dx: 0.17, dy: 0.5)).tap()
                attach("radio-disc-tuned")
                XCTAssertTrue(app.buttons["Pause"].waitForExistence(timeout: 60))
                sleep(2)
            }
        }
        picture.tap()
        XCTAssertTrue(app.buttons["Next song"].waitForNonExistence(timeout: 3), "the picture does not fill the screen")
        picture.tap()
        XCTAssertTrue(app.buttons["Next song"].waitForExistence(timeout: 3))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["Next song"].waitForNonExistence(timeout: 5), "the picture does not fill the wide screen")
        sleep(1)
        XCTAssertEqual(picture.frame.size, app.frame.size)
        attach("radio-full")
        for _ in 0..<6 { picture.swipeDown(); sleep(1) }
        XCTAssertTrue(meter.exists, "six swipes down do not lead back to the meters")
        assertMoves(picture, "wide meters")
        attach("radio-landscape")
        picture.swipeUp()
        XCTAssertTrue(meter.waitForNonExistence(timeout: 3))
        sleep(1)
        attach("radio-landscape-disc")
        let isCovered = app.staticTexts["title"].exists
        XCTAssertFalse(isCovered, "the controls cover the disc")
        picture.swipeDown()
        XCTAssertTrue(meter.waitForExistence(timeout: 3))
        picture.tap()
        XCTAssertTrue(app.buttons["Next song"].waitForExistence(timeout: 3))
        slide(app.sliders.firstMatch, to: 0.9)
        sleep(1)
        attach("radio-landscape-controls")
        app.buttons["Reset the sensitivity"].tap()
        XCUIDevice.shared.orientation = .portrait
        sleep(1)
        let first = app.staticTexts["title"].label
        app.buttons["Next song"].tap()
        sleep(6)
        attach("radio-next")
        print("RADIO \(first), then \(app.staticTexts["title"].label)")
        app.buttons["Previous song"].tap()
        let title = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", first), object: app.staticTexts["title"])
        XCTAssertEqual(XCTWaiter.wait(for: [title], timeout: 15), .completed, "the first song did not come back")
        // A short song may have ended while the pictures were looked at.
        if first == opening { XCTAssertFalse(app.buttons["Previous song"].isEnabled) }
        app.buttons["Add to favorites"].tap()
        XCTAssertTrue(app.buttons["Remove from favorites"].waitForExistence(timeout: 3))
        app.buttons["More for the radio"].tap()
        sleep(1)
        attach("radio-more")
        app.buttons["Stop after"].tap()
        app.buttons["15 minutes"].tap()
        app.buttons["More for the radio"].tap()
        let sleeping = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Do not stop at'")).firstMatch
        XCTAssertTrue(sleeping.waitForExistence(timeout: 3))
        attach("radio-sleep")
        sleeping.tap()
        app.buttons["More for the radio"].tap()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["Play only downloaded songs"].waitForExistence(timeout: 5))
        attach("radio-settings")
        let flicker = app.switches["Flickering meter lamps"]
        let before = flicker.value as? String
        flicker.tap()
        XCTAssertNotEqual(flicker.value as? String, before)
        flicker.tap()
        app.buttons["Back"].tap()
        XCTAssertTrue(app.buttons["Songs"].firstMatch.wait(for: \.isHittable, toEqual: true, timeout: 5))
        app.buttons["Songs"].firstMatch.tap()
        app.collectionViews.buttons["Radio"].tap()
        app.buttons["1 favorite song"].tap()
        sleep(1)
        attach("favorites")
        app.buttons["Back"].tap()
        app.buttons["Favorites"].tap()
        XCTAssertTrue(app.buttons["Remove from favorites"].waitForExistence(timeout: 20))
        attach("radio-favorites")
        app.buttons["Remove from favorites"].tap()

        XCUIDevice.shared.press(.home)
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        sleep(2)
        system.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.001)).press(forDuration: 0.1, thenDragTo: system.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.9)))
        let pause = system.buttons["Pause"].firstMatch
        let isShown = pause.waitForExistence(timeout: 30)
        attach("radio-outside")
        XCTAssertTrue(isShown, "the radio is not shown outside the app: \(system.debugDescription)")
        pause.tap()
        // A busy Mac took half a minute to hand the tap to the app.
        XCTAssertTrue(system.buttons["Play"].firstMatch.waitForExistence(timeout: 60), "the widget does not show that the radio paused")
        attach("radio-paused")
        app.activate()
        XCTAssertTrue(app.buttons["Play"].waitForExistence(timeout: 10), "the widget did not pause the radio")
        app.buttons["More for the radio"].tap()
        app.buttons["Open in the editor"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["position"].firstMatch.waitForExistence(timeout: 5), "the song is not in the editor")
        XCTAssertFalse(app.buttons["Next song"].waitForExistence(timeout: 2))
    }

    /// Taps whichever button turns up until it is gone, because a tap is lost
    /// while a question is still sliding in.
    @MainActor
    private func answer(_ buttons: [XCUIElement], patience: Int = 15) {
        var asked = false
        for _ in 0..<patience {
            if let button = buttons.first(where: { $0.exists && $0.isHittable }) {
                asked = true
                button.tap()
            } else if asked {
                break
            }
            sleep(1)
        }
    }

    /// Fails if a picture stays the same while the music plays.
    @MainActor
    private func assertMoves(_ picture: XCUIElement, _ name: String) {
        let first = picture.screenshot().pngRepresentation
        for _ in 0..<5 {
            usleep(300_000)
            if picture.screenshot().pngRepresentation != first { return }
        }
        XCTFail("\(name) stands still")
    }

    @MainActor
    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
