import Foundation
import RustyTrackerBridge

/// The parts of an instrument. Instruments and sample slots count from 0 here.
extension SongEditor {
    struct Sample: Equatable {
        enum Loop: UInt8, CaseIterable { case none, forward, pingPong }

        var length = 0
        var loop = Loop.none
        /// The frames that repeat, empty without a loop.
        var loopRange = 0..<0
        var volume = SongEditor.maxVolume
        var panning = 128
        /// In 128ths of a semitone.
        var finetune = 0
        var relativeNote = 0
    }

    enum SampleChange: UInt8 { case crop, cut, reverse, normalize, fadeIn, fadeOut, silence }

    /// A tool with amounts to set before it changes a sample.
    enum SampleTool: UInt8, CaseIterable, Identifiable {
        case volume, lowPass, highPass, equalizer, echo, reverb, distortion, center, resample, smoothLoop

        struct Amount {
            let name: String
            let range: ClosedRange<Int>
            let start: Int
            var text: (Int) -> String = { "\($0)" }
            /// What the engine gets for a place on the slider.
            var value: (Int) -> Float = { Float($0) }
        }

        var id: Self { self }

        var name: String {
            switch self {
            case .volume: "Volume"
            case .lowPass: "Low-pass filter"
            case .highPass: "High-pass filter"
            case .equalizer: "Equalizer"
            case .echo: "Echo"
            case .reverb: "Reverb"
            case .distortion: "Distortion"
            case .center: "Center the wave"
            case .resample: "Resample"
            case .smoothLoop: "Smooth the loop"
            }
        }

        /// Empty if the tool needs no questions.
        var amounts: [Amount] {
            let percent = { (value: Int) in "\(value)%" }
            let decibels = { (value: Int) in String(format: "%+d dB", value) }
            return switch self {
            case .volume: [Amount(name: "Volume", range: 0...400, start: 100, text: percent)]
            case .lowPass: [Self.cutoff(start: 60)]
            case .highPass: [Self.cutoff(start: 30)]
            case .equalizer: ["Low", "Middle", "High"].map { Amount(name: $0, range: -18...18, start: 0, text: decibels) }
            case .echo: [Amount(name: "Delay", range: 10...1_000, start: 200, text: { "\($0) ms" }),
                         Amount(name: "Repeat", range: 0...90, start: 50, text: percent)]
            case .reverb: [Amount(name: "Size", range: 0...100, start: 50, text: percent), Amount(name: "Mix", range: 0...100, start: 30, text: percent)]
            case .distortion: [Amount(name: "Gain", range: 1...50, start: 5, text: { "×\($0)" })]
            case .resample: [Amount(name: "Length", range: 10...400, start: 50, text: percent, value: { Float($0) / 100 })]
            case .center, .smoothLoop: []
            }
        }

        /// A frequency from 20 Hz to 20 kHz, in even steps to the ear.
        private static func cutoff(start: Int) -> Amount {
            let hertz = { (place: Int) in 20 * pow(1_000, Float(place) / 100) }
            return Amount(name: "Cutoff", range: 0...100, start: start, text: { "\(Int(hertz($0).rounded())) Hz" }, value: hertz)
        }
    }

    enum Wave: UInt8, CaseIterable {
        case sine, triangle, saw, square, noise

        var name: String { "\(self)".capitalized }
    }

    struct Envelope: Equatable {
        struct Point: Equatable {
            var tick: Int
            var value: Int
        }

        static let maxValue = 64
        static let maxPoints = Int(RT_ENVELOPE_POINTS)

        var points: [Point] = []
        var isOn = false
        /// The point a note waits at until its key is let go.
        var sustain: Int?
        /// The first and last point that repeat.
        var loop: ClosedRange<Int>?
    }

    /// Moves the pitch of every note up and down.
    struct Vibrato: Equatable {
        enum Shape: UInt8 { case sine, square, rampDown, rampUp }

        /// `nil` in songs with a number that stands for no shape.
        var shape: Shape? = .sine
        var depth = 0
        /// In 256ths of a wave per tick.
        var speed = 0
        /// Ticks until it is at its full depth.
        var sweep = 0

        var isOn: Bool { shape != nil && depth > 0 && speed > 0 }

        /// How far the pitch is above that of the note, up to `depth`.
        func bend(atTick tick: Double) -> Double {
            guard isOn, let shape else { return 0 }
            let phase = (tick * Double(speed) / 256).truncatingRemainder(dividingBy: 1)
            let level = switch shape {
            case .sine: sin(phase * 2 * .pi)
            case .square: phase < 0.5 ? -1.0 : 1.0
            case .rampDown: phase < 0.5 ? -2 * phase : 2 - 2 * phase
            case .rampUp: phase < 0.5 ? 2 * phase : 2 * phase - 2
            }
            return level * Double(depth) * (sweep > 0 ? min(tick / Double(sweep), 1) : 1)
        }
    }

    enum EnvelopeKind: Hashable { case volume, panning }

    static let sampleSlots = Int(RT_SAMPLE_SLOTS)
    static let fadeoutAtOnce = Int(RT_FADEOUT_AT_ONCE)

    func addInstrument() -> Bool { rt_editor_add_instrument(handle) }
    /// Adds a copy after the last instrument.
    func duplicateInstrument(_ index: Int) -> Bool { rt_editor_duplicate_instrument(handle, index) }
    /// Swaps two numbers in the list and in the cells, so the song sounds the same.
    func swapInstruments(_ first: Int, _ second: Int) -> Bool { rt_editor_swap_instruments(handle, first, second) }
    func deleteInstrument(_ index: Int) -> Bool { rt_editor_delete_instrument(handle, index) }
    func renameInstrument(_ index: Int, to name: String) -> Bool { rt_editor_rename_instrument(handle, index, name) }

    /// `nil` if the slot is empty.
    func sample(_ slot: Int, of instrument: Int) -> Sample? {
        let sample = rt_editor_sample(handle, instrument, slot)
        guard sample.length > 0 else { return nil }
        return Sample(length: Int(sample.length), loop: .init(rawValue: sample.loop_kind) ?? .none,
                      loopRange: Int(sample.loop_start)..<Int(sample.loop_start) + Int(sample.loop_length),
                      volume: Int(sample.volume), panning: Int(sample.panning),
                      finetune: Int(sample.finetune), relativeNote: Int(sample.relative_note))
    }

    func sampleName(_ slot: Int, of instrument: Int) -> String {
        Self.text { rt_editor_sample_name(handle, instrument, slot, $0, $1) }
    }

    /// The lowest and highest value in each of `columns` parts of `range`.
    func peaks(_ slot: Int, of instrument: Int, in range: Range<Int>, columns: Int) -> [ClosedRange<Float>] {
        guard columns > 0 else { return [] }
        var peaks = [Float](repeating: 0, count: columns * 2)
        rt_editor_sample_peaks(handle, instrument, slot, UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound), &peaks, columns)
        return (0..<columns).map { peaks[$0 * 2]...peaks[$0 * 2 + 1] }
    }

    func set(_ sample: Sample, _ slot: Int, of instrument: Int) -> Bool {
        rt_editor_set_sample(handle, instrument, slot, RtSample(
            length: 0, loop_start: UInt32(clamping: sample.loopRange.lowerBound), loop_length: UInt32(clamping: sample.loopRange.count),
            loop_kind: sample.loop.rawValue, volume: UInt8(clamping: sample.volume), panning: UInt8(clamping: sample.panning),
            finetune: Int8(clamping: sample.finetune), relative_note: Int8(clamping: sample.relativeNote)))
    }

    func change(_ slot: Int, of instrument: Int, _ change: SampleChange, in range: Range<Int>) -> Bool {
        rt_editor_change_sample(handle, instrument, slot, change.rawValue, UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound))
    }

    /// Applies a tool with its amounts as places on their sliders.
    func apply(_ tool: SampleTool, _ places: [Int], to slot: Int, of instrument: Int, in range: Range<Int>) -> Bool {
        var amounts = zip(tool.amounts, places).map { $0.value($1) }
        amounts += [Float](repeating: 0, count: 3 - amounts.count)
        return rt_editor_apply_tool(handle, instrument, slot, tool.rawValue, UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound),
                                    amounts[0], amounts[1], amounts[2])
    }

    func copy(_ range: Range<Int>, from slot: Int, of instrument: Int) -> Bool {
        rt_editor_copy_frames(handle, instrument, slot, UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound))
    }

    /// Puts the copied frames in place of a range, or mixes them in from its start.
    func paste(into range: Range<Int>, mixing: Bool, _ slot: Int, of instrument: Int) -> Bool {
        rt_editor_paste_frames(handle, instrument, slot, UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound), mixing)
    }

    var copiedFrames: Int { rt_editor_copied_frames(handle) }

    /// Fills a range with a wave, or makes a sample that long in an empty slot.
    func make(_ wave: Wave, cycles: Int, in range: Range<Int>, _ slot: Int, of instrument: Int) -> Bool {
        rt_editor_make_wave(handle, instrument, slot, wave.rawValue, Float(cycles), UInt32(clamping: range.lowerBound), UInt32(clamping: range.upperBound))
    }

    func load(_ sound: SampleFile, into slot: Int, of instrument: Int) -> Bool {
        rt_editor_load_sample(handle, instrument, slot, sound.frames, sound.frames.count, sound.sampleRate, sound.name)
    }

    func envelope(_ kind: EnvelopeKind, of instrument: Int) -> Envelope {
        var envelope = rt_editor_envelope(handle, instrument, kind == .panning)
        let points = withUnsafeBytes(of: &envelope.points) { bytes in
            bytes.bindMemory(to: RtEnvelopePoint.self).prefix(Int(envelope.count)).map { Envelope.Point(tick: Int($0.tick), value: Int($0.value)) }
        }
        let flags = Int32(envelope.flags)
        let loops = flags & RT_ENVELOPE_LOOP != 0 && envelope.loop_start <= envelope.loop_end && envelope.loop_end < envelope.count
        return Envelope(points: points, isOn: flags & RT_ENVELOPE_ON != 0,
                        sustain: flags & RT_ENVELOPE_SUSTAIN != 0 && envelope.sustain < envelope.count ? Int(envelope.sustain) : nil,
                        loop: loops ? Int(envelope.loop_start)...Int(envelope.loop_end) : nil)
    }

    func set(_ envelope: Envelope, _ kind: EnvelopeKind, of instrument: Int) -> Bool {
        var new = RtEnvelope()
        withUnsafeMutableBytes(of: &new.points) { bytes in
            for (place, point) in zip(bytes.bindMemory(to: RtEnvelopePoint.self).indices, envelope.points) {
                bytes.bindMemory(to: RtEnvelopePoint.self)[place] = RtEnvelopePoint(tick: UInt16(clamping: point.tick), value: UInt16(clamping: point.value))
            }
        }
        new.count = UInt8(clamping: envelope.points.count)
        new.sustain = UInt8(clamping: envelope.sustain ?? 0)
        new.loop_start = UInt8(clamping: envelope.loop?.lowerBound ?? 0)
        new.loop_end = UInt8(clamping: envelope.loop?.upperBound ?? 0)
        new.flags = UInt8((envelope.isOn ? RT_ENVELOPE_ON : 0) | (envelope.sustain == nil ? 0 : RT_ENVELOPE_SUSTAIN) | (envelope.loop == nil ? 0 : RT_ENVELOPE_LOOP))
        return rt_editor_set_envelope(handle, instrument, kind == .panning, new)
    }

    static let keys = Int(RT_KEYS)

    /// The slot of the sample that each key plays, from C-0.
    func keyMap(of instrument: Int) -> [Int?] {
        var slots = [UInt8](repeating: 0, count: Self.keys)
        rt_editor_key_map(handle, instrument, &slots)
        return slots.map { $0 == RT_NO_SAMPLE ? nil : Int($0) }
    }

    func map(keys: ClosedRange<Int>, to slot: Int, of instrument: Int) -> Bool {
        rt_editor_map_keys(handle, instrument, keys.lowerBound, keys.upperBound + 1, slot)
    }

    /// The keys of the sample go to the first one that is left.
    func removeSample(_ slot: Int, of instrument: Int) -> Bool { rt_editor_remove_sample(handle, instrument, slot) }

    /// A key map in words, such as "Sample 1 from C-0 to B-3, sample 2 from C-4 to B-7".
    static func describe(keys: [Int?]) -> String {
        let names = ["C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-"]
        func name(_ key: Int) -> String { "\(names[key % 12])\(key / 12)" }
        var parts: [String] = [], start = 0
        while start < keys.count {
            let end = keys[start...].firstIndex { $0 != keys[start] } ?? keys.count
            if let sample = keys[start] { parts.append("sample \(sample + 1) from \(name(start)) to \(name(end - 1))") }
            start = end
        }
        guard let first = parts.first else { return "No samples" }
        return ([first.prefix(1).uppercased() + first.dropFirst()] + parts.dropFirst()).joined(separator: ", ")
    }

    func vibrato(of instrument: Int) -> Vibrato {
        let vibrato = rt_editor_vibrato(handle, instrument)
        return Vibrato(shape: .init(rawValue: vibrato.waveform), depth: Int(vibrato.depth), speed: Int(vibrato.rate), sweep: Int(vibrato.sweep))
    }

    func set(_ vibrato: Vibrato, of instrument: Int) -> Bool {
        rt_editor_set_vibrato(handle, instrument, RtVibrato(
            waveform: (vibrato.shape ?? .sine).rawValue, sweep: UInt8(clamping: vibrato.sweep),
            depth: UInt8(clamping: vibrato.depth), rate: UInt8(clamping: vibrato.speed)))
    }

    /// Puts the instrument of an XI file in place of another. False if they are the same.
    func load(xi: Data, into instrument: Int) throws -> Bool {
        var reason = [CChar](repeating: 0, count: 256)
        let changed = xi.withUnsafeBytes { bytes in
            rt_editor_load_instrument(handle, instrument, bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &reason, reason.count)
        }
        if !changed, reason[0] != 0 {
            throw SongError(reason: reason.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        return changed
    }

    func xi(of instrument: Int) throws -> Data {
        var length = 0
        let bytes = try withReason { rt_editor_write_instrument(handle, instrument, &length, $0, $1) }
        defer { rt_bytes_free(bytes, length) }
        return Data(bytes: bytes, count: length)
    }

    func fadeout(of instrument: Int) -> Int { Int(rt_editor_fadeout(handle, instrument)) }
    func set(fadeout: Int, of instrument: Int) -> Bool { rt_editor_set_fadeout(handle, instrument, UInt16(clamping: fadeout)) }
}

extension SongEditor.Envelope {
    /// Moves a point, keeping it between its neighbours. The first stays at the start.
    mutating func move(_ index: Int, to point: Point) {
        let earliest = index == 0 ? 0 : points[index - 1].tick + 1
        let latest = index == 0 ? 0 : index + 1 < points.count ? points[index + 1].tick - 1 : 0xffff
        points[index] = Point(tick: min(max(point.tick, earliest), max(earliest, latest)), value: min(max(point.value, 0), Self.maxValue))
    }

    /// Adds a point in its place in time and returns its number, or nil if there is no room.
    mutating func add(_ point: Point) -> Int? {
        guard points.count < Self.maxPoints, !points.contains(where: { $0.tick == point.tick }) else { return nil }
        let index = points.firstIndex { $0.tick > point.tick } ?? points.count
        points.insert(point, at: index)
        func shifted(_ old: Int) -> Int { old >= index ? old + 1 : old }
        sustain = sustain.map(shifted)
        loop = loop.map { shifted($0.lowerBound)...shifted($0.upperBound) }
        return index
    }

    /// Removes a point, and the sustain or loop that stood on it.
    mutating func remove(_ index: Int) {
        points.remove(at: index)
        func shifted(_ old: Int) -> Int { old > index ? old - 1 : old }
        sustain = sustain == index ? nil : sustain.map(shifted)
        loop = loop.flatMap { $0.lowerBound == index || $0.upperBound == index ? nil : shifted($0.lowerBound)...shifted($0.upperBound) }
        if index == 0, let first = points.first { points[0] = Point(tick: 0, value: first.value) }
        if points.isEmpty { isOn = false }
    }
}
