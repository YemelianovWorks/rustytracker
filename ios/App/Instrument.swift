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

    enum EnvelopeKind: Hashable { case volume, panning }

    static let sampleSlots = Int(RT_SAMPLE_SLOTS)
    static let fadeoutAtOnce = Int(RT_FADEOUT_AT_ONCE)

    func addInstrument() -> Bool { rt_editor_add_instrument(handle) }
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
