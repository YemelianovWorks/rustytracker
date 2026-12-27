import AVFAudio
import XCTest

final class SongTests: XCTestCase {
    func testPlaysAModToItsEnd() throws {
        let song = try SongEditor(data: tinyMod()).song()
        XCTAssertEqual(song.title, "Tiny")
        XCTAssertEqual(song.format, "MOD")
        XCTAssertEqual(song.channels, 4)
        XCTAssertEqual(song.orders, 2)

        var left = [Float](repeating: 0, count: 48_000), right = left
        song.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
        XCTAssertTrue(left.contains { $0 != 0 })
        song.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
        song.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
        XCTAssertEqual(song.position.state, .ended)
    }

    func testWritesAWavFile() throws {
        let url = URL.temporaryDirectory.appending(path: "test.wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let song = try SongEditor(data: tinyMod()).song()
        let seconds = try WAVFile.write(song, to: url) { _ in }
        let file = try AVAudioFile(forReading: url)
        XCTAssertEqual(file.fileFormat.sampleRate, 48_000)
        XCTAssertEqual(file.fileFormat.channelCount, 2)
        XCTAssertEqual(Double(file.length), seconds * 48_000, accuracy: 1)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        try file.read(into: buffer)

        let again = try SongEditor(data: tinyMod()).song()
        var left = [Float](repeating: 0, count: 48_000), right = left
        again.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
        XCTAssertTrue(left.contains { $0 != 0 })
        let read = try XCTUnwrap(buffer.floatChannelData)
        for frame in 0..<48_000 where read[0][frame] != left[frame] || read[1][frame] != right[frame] {
            return XCTFail("frame \(frame) differs")
        }
    }

    func testACancelledExportLeavesNoFile() async throws {
        let url = URL.temporaryDirectory.appending(path: "cancelled.wav")
        let song = try SongEditor(data: tinyMod()).song()
        let work = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try WAVFile.write(song, to: url) { _ in }
        }
        let result = await work.result
        XCTAssertThrowsError(try result.get())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testSavesAMod() throws {
        let (data, losses) = try SongEditor(data: tinyMod()).mod()
        XCTAssertEqual(losses, "")
        XCTAssertEqual(try SongEditor(data: data).song().format, "MOD")
        XCTAssertFalse(try SongEditor().mod().losses.isEmpty)
        XCTAssertEqual(try SongEditor().xm().losses, "")
    }

    func testGivesThePatternOfEachOrder() throws {
        let song = try SongEditor(data: tinyMod()).song()
        let rows = song.patternRows(atOrder: 1)
        XCTAssertEqual(rows.count, 64)
        XCTAssertTrue(rows.allSatisfy { $0.count == 4 * PatternPage.leastColumns })
        XCTAssertTrue(rows[0].hasPrefix("C-"), rows[0])
        XCTAssertTrue(rows[3].contains("D60"), rows[3])
        XCTAssertEqual(song.patternRows(atOrder: 2), [])
        XCTAssertEqual(song.patternRows(atOrder: -1), [])
    }

    func testTheDisplayShowsTheText() throws {
        let rows = try SongEditor(data: tinyMod()).song().patternRows(atOrder: 0)
        let cells = PatternPage(rows: rows, cellColumns: PatternPage.leastColumns).cells(-1..<rows.count, channel: 1)
        XCTAssertEqual(cells.rows, rows.count + 1)
        let text = stride(from: 0, to: cells.bytes.count, by: 2).map { cells.bytes[$0] == 0 ? " " : String(UnicodeScalar(cells.bytes[$0])) }.joined()
        let width = PatternPage.leastColumns
        XCTAssertEqual(text, String(repeating: " ", count: width) + rows.map { $0.dropFirst(width).prefix(width) }.joined())
    }

    @MainActor
    func testLongTextRunsAround() {
        let text = Lamps.characters("abcdef")
        func seen(_ places: Int, _ steps: Int) -> String { String(decoding: Lamps.window(text, places, steps: steps), as: UTF8.self) }
        XCTAssertEqual(seen(6, 50), "ABCDEF", "it fits")
        XCTAssertEqual((0...8).map { seen(3, $0) }, Array(repeating: "ABC", count: 9), "time to read the start")
        XCTAssertEqual((9...18).map { seen(3, $0) }, ["BCD", "CDE", "DEF", "EF ", "F  ", "   ", "   ", "  A", " AB", "ABC"])
        XCTAssertEqual(Lamps.characters("Žluťoučký…"), Array("ZLUTOUCKY...".utf8))
    }

    @MainActor
    func testANoteMovesThroughItsSample() async throws {
        let player = Player()
        player.startNewSong()
        XCTAssertTrue(player.places(of: 0).isEmpty)
        player.press(note: 49)
        for _ in 0..<100 where player.places(of: 0).isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertEqual(player.places(of: 0).count, 1)
        XCTAssertGreaterThan(player.places(of: 0).first?.speed ?? 0, 0)
        XCTAssertNotNil(player.previewScope(seconds: 0.01, points: 50))
        player.letGo()
        for _ in 0..<100 where player.isPreviewing { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(player.isPreviewing)
        XCTAssertTrue(player.places(of: 0).isEmpty)
    }

    func testDeepThingsFollowTheEye() {
        var turn = Turn()
        XCTAssertEqual(turn.lean, .zero)
        // The right side goes down, so the eye is more to the left.
        for _ in 0..<30 { turn.move(x: 0, y: 0.8, for: 1 / 60) }
        XCTAssertLessThan(turn.lean.width, -0.5)
        XCTAssertEqual(turn.lean.height, 0)
        for _ in 0..<1_200 { turn.move(x: 0, y: 0, for: 1 / 60) }
        XCTAssertEqual(turn.lean, .zero, "a phone held still shows the middle")
        // The top goes away from the user, who then looks from below.
        for _ in 0..<30 { turn.move(x: -0.8, y: 0, for: 1 / 60) }
        XCTAssertGreaterThan(turn.lean.height, 0.5)
        for _ in 0..<600 { turn.move(x: 9, y: 9, for: 1 / 60) }
        XCTAssertGreaterThanOrEqual(min(turn.lean.width, turn.lean.height), -1)

        let right = CGSize(width: 1, height: 0)
        XCTAssertEqual(Turn.onScreen(right, .portrait), right)
        XCTAssertEqual(Turn.onScreen(right, .landscapeRight), CGSize(width: 0, height: -1))
        XCTAssertEqual(Turn.onScreen(right, .landscapeLeft), CGSize(width: 0, height: 1))
        XCTAssertEqual(Turn.onScreen(right, .portraitUpsideDown), CGSize(width: -1, height: 0))
    }

    @MainActor
    func testRowsFillTheDisplay() {
        for height in stride(from: 20.0, to: 900, by: 7) {
            let count = PatternView.rowCount(height, 18)
            XCTAssertEqual(count % 2, 1, "the current row is in the middle")
            XCTAssertGreaterThanOrEqual(height / CGFloat(count), 18)
            XCTAssertLessThan(height / CGFloat(count + 2), 18)
        }
    }

    func testExplainsAnUnreadableFile() {
        XCTAssertThrowsError(try SongEditor(data: Data("not a song".utf8))) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("Not a readable XM, MOD, S3M or IT"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try SongEditor(data: Data()))
    }
}

@MainActor
final class PlayerTests: XCTestCase {
    override class func setUp() { setenv(Sound.mutedKey, "1", 1) }

    func testTestsAreSilent() {
        let engine = AVAudioEngine()
        Sound.apply(to: engine)
        XCTAssertEqual(engine.mainMixerNode.outputVolume, 0)
    }

    func testEditsAThirdEffect() async throws {
        let player = Player()
        await player.open(try write(tinyIt(), "third.it"))
        player.stop()
        XCTAssertEqual(player.pattern.fields.last, .third)
        XCTAssertEqual(player.pattern.cellColumns, 20)
        player.moveCursor(row: 1)
        func third() -> String { String(player.pattern.rows[1].dropFirst(15).prefix(3)) }
        XCTAssertNotEqual(third(), "...", player.pattern.rows[1])
        XCTAssertFalse(player.pattern.rows[1].contains("?"), player.pattern.rows[1])

        for _ in 0..<4 { player.moveField(by: 1) }
        XCTAssertEqual(player.field, .third)
        XCTAssertEqual(player.cursor.channel, 0)
        let second = player.pattern.rows[1].dropFirst(11).prefix(3)
        player.set(effect: .init(number: 0x23, operand: 0x40))
        XCTAssertEqual(third(), "Z40")
        XCTAssertEqual(player.effect, .init(number: 0x23, operand: 0x40))
        XCTAssertEqual(player.pattern.rows[1].dropFirst(11).prefix(3), second, "the second effect is left alone")
        player.undo()
        XCTAssertNotEqual(third(), "Z40")
        player.erase()
        XCTAssertEqual(third(), "...")

        XCTAssertEqual(player.pattern.field(at: 15), .third)
        player.moveField(by: 1)
        XCTAssertEqual(player.field, .third, "the song has one channel")
        player.moveField(by: -1)
        XCTAssertEqual(player.field, .effect)
        await player.open(try write(tinyMod(), "tiny.mod"))
        player.stop()
        XCTAssertFalse(player.pattern.hasThirdEffect)
        XCTAssertEqual(player.pattern.field(at: 15), .effect)
    }

    func testEditsVolumesAndEffects() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        player.stop()
        player.moveCursor(row: 10, channel: 2)
        XCTAssertNil(player.volume)
        XCTAssertNil(player.effect)

        player.set(volume: 0x20)
        player.set(effect: .init(number: 0x0a, operand: 0x04))
        XCTAssertEqual(player.volume, 0x20)
        XCTAssertEqual(player.effect, .init(number: 0x0a, operand: 0x04))
        XCTAssertEqual(cell(player, 10, 2).prefix(14), "... .. C20 A04")
        XCTAssertEqual(player.cursor.row, 10, "an effect takes several taps")

        let saved = try SongEditor(data: player.xm().data)
        XCTAssertEqual(saved.volume(at: player.cursor), 0x20)
        XCTAssertEqual(saved.effect(at: player.cursor), player.effect)

        player.set(volume: nil)
        player.set(effect: nil)
        XCTAssertEqual(cell(player, 10, 2).prefix(14), "... .. ... ...")
        player.undo()
        XCTAssertEqual(player.effect, .init(number: 0x0a, operand: 0x04))
    }

    func testPlaysPausesAndStopsThroughTheAudioEngine() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        XCTAssertNil(player.errorMessage)
        XCTAssertTrue(player.isPlaying)
        try await wait(for: player) { $0.cursor.row > 1 }

        XCTAssertEqual(player.pattern.rows.count, 64)

        player.pause()
        XCTAssertFalse(player.isPlaying)
        try await Task.sleep(for: .milliseconds(200))
        player.refresh()
        let paused = player.cursor
        try await Task.sleep(for: .milliseconds(400))
        player.refresh()
        XCTAssertEqual(player.cursor, paused)

        player.play()
        try await wait(for: player) { $0.cursor.row > paused.row }
        player.stop()
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.cursor, SongEditor.Cell())
    }

    func testStopsByItselfAtTheEnd() async throws {
        let player = Player()
        await player.open(try write(tinyMod(), "tiny.mod"))
        try await wait(for: player) { !$0.isPlaying }
        XCTAssertNil(player.errorMessage)
        XCTAssertEqual(player.cursor, SongEditor.Cell())
    }

    func testEditsPlayAndSave() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))

        player.stop()
        player.moveCursor(row: 10, channel: 2)
        player.enter(note: 49)
        XCTAssertEqual(player.cursor, .init(order: 0, row: 11, channel: 2))
        XCTAssertEqual(cell(player, 10, 2).prefix(6), "C-4 01")
        XCTAssertTrue(player.hasUnsavedChanges)

        let saved = try SongEditor(data: player.xm().data).song()
        XCTAssertEqual(saved.format, "XM")
        XCTAssertEqual(saved.patternRows(atOrder: 0)[10].dropFirst(32).prefix(6), "C-4 01")

        player.moveCursor(row: 40)
        player.play()
        player.refresh()
        XCTAssertGreaterThanOrEqual(player.cursor.row, 40, "plays from the cursor")
        player.pause()
        XCTAssertEqual(cell(player, 10, 2).prefix(6), "C-4 01", "the edit survives playing")

        player.undo()
        XCTAssertEqual(cell(player, 10, 2).prefix(6), "... ..")
        XCTAssertFalse(player.canUndo)
        player.redo()
        XCTAssertEqual(cell(player, 10, 2).prefix(6), "C-4 01")
        player.moveCursor(row: 10)
        player.erase()
        XCTAssertEqual(cell(player, 10, 2).prefix(6), "... ..")
    }

    func testStartsANewSong() async throws {
        let player = Player()
        player.startNewSong()
        XCTAssertEqual(player.song?.title, "New song")
        XCTAssertEqual(player.song?.channels, 8)
        XCTAssertFalse(player.instruments.isEmpty)
        XCTAssertFalse(player.isPlaying)
        XCTAssertFalse(player.hasUnsavedChanges)

        player.enter(note: 49)
        player.addPattern(copying: true)
        XCTAssertEqual(player.cursor, .init(order: 1, row: 0, channel: 0))
        XCTAssertEqual(cell(player, 0, 0).prefix(6), "C-4 01")
        player.addPattern(copying: false)
        XCTAssertEqual(player.cursor.order, 2)
        XCTAssertEqual(cell(player, 0, 0).prefix(6), "... ..")
        player.repeatPattern()
        XCTAssertEqual(player.song?.orders, 4)
        player.removePosition()
        player.removePosition()
        XCTAssertEqual(player.cursor.order, 1, "stays in the song")

        player.set(title: "My tune", tempo: .init(bpm: 140, speed: 5), restart: 1)
        let saved = try SongEditor(data: player.xm().data)
        XCTAssertEqual(try saved.song().title, "My tune")
        XCTAssertEqual(saved.tempo, .init(bpm: 140, speed: 5))
        XCTAssertEqual(saved.restart, 1)

        player.play()
        try await wait(for: player) { $0.cursor.row > 1 }
        XCTAssertNil(player.errorMessage)
    }

    func testRepeatsThePatternBeingEdited() async throws {
        let player = Player()
        await player.open(try write(tinyMod(), "tiny.mod"))
        player.stop()
        player.repeats = .pattern
        player.moveCursor(order: 1)
        player.play()
        try await wait(for: player) { $0.cursor.row > 0 }
        try await wait(for: player) { $0.cursor.row == 0 }
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.cursor.order, 1)
        player.stop()
        XCTAssertEqual(player.cursor.order, 1, "stays with the pattern")
        player.repeats = .off
        player.stop()
        XCTAssertEqual(player.cursor.order, 0)
    }

    func testChangesTheSizeOfPatternAndSong() throws {
        let player = Player()
        player.startNewSong()
        player.moveCursor(row: 63, channel: 7)
        player.enter(note: 49)
        player.solo(7)
        player.moveCursor(row: 63)
        player.startBlock()
        player.addChannel(after: 0)
        XCTAssertEqual(player.song?.channels, 9)
        XCTAssertEqual(player.cursor.channel, 1)
        XCTAssertEqual(player.muted, 0, "the channels moved")
        XCTAssertNil(player.block)
        XCTAssertEqual(cell(player, 63, 8).prefix(6), "C-4 01")
        player.removeChannel(1)
        XCTAssertEqual(player.song?.channels, 8)

        player.set(rows: 16)
        XCTAssertEqual(player.pattern.rows.count, 16)
        XCTAssertEqual(player.cursor.row, 15)
        player.undo()
        XCTAssertEqual(cell(player, 63, 7).prefix(6), "C-4 01")
        player.set(rows: 256)
        XCTAssertEqual(try SongEditor(data: player.xm().data).song().patternRows(atOrder: 0).count, 256)
    }

    @MainActor
    func testToolsReachAnAreaOrTheSong() async throws {
        let player = Player()
        player.startNewSong()
        player.enter(note: 49)
        player.jump(to: 0)
        player.addPattern(copying: true)
        func note(_ order: Int) -> String {
            player.jump(to: order)
            return String(player.pattern.rows[0].prefix(6))
        }
        XCTAssertEqual(note(1), "C-4 01")
        XCTAssertNil(player.transpose(.pattern, instrument: 0, by: 2))
        XCTAssertEqual(note(1), "D-4 01")
        XCTAssertEqual(note(0), "C-4 01")
        XCTAssertNil(player.transpose(.song, instrument: 1, by: 12))
        XCTAssertEqual(note(0), "C-5 01")
        XCTAssertNotNil(player.transpose(.song, instrument: 2, by: 1), "no such notes")
        for _ in 0..<2 { _ = player.transpose(.song, instrument: 0, by: 12) }
        let high = note(0)
        XCTAssertNotNil(player.transpose(.song, instrument: 0, by: 24), "out of range")
        XCTAssertEqual(note(0), high)
        XCTAssertNotNil(player.transpose(.block, instrument: 0, by: 1) ?? "no block")

        XCTAssertNotNil(player.replaceInstrument(1, with: 1, in: .song))
        XCTAssertNil(player.replaceInstrument(1, with: 2, in: .song))
        XCTAssertTrue(note(1).hasSuffix("02"))
        XCTAssertNil(player.fade(.pattern, from: 50, to: 50))
        XCTAssertEqual(player.volume, 32)

        player.moveChannel(0, by: 1)
        XCTAssertEqual(player.cursor.channel, 1)
        XCTAssertTrue(note(0).hasPrefix("..."))
        let rows = player.pattern.rows.count
        player.stretchPattern(longer: true)
        XCTAssertEqual(player.pattern.rows.count, rows * 2)

        player.jump(to: 1)
        player.removePosition()
        let unused = player.unused([.patterns, .instruments])
        XCTAssertEqual(unused.patterns, 1)
        XCTAssertEqual(unused.instruments, player.instruments.count - 1)
        player.instrument = player.instruments.count
        player.clean([.patterns, .instruments])
        XCTAssertEqual(player.instruments.count, 1)
        XCTAssertEqual(player.instrument, 1)
        XCTAssertTrue(player.unused([.patterns, .instruments]).isEmpty)
        XCTAssertNil(player.errorMessage)
        player.undo()
        XCTAssertGreaterThan(player.instruments.count, 1)
    }

    @MainActor
    func testHeldKeysRecordTheirLength() async throws {
        let player = Player()
        let before = player.recordsNoteOffs
        defer { player.recordsNoteOffs = before }
        player.recordsNoteOffs = true
        player.startNewSong()
        player.press(note: 49)
        player.letGo()
        XCTAssertTrue(player.pattern.rows.allSatisfy { !$0.contains("C-4") }, "paused, only the tap writes")
        player.enter(note: 49)
        XCTAssertTrue(player.pattern.rows[0].hasPrefix("C-4 01"))

        player.moveCursor(row: 0, channel: 1)
        player.repeats = .pattern
        player.play()
        try await wait(for: player) { $0.cursor.row > 1 }
        player.press(note: 52)
        let start = player.cursor.row
        try await wait(for: player) { $0.cursor.row > start + 1 }
        player.letGo()
        player.enter(note: 52)
        player.stop()
        let cells = player.pattern.rows.map { $0.dropFirst(PatternPage.leastColumns).prefix(3) }
        XCTAssertEqual(cells.filter { $0 == "D#4" }.count, 1)
        XCTAssertEqual(cells.filter { $0 == "===" }.count, 1)
        let on = try XCTUnwrap(cells.firstIndex(of: "D#4")), off = try XCTUnwrap(cells.firstIndex(of: "==="))
        XCTAssertGreaterThan(off, on)
    }

    @MainActor
    func testInstrumentsAreCopiedAndSwapped() throws {
        let player = Player()
        player.startNewSong()
        player.enter(note: 49)
        let count = player.instruments.count
        let (first, second) = (player.instruments[0], player.instruments[1])
        player.duplicateInstrument()
        XCTAssertEqual(player.instrument, count + 1)
        XCTAssertEqual(player.instruments.last, first)
        player.instrument = 1
        player.swapInstrument(with: 2)
        XCTAssertEqual(player.instrument, 2)
        XCTAssertEqual(player.instruments.prefix(2), [second, first])
        XCTAssertTrue(player.pattern.rows[0].hasPrefix("C-4 02"))
        XCTAssertTrue(player.isLinear)
        player.set(title: "Amiga", tempo: player.tempo, restart: 0, isLinear: false)
        XCTAssertFalse(player.isLinear)
        XCTAssertFalse(try SongEditor(data: player.xm().data).isLinear)
    }

    func testScopesShowWhatChannelsPlay() throws {
        let editor = SongEditor()
        XCTAssertTrue(editor.setNote(49, instrument: 1, at: .init(order: 0, row: 0, channel: 1)))
        let song = try editor.song()
        var left = [Float](repeating: 0, count: 512), right = left
        song.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
        XCTAssertNil(song.scope(0, seconds: 0.016, points: 40))
        let points = try XCTUnwrap(song.scope(1, seconds: 0.016, points: 40))
        XCTAssertEqual(points.count, 40)
        XCTAssertTrue(points.contains { $0 > 0.05 } && points.contains { $0 < -0.05 })
    }

    func testRecordsIntoThePlayingSong() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        player.moveCursor(channel: 3)
        player.enter(note: 49)
        XCTAssertTrue(player.isPlaying, "the song goes on")
        let row = player.pattern.rows[player.cursor.row]
        XCTAssertTrue(row.dropFirst(3 * PatternPage.leastColumns).hasPrefix("C-4 01"), row)
        player.toggleMute(0)
        XCTAssertTrue(player.isMuted(0))
        player.undo()
        XCTAssertTrue(player.isPlaying)
        XCTAssertFalse(player.canUndo)
        player.stop()
        XCTAssertTrue(player.isMuted(0), "outlasts the playback")
        player.solo(2)
        XCTAssertEqual((0..<4).map(player.isMuted), [true, true, false, true])
        player.unmuteAll()
        XCTAssertFalse(player.isMuted(1))
        XCTAssertNil(player.errorMessage)
    }

    func testMovesThroughTheCellsAndEditsBlocks() async throws {
        let player = Player()
        player.startNewSong()
        player.step = 4
        player.enter(note: 49)
        XCTAssertEqual(player.cursor.row, 4)
        player.moveField(by: 1)
        XCTAssertEqual(player.field, .instrument)
        player.moveField(by: 3)
        XCTAssertEqual(player.field, .note)
        XCTAssertEqual(player.cursor.channel, 1)
        player.moveField(by: -99)
        XCTAssertEqual(player.cursor.channel, 0)

        player.moveCursor(row: 0)
        player.enter(instrument: 2)
        XCTAssertTrue(player.pattern.rows[0].hasPrefix("C-4 02"))
        player.startBlock()
        player.moveCursor(row: 1, channel: 1)
        XCTAssertEqual(player.block, .init(order: 0, rows: 0...1, channels: 0...1))
        player.transposeBlock(by: 12)
        XCTAssertTrue(player.pattern.rows[0].hasPrefix("C-5 02"))
        XCTAssertNotNil(player.block)
        player.cutBlock()
        XCTAssertNil(player.block)
        XCTAssertTrue(player.pattern.rows[0].hasPrefix("..."))
        player.moveCursor(row: 8, channel: 0)
        player.paste()
        XCTAssertTrue(player.pattern.rows[8].hasPrefix("C-5 02"))
        player.insertRow()
        XCTAssertTrue(player.pattern.rows[9].hasPrefix("C-5 02"))
        player.deleteRow()
        XCTAssertTrue(player.pattern.rows[8].hasPrefix("C-5 02"))

        player.mark(.pattern)
        XCTAssertEqual(player.block, .init(order: 0, rows: 0...63, channels: 0...7))
        player.addPattern(copying: false)
        XCTAssertNil(player.block, "another pattern")
        XCTAssertEqual(player.orderPatterns, [0, 1])
        player.changePattern(by: -1)
        XCTAssertEqual(player.orderPatterns, [0, 0])
        player.changePattern(by: -1)
        XCTAssertEqual(player.orderPatterns, [0, 0])
        player.jump(to: 0)
        XCTAssertEqual(player.cursor.order, 0)
    }

    func testTheCursorStaysInTheSong() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        player.stop()
        player.moveCursor(order: 9, row: 999, channel: 99)
        XCTAssertEqual(player.cursor, .init(order: 1, row: 63, channel: 3))
        player.moveCursor(order: -1, row: -1, channel: -1)
        XCTAssertEqual(player.cursor, .init())
    }

    func testKeysAreHeardOnlyWhilePaused() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        let preview = NotePreview(voice: try SongEditor(data: tinyMod()).previewVoice())
        try preview.press(note: 49, instrument: 1)
        XCTAssertTrue(preview.isRunning)
        preview.letGo()
        preview.stop()
        XCTAssertFalse(preview.isRunning)

        player.press(note: 49)
        XCTAssertTrue(player.isPlaying)
        player.pause()
        player.press(note: 49)
        player.enter(note: 49)
        player.letGo()
        player.play()
        XCTAssertTrue(player.isPlaying)
        XCTAssertNil(player.errorMessage)
    }

    func testPreviewVoiceSoundsUntilSilenced() throws {
        let voice = try SongEditor(data: tinyMod()).previewVoice()
        func isHeard() -> Bool {
            var left = [Float](repeating: 0, count: 4_800), right = left
            voice.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
            return left.contains { $0 != 0 }
        }
        XCTAssertFalse(isHeard())
        voice.play(note: 49, instrument: 1)
        XCTAssertTrue(isHeard())
        voice.silence()
        XCTAssertFalse(isHeard())
    }

    func testUnsavedChangesSurviveARestart() async throws {
        let draft = Draft(folder: .temporaryDirectory.appending(path: "draft-\(UUID().uuidString)"))
        defer { draft.remove() }
        let first = Player(draft: draft)
        XCTAssertNil(first.song)
        await first.open(try write(tinyMod(short: false), "my song.mod"))
        first.stop()
        first.keepDraft()
        XCTAssertNil(draft.file, "nothing was changed yet")
        first.enter(note: 51)
        for _ in 0..<60 where draft.file == nil { try await Task.sleep(for: .milliseconds(50)) }

        let second = Player(draft: draft)
        XCTAssertNil(second.errorMessage)
        XCTAssertEqual(second.fileName, "my song")
        XCTAssertTrue(second.hasUnsavedChanges)
        XCTAssertFalse(second.isPlaying)
        XCTAssertEqual(cell(second, 0, 0).prefix(6), "D-4 01")
        XCTAssertTrue(second.canUndo)
        XCTAssertFalse(second.canRedo)
        second.undo()
        XCTAssertNotEqual(cell(second, 0, 0).prefix(6), "D-4 01", "the note can still be taken back")
        second.keepDraft()
        let third = Player(draft: draft)
        XCTAssertTrue(third.canRedo)
        third.redo()
        XCTAssertEqual(cell(third, 0, 0).prefix(6), "D-4 01")

        await second.open(try write(Data("not a song".utf8), "bad.xm"))
        XCTAssertNotNil(draft.file, "a file that cannot be opened costs nothing")
        second.saved()
        XCTAssertNil(draft.file)
        XCTAssertNil(Player(draft: draft).song)

        second.enter(note: 49)
        second.keepDraft()
        XCTAssertNotNil(draft.file)
        await second.open(try write(tinyMod(short: false), "long.mod"))
        XCTAssertNil(draft.file, "opening another song gives the changes up")
    }

    func testADraftOfAnOlderVersionIsRead() throws {
        let draft = Draft(folder: .temporaryDirectory.appending(path: "draft-\(UUID().uuidString)"))
        defer { draft.remove() }
        let old = draft.folder.appending(path: "old song.xm")
        try FileManager.default.createDirectory(at: draft.folder, withIntermediateDirectories: true)
        try SongEditor(data: tinyMod(short: false)).xm().data.write(to: old)
        let player = Player(draft: draft)
        XCTAssertEqual(player.fileName, "old song")
        player.keepDraft()
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path), "there is one draft at a time")
        XCTAssertEqual(draft.file?.lastPathComponent, "old song.draft")
        XCTAssertNil(Player(draft: draft).errorMessage)
    }

    func testADamagedDraftIsReported() throws {
        let draft = Draft(folder: .temporaryDirectory.appending(path: "draft-\(UUID().uuidString)"))
        defer { draft.remove() }
        try draft.write(Data("not a song".utf8), name: "song")
        let player = Player(draft: draft)
        XCTAssertNil(player.song)
        XCTAssertTrue(player.errorMessage?.hasPrefix("Your last changes could not be read") == true)
    }

    private func cell(_ player: Player, _ row: Int, _ channel: Int) -> Substring {
        player.pattern.rows[row].dropFirst(channel * PatternPage.leastColumns).prefix(PatternPage.leastColumns)
    }

    func testABadFileKeepsTheCurrentSong() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        await player.open(try write(Data("not a song".utf8), "bad.xm"))
        XCTAssertEqual(player.song?.title, "Tiny")
        XCTAssertTrue(player.isPlaying)
        XCTAssertTrue(player.errorMessage?.hasPrefix("bad.xm: Not a readable") == true, player.errorMessage ?? "nil")
    }

    private func wait(for player: Player, until done: (Player) -> Bool) async throws {
        for _ in 0..<200 {
            player.refresh()
            if done(player) { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("still at \(player.cursor)")
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        try data.write(to: url)
        return url
    }
}

/// A 4-channel MOD with one square-wave note and two orders of the same pattern.
/// The short one plays rows 0-3, then rows 60-63, where the song ends by itself.
/// A song of Impulse Tracker whose second row has a volume, a slide to its note and a vibrato.
private func tinyIt() -> Data {
    let (offsets, instrument, sample, pattern) = (0xc0, 0x200, 0x500, 0x600)
    var bytes = [UInt8](repeating: 0, count: pattern)
    func put(_ offset: Int, _ part: [UInt8]) { bytes.replaceSubrange(offset..<offset + part.count, with: part) }
    func long(_ number: Int) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: number >> ($0 * 8)) } }
    put(0, Array("IMPMTest".utf8))
    put(0x20, [1, 0, 1, 0, 1, 0, 1, 0, 0x14, 2, 0x14, 2, 0x0d, 0, 0, 0, 128, 48, 6, 125])
    put(0x40, Array(repeating: 32, count: 128)) // panning in the middle, channels half as loud
    put(offsets, [0] + long(instrument) + long(sample) + long(pattern))
    put(instrument, Array("IMPI".utf8))
    put(instrument + 0x11, [0, 0, 0, 64, 0, 0, 60, 128, 128])
    for note in 0..<120 { put(instrument + 0x40 + note * 2, [UInt8(note), 1]) }
    let rows: [UInt8] = [0x81, 3, 60, 1, 0, 0x81, 15, 62, 1, 195, 8, 0x42, 0] + Array(repeating: 0, count: 62)
    put(sample, Array("IMPS".utf8))
    put(sample + 0x11, [64, 0x11, 48])
    put(sample + 0x2e, [1, 0])
    put(sample + 0x30, [32, 0, 32, 8363, 0, 0, pattern + 8 + rows.count].flatMap(long))
    bytes += [UInt8(rows.count), 0, 64, 0, 0, 0, 0, 0] + rows + (0..<32).map { UInt8($0) }
    return Data(bytes)
}

private func tinyMod(short: Bool = true) -> Data {
    var bytes = [UInt8](repeating: 0, count: 1084 + 1024)
    bytes.replaceSubrange(0..<4, with: Array("Tiny".utf8))
    bytes[20 + 23] = 16 // length in words
    bytes[20 + 25] = 64 // volume
    bytes[20 + 29] = 16 // loop length in words
    bytes[950] = 2 // orders, both pattern 0
    bytes.replaceSubrange(1080..<1084, with: Array("M.K.".utf8))
    bytes.replaceSubrange(1084..<1088, with: [0x01, 0xac, 0x10, 0x00]) // C-2
    if short {
        bytes.replaceSubrange(1084 + 3 * 16 + 2..<1084 + 3 * 16 + 4, with: [0x0d, 0x60]) // break to row 60
    }
    bytes += (0..<32).map { $0 < 16 ? 64 : 192 }
    return Data(bytes)
}
