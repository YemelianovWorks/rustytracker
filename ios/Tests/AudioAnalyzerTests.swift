import XCTest

@MainActor
final class AudioAnalyzerTests: XCTestCase {
    func testANeedleTakesTheTimeOfAVUMeter() {
        var needle = AudioAnalyzer.Needle()
        needle.move(to: 1, for: 0.15)
        XCTAssertLessThan(needle.place, 0.95)
        needle.move(to: 1, for: 0.15)
        XCTAssertEqual(needle.place, 1, accuracy: 0.03)
        needle.move(to: 1, for: 2)
        XCTAssertEqual(needle.place, 1, accuracy: 0.001)
        needle.move(to: 9, for: 2)
        XCTAssertEqual(needle.place, AudioAnalyzer.Needle.end, accuracy: 0.001)
        needle.move(to: 0, for: 2)
        XCTAssertEqual(needle.place, 0, accuracy: 0.001)
    }

    func testLoudAndQuietSongsUseTheSamePartOfTheScale() {
        for loudness in [0.08, 0.24, 0.6] {
            var reference = AudioAnalyzer.Reference()
            for _ in 0..<1_800 { reference.hear(loudness, for: 1.0 / 60) }
            XCTAssertEqual(loudness / reference.level, 0.63, accuracy: 0.02)
            let level = reference.level
            reference.hear(0, for: 10)
            XCTAssertEqual(reference.level, level, "silence changes it")
        }
    }

    func testANeedleBouncesOffItsStop() {
        var needle = AudioAnalyzer.Needle()
        var places: [Double] = []
        for _ in 0..<200 { needle.move(to: 3, for: 0.002); places.append(needle.place) }
        let hit = places.firstIndex(of: AudioAnalyzer.Needle.end)!
        XCTAssertLessThan(places[hit...].min()!, AudioAnalyzer.Needle.end - 0.005)
    }

    func testBulbsFlickerRarelyAndNeverFast() {
        var bulb = AudioAnalyzer.Bulb()
        var dips: [Double] = []
        for frame in 0..<36_000 {
            let before = bulb.brightness
            bulb.move(for: 1.0 / 60)
            XCTAssertGreaterThanOrEqual(bulb.brightness, 1 - AudioAnalyzer.Bulb.deepest)
            if bulb.brightness < before { dips.append(Double(frame) / 60) }
        }
        XCTAssertGreaterThan(dips.count, 20)
        XCTAssertLessThan(dips.count, 300)
        for index in dips.indices.dropLast(3) { XCTAssertGreaterThan(dips[index + 3] - dips[index], 1) }
    }

    func testATonePutsItsBandOnTop() {
        let spectrum = Spectrum()
        for frequency in [110.0, 1_000, 6_000] {
            let sound = (0..<AudioAnalyzer.size).map { Float(0.5 * sin(2 * .pi * frequency * Double($0) / 48_000)) }
            let levels = spectrum.levels(of: sound, sampleRate: 48_000)
            let top = levels.indices.max { levels[$0] < levels[$1] }!
            XCTAssertGreaterThan(levels[top], 0.6)
            // Low bands are narrower than what can be told apart.
            XCTAssertEqual(Double(top), Double(AudioAnalyzer.bands) * log(frequency / 45) / log(16_000 / 45), accuracy: 1.5)
        }
        XCTAssertEqual(spectrum.levels(of: [Float](repeating: 0, count: AudioAnalyzer.size), sampleRate: 48_000).max(), 0)
    }

    func testMetersFollowASongAndFallWhenItStops() throws {
        let songs = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../App/Songs")
        let files = try FileManager.default.contentsOfDirectory(at: songs, includingPropertiesForKeys: nil)
        let url = try XCTUnwrap(files.first { ["xm", "mod"].contains($0.pathExtension) })
        let song = try SongEditor(data: Data(contentsOf: url)).song()
        let analyzer = AudioAnalyzer()
        var date = Date()
        var highest = 0.0
        var block = [Float](repeating: 0, count: 800), other = block
        for _ in 0..<600 {
            song.render(sampleRate: 48_000, left: &block, right: &other, frames: 800)
            date += 1.0 / 60
            analyzer.update(song, isPlaying: true, sampleRate: 48_000, at: date)
            highest = max(highest, analyzer.needles[0].place)
        }
        XCTAssertEqual(analyzer.left.suffix(800), block[...])
        XCTAssertGreaterThan(highest, 0.2)
        XCTAssertGreaterThan(analyzer.caps.max()!, 0.2)
        XCTAssertEqual(analyzer.time, 10, accuracy: 0.1)
        for _ in 0..<240 {
            date += 1.0 / 60
            analyzer.update(song, isPlaying: false, sampleRate: 48_000, at: date)
        }
        XCTAssertEqual(analyzer.needles[0].place, 0, accuracy: 0.001)
        XCTAssertEqual(analyzer.levels.max(), 0)
        XCTAssertEqual(analyzer.time, 10, accuracy: 0.1, "pictures stand still")
    }

    @MainActor
    func testFindsNotesAndTheWayOfASong() {
        let row = "C#5 01 C40 A0F  === .. ... ...  ... 02 ... ...  A-4 0B ... ...  "
        XCTAssertEqual((0..<5).map { NotesView.startsNote(Array(row.utf8), $0 * 16) }, [true, false, false, true, false])
        let page = PatternPage(rows: [row, "... .. ... F06  ... .. ... ...  ", "... .. ... F06  ... .. ... D00  ", "... .. ... ...  ... .. ... E62  "], cellColumns: 16)
        XCTAssertEqual(page.flow, [1: .tempo, 2: .leaves, 3: .leaves])
    }

    func testPicturesWhatIsHeard() throws {
        let editor = SongEditor()
        XCTAssertTrue(editor.setNote(49, instrument: 1, at: .init(row: 4, channel: 1)))
        let song = try editor.song()
        let (seconds, picture) = song.picture()
        XCTAssertEqual(seconds, song.seconds)
        XCTAssertEqual(picture.marks, song.timeline().marks)
        XCTAssertEqual(picture.playing, [1])
        let rows = picture.rows(3..<5, at: 0, in: [1])
        XCTAssertEqual(rows.count, 16)
        XCTAssertEqual(rows[0], 0, "a note before its row")
        XCTAssertEqual(rows[8], 1)
        XCTAssertEqual(picture.rows(-2..<0, at: 9, in: [0, 1]), Data(count: 32), "outside the song")
        XCTAssertNotNil(picture.disc)
        XCTAssertEqual(picture.turn(order: 0, row: 0), 0.5 / Double(picture.marks.count), accuracy: 1e-9)
        for mark in [picture.marks[0], picture.marks[7], picture.marks.last!] {
            XCTAssertEqual(picture.mark(at: picture.turn(order: mark.order, row: mark.row)), mark)
        }
        XCTAssertEqual(picture.mark(at: -0.0001), picture.marks.last, "once around")
        let size = CGSize(width: 300, height: 300)
        XCTAssertEqual(SongDisc.angle(of: CGPoint(x: 150, y: 20), in: size), 0, accuracy: 1e-9)
        XCTAssertEqual(SongDisc.angle(of: CGPoint(x: 280, y: 150), in: size), 0.25, accuracy: 1e-9)
        let wide = CGSize(width: 800, height: 360), top = SongDisc.place(in: wide, showsTop: true)
        XCTAssertGreaterThan(top.middle.y + top.radius, wide.height, "the lower part is not shown")
        XCTAssertGreaterThan(top.middle.y - top.radius, 0)
        XCTAssertEqual(SongDisc.angle(of: CGPoint(x: 400, y: 30), in: wide, showsTop: true), 0, accuracy: 1e-9)
        var grip = DiscGrip(turn: 0.5, at: CGPoint(x: 150, y: 20), in: size)
        grip.move(to: CGPoint(x: 280, y: 150), in: size)
        XCTAssertEqual(grip.turn, 0.25, accuracy: 1e-9)
    }

    @MainActor
    func testTheDiscTurnsEvenly() throws {
        let picture = try SongEditor().song().picture().picture
        let motion = DiscMotion(), length = picture.length(of: 0)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var turns: [Double] = []
        for frame in 0..<240 {
            // Rows are noticed 30 times a second, so not when they start.
            let time = Double(frame) / 60, seen = Double(frame / 2) / 30
            let mark = picture.marks[Int(seen / length)]
            turns.append(motion.turn(picture, order: mark.order, row: mark.row, isPlaying: true, at: start + time))
        }
        let even = 1 / 60 / length / Double(picture.marks.count)
        for (one, next) in zip(turns, turns.dropFirst()).dropFirst(30) { XCTAssertEqual(next - one, even, accuracy: even * 0.4) }
        XCTAssertEqual(turns.last!, 4 / length / Double(picture.marks.count), accuracy: even * 6, "it falls behind")
        let mark = picture.marks[40]
        var end = 0.0
        for frame in 240..<420 { end = motion.turn(picture, order: mark.order, row: mark.row, isPlaying: false, at: start + Double(frame) / 60) }
        XCTAssertEqual(end * Double(picture.marks.count), 40.5, accuracy: 0.6, "it does not come to rest at the row")
    }
}
