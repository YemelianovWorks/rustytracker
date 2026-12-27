import AVFAudio
import XCTest

final class InstrumentTests: XCTestCase {
    typealias Envelope = SongEditor.Envelope

    /// Half a second at 22050 Hz; the right channel is silent.
    private func stereoFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "My sound \(UUID().uuidString).wav")
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 22_050, AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 16]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 11_025))
        buffer.frameLength = 11_025
        for frame in 0..<11_025 {
            buffer.floatChannelData![0][frame] = frame < 5_000 ? 0.5 : -0.5
            buffer.floatChannelData![1][frame] = 0
        }
        try file.write(from: buffer)
        return url
    }

    func testReadsAStereoFileAsOneChannel() throws {
        let url = try stereoFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let sound = try SampleFile(url: url)
        XCTAssertTrue(sound.name.hasPrefix("My sound"))
        XCTAssertEqual(sound.sampleRate, 22_050)
        XCTAssertEqual(sound.frames.count, 11_025)
        XCTAssertEqual(Double(sound.frames[100]), 8_192, accuracy: 4)
        XCTAssertEqual(Double(sound.frames[11_000]), -8_192, accuracy: 4)
    }

    func testRefusesAFileThatIsNoSound() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "text.wav")
        try Data("no sound".utf8).write(to: url)
        XCTAssertThrowsError(try SampleFile(url: url))
    }

    func testSamplesAndEnvelopesSurviveSaving() throws {
        let editor = SongEditor()
        let new = editor.instruments.count
        XCTAssertTrue(editor.addInstrument())
        XCTAssertNil(editor.sample(0, of: new))
        XCTAssertTrue(editor.load(SampleFile(name: "Tick", frames: [0, 16_384, -16_384, 0], sampleRate: 44_100), into: 0, of: new))
        XCTAssertEqual(editor.instruments[new], "Tick")
        var sample = try XCTUnwrap(editor.sample(0, of: new))
        XCTAssertEqual(sample.length, 4)
        XCTAssertEqual(sample.relativeNote, 29)
        XCTAssertEqual(editor.peaks(0, of: new, in: 0..<4, columns: 2), [0...0.5, -0.5...0])
        sample.loop = .pingPong
        sample.loopRange = 1..<3
        sample.volume = 20
        XCTAssertTrue(editor.set(sample, 0, of: new))

        let envelope = Envelope(points: [.init(tick: 0, value: 64), .init(tick: 20, value: 10), .init(tick: 50, value: 0)], isOn: true, sustain: 1, loop: 0...1)
        XCTAssertTrue(editor.set(envelope, .volume, of: new))
        XCTAssertTrue(editor.set(fadeout: 300, of: new))

        let saved = try SongEditor(data: editor.xm().data)
        XCTAssertEqual(saved.sample(0, of: new), sample)
        XCTAssertEqual(saved.sampleName(0, of: new), "Tick")
        XCTAssertEqual(saved.envelope(.volume, of: new), envelope)
        XCTAssertEqual(saved.envelope(.panning, of: new), Envelope())
        XCTAssertEqual(saved.fadeout(of: new), 300)
    }

    func testAnInstrumentFileBringsEverythingAlong() throws {
        let editor = SongEditor(), other = SongEditor()
        let vibrato = SongEditor.Vibrato(shape: .rampUp, depth: 15, speed: 63, sweep: 255)
        XCTAssertTrue(editor.set(vibrato, of: 2))
        XCTAssertFalse(editor.set(vibrato, of: 2))
        let file = try editor.xi(of: 2)
        XCTAssertTrue(file.starts(with: Data("Extended Instrument: ".utf8)))
        XCTAssertTrue(try other.load(xi: file, into: 0))
        XCTAssertFalse(try other.load(xi: file, into: 0), "already there")
        XCTAssertEqual(other.vibrato(of: 0), vibrato)
        XCTAssertEqual(other.instruments[0], editor.instruments[2])
        XCTAssertEqual(other.sample(0, of: 0), editor.sample(0, of: 2))
        XCTAssertEqual(try SongEditor(data: other.xm().data).vibrato(of: 0), vibrato)
        XCTAssertThrowsError(try other.load(xi: editor.xm().data, into: 0)) { XCTAssertEqual($0.localizedDescription, "This is not an XI instrument.") }
        XCTAssertThrowsError(try other.load(xi: Data(), into: 0))
        XCTAssertThrowsError(try editor.xi(of: 99))
    }

    func testEveryToolChangesASample() throws {
        let url = try stereoFile()
        defer { try? FileManager.default.removeItem(at: url) }
        let sound = try SampleFile(url: url)
        for tool in SongEditor.SampleTool.allCases {
            let editor = SongEditor()
            XCTAssertTrue(editor.load(sound, into: 0, of: 0))
            var sample = try XCTUnwrap(editor.sample(0, of: 0))
            // The equalizer starts at nothing, and a loop is needed to smooth one.
            var places = tool.amounts.map { $0.start }
            if tool == .equalizer { places[0] = -6 }
            if tool == .volume { places[0] = 50 }
            if tool == .smoothLoop {
                sample.loop = .forward
                sample.loopRange = 4_000..<8_000
                XCTAssertTrue(editor.set(sample, 0, of: 0))
            }
            XCTAssertTrue(editor.apply(tool, places, to: 0, of: 0, in: 0..<sample.length), tool.name)
            let length = try XCTUnwrap(editor.sample(0, of: 0)).length
            switch tool {
            case .resample: XCTAssertEqual(length, 5_513)
            case .echo, .reverb: XCTAssertGreaterThan(length, 11_025, tool.name)
            default: XCTAssertEqual(length, 11_025, tool.name)
            }
        }
        let cutoff = SongEditor.SampleTool.lowPass.amounts[0]
        XCTAssertEqual(cutoff.text(0), "20 Hz")
        XCTAssertEqual(cutoff.text(100), "20000 Hz")
    }

    func testPartsAreCopiedToAnotherSample() throws {
        let editor = SongEditor()
        XCTAssertTrue(editor.addInstrument())
        let new = editor.instruments.count - 1
        XCTAssertEqual(editor.copiedFrames, 0)
        for wave in SongEditor.Wave.allCases {
            XCTAssertTrue(editor.make(wave, cycles: 1, in: 0..<64, 0, of: new), wave.name)
        }
        XCTAssertTrue(editor.copy(0..<16, from: 0, of: new))
        XCTAssertEqual(editor.copiedFrames, 16)
        XCTAssertTrue(editor.paste(into: 0..<0, mixing: false, 1, of: new))
        XCTAssertEqual(editor.sample(1, of: new)?.length, 16)
        XCTAssertTrue(editor.paste(into: 64..<64, mixing: false, 0, of: new))
        XCTAssertEqual(editor.sample(0, of: new)?.length, 80)
    }

    func testKeysAreSplitBetweenSamples() throws {
        let editor = SongEditor()
        XCTAssertEqual(SongEditor.describe(keys: editor.keyMap(of: 0)), "Sample 1 from C-0 to B-7")
        XCTAssertTrue(editor.load(SampleFile(name: "High", frames: [1, 2], sampleRate: 8_363), into: 1, of: 0))
        XCTAssertTrue(editor.map(keys: 49...95, to: 1, of: 0))
        XCTAssertFalse(editor.map(keys: 49...95, to: 5, of: 0))
        let saved = try SongEditor(data: editor.xm().data)
        XCTAssertEqual(SongEditor.describe(keys: saved.keyMap(of: 0)), "Sample 1 from C-0 to C-4, sample 2 from C#4 to B-7")
        XCTAssertTrue(saved.removeSample(0, of: 0))
        XCTAssertEqual(saved.keyMap(of: 0), Array(repeating: 1, count: 96))
        XCTAssertTrue(saved.removeSample(1, of: 0))
        XCTAssertEqual(SongEditor.describe(keys: saved.keyMap(of: 0)), "No samples")
    }

    @MainActor
    func testAFileReplacesThePickedInstrument() throws {
        let player = Player()
        player.startNewSong()
        player.instrument = 3
        let name = player.instruments[2], url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).xi")
        defer { try? FileManager.default.removeItem(at: url) }
        try player.xi().write(to: url)
        player.instrument = 1
        try player.loadInstrument(url)
        XCTAssertEqual(player.instruments[0], name)
        player.undo()
        XCTAssertNotEqual(player.instruments[0], name)
        try Data("nothing".utf8).write(to: url)
        XCTAssertThrowsError(try player.loadInstrument(url))
        XCTAssertFalse(player.canUndo)
    }

    func testTheVibratoCurveStartsAsTheEngineDoes() {
        var vibrato = SongEditor.Vibrato(depth: 8, speed: 64)
        XCTAssertEqual(vibrato.bend(atTick: 1), 8, accuracy: 0.001)
        vibrato.sweep = 2
        XCTAssertEqual(vibrato.bend(atTick: 1), 4, accuracy: 0.001)
        vibrato = .init(shape: .rampDown, depth: 8, speed: 64)
        XCTAssertEqual(vibrato.bend(atTick: 1), -4, accuracy: 0.001)
        XCTAssertEqual(vibrato.bend(atTick: 3), 4, accuracy: 0.001)
        XCTAssertEqual(SongEditor.Vibrato(shape: nil, depth: 8, speed: 64).bend(atTick: 1), 0)
    }

    func testEnvelopePointsStayInOrder() {
        var envelope = Envelope(points: [.init(tick: 0, value: 64), .init(tick: 20, value: 10), .init(tick: 50, value: 0)], isOn: true, sustain: 1, loop: 1...2)
        envelope.move(1, to: .init(tick: 90, value: 99))
        XCTAssertEqual(envelope.points[1], .init(tick: 49, value: 64))
        envelope.move(0, to: .init(tick: 9, value: -5))
        XCTAssertEqual(envelope.points[0], .init(tick: 0, value: 0))
        XCTAssertEqual(envelope.add(.init(tick: 10, value: 5)), 1)
        XCTAssertNil(envelope.add(.init(tick: 10, value: 7)))
        XCTAssertEqual(envelope.sustain, 2)
        XCTAssertEqual(envelope.loop, 2...3)
        envelope.remove(0)
        XCTAssertEqual(envelope.points[0], .init(tick: 0, value: 5))
        XCTAssertEqual(envelope.sustain, 1)
        envelope.remove(1)
        XCTAssertNil(envelope.sustain)
        XCTAssertNil(envelope.loop)
        envelope.remove(0)
        envelope.remove(0)
        XCTAssertFalse(envelope.isOn)
        for tick in 0..<Envelope.maxPoints { XCTAssertNotNil(envelope.add(.init(tick: tick, value: 1))) }
        XCTAssertNil(envelope.add(.init(tick: 99, value: 1)))
    }

    @MainActor
    func testInstrumentsChangeWhileTheSongPlays() throws {
        let player = Player()
        player.startNewSong()
        player.enter(note: 49)
        player.moveCursor(order: 0, row: 0)
        player.play()
        XCTAssertTrue(player.isPlaying)

        player.editInstrument { $0.change(0, of: $1, .reverse, in: 0..<64) }
        XCTAssertTrue(player.isPlaying)
        player.editInstrument { $0.set(Envelope(points: [.init(tick: 0, value: 30)], isOn: true), .volume, of: $1) }
        XCTAssertTrue(player.isPlaying, "goes on after a new envelope")
        let count = player.instruments.count
        player.addInstrument()
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.instrument, count + 1)
        player.editInstrument { $0.renameInstrument($1, to: "Mine") }
        XCTAssertEqual(player.instruments.last, "Mine")

        player.undo()
        player.undo()
        XCTAssertEqual(player.instruments.count, count)
        XCTAssertEqual(player.instrument, count, "the picked instrument is gone")
        player.pause()
        XCTAssertNil(player.errorMessage)
    }

    func testANewSampleIsHeardAtTheNextKey() throws {
        let editor = SongEditor()
        func loudness() -> Float {
            let voice = editor.previewVoice()
            voice.play(note: 49, instrument: 1)
            var left = [Float](repeating: 0, count: 4_800), right = left
            voice.render(sampleRate: 48_000, left: &left, right: &right, frames: left.count)
            return left.map(abs).max() ?? 0
        }
        XCTAssertGreaterThan(loudness(), 0)
        XCTAssertTrue(editor.change(0, of: 0, .silence, in: 0..<64))
        XCTAssertEqual(loudness(), 0)
    }
}
