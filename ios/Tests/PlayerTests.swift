import XCTest

final class SongTests: XCTestCase {
    func testPlaysAModToItsEnd() throws {
        let song = try Song(data: tinyMod())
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

    func testGivesThePatternOfEachOrder() throws {
        let song = try Song(data: tinyMod())
        let rows = song.patternRows(atOrder: 1)
        XCTAssertEqual(rows.count, 64)
        XCTAssertTrue(rows.allSatisfy { $0.count == 4 * PatternPage.cellColumns })
        XCTAssertTrue(rows[0].hasPrefix("C-"), rows[0])
        XCTAssertTrue(rows[3].contains("D60"), rows[3])
        XCTAssertEqual(song.patternRows(atOrder: 2), [])
        XCTAssertEqual(song.patternRows(atOrder: -1), [])
    }

    func testStylingKeepsTheText() throws {
        let rows = try Song(data: tinyMod()).patternRows(atOrder: 0)
        XCTAssertEqual(PatternPage(rows: rows).lines.map { String($0.characters) }, rows)
    }

    /// The largest pattern there is must not hold up the interface for long.
    func testStylesTheLargestPatternQuickly() {
        let rows = [String](repeating: String(repeating: "C-4 01 C40 A0F  ", count: 32), count: 256)
        let time = ContinuousClock().measure { _ = PatternPage(rows: rows) }
        print("largest pattern styled in \(time)")
        XCTAssertLessThan(time, .seconds(1))
    }

    func testExplainsAnUnreadableFile() {
        XCTAssertThrowsError(try Song(data: Data("not a song".utf8))) {
            XCTAssertTrue($0.localizedDescription.hasPrefix("Not a readable XM or MOD"), $0.localizedDescription)
        }
        XCTAssertThrowsError(try Song(data: Data()))
    }
}

@MainActor
final class PlayerTests: XCTestCase {
    func testPlaysPausesAndStopsThroughTheAudioEngine() async throws {
        let player = Player()
        await player.open(try write(tinyMod(short: false), "long.mod"))
        XCTAssertNil(player.errorMessage)
        XCTAssertTrue(player.isPlaying)
        try await wait(for: player) { $0.position.row > 1 }

        XCTAssertEqual(player.pattern.rows.count, 64)

        player.pause()
        XCTAssertFalse(player.isPlaying)
        try await Task.sleep(for: .milliseconds(200))
        player.refresh()
        let paused = player.position
        try await Task.sleep(for: .milliseconds(400))
        player.refresh()
        XCTAssertEqual(player.position, paused)

        player.play()
        try await wait(for: player) { $0.position.row > paused.row }
        player.stop()
        XCTAssertFalse(player.isPlaying)
        XCTAssertEqual(player.position, Song.Position())
    }

    func testStopsByItselfAtTheEnd() async throws {
        let player = Player()
        await player.open(try write(tinyMod(), "tiny.mod"))
        try await wait(for: player) { !$0.isPlaying }
        XCTAssertNil(player.errorMessage)
        XCTAssertEqual(player.position, Song.Position())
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
        XCTFail("still at \(player.position)")
    }

    private func write(_ data: Data, _ name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: name)
        try data.write(to: url)
        return url
    }
}

/// A 4-channel MOD with one square-wave note and two orders of the same pattern.
/// The short one plays rows 0-3, then rows 60-63, where the song ends by itself.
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
