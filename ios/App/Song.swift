import Foundation
import RustyTrackerBridge

struct SongError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// One copy of a song and its playback position, owned by the Rust engine.
///
/// `render` belongs to the audio thread and everything else may be called from
/// any thread, which is what the engine's C interface allows.
final class Song: Identifiable, @unchecked Sendable {
    enum State { case playing, ended, failed }

    struct Position: Equatable {
        var order = 0
        var row = 0
        var state = State.playing
    }

    let title: String
    let format: String
    let channels: Int
    let orders: Int
    /// Characters a channel takes in the text of a row.
    let cellColumns: Int
    /// The number of the pattern played at each position.
    let orderPatterns: [Int]

    private let handle: OpaquePointer

    /// Takes over a song made by the engine.
    fileprivate init(handle: OpaquePointer) {
        self.handle = handle
        let info = rt_song_info(handle)
        title = String(cString: rt_song_title(handle)).trimmingCharacters(in: .whitespaces)
        format = info.is_mod != 0 ? "MOD" : "XM"
        channels = Int(info.channels)
        orders = Int(info.orders)
        cellColumns = rt_song_cell_columns(handle)
        orderPatterns = (0..<info.orders).map { Int(rt_song_order_pattern(handle, $0)) }
    }

    deinit { rt_song_free(handle) }

    var position: Position {
        let position = rt_song_position(handle)
        let state: State = switch position.state {
        case RtSongStatePlaying: .playing
        case RtSongStateEnded: .ended
        default: .failed
        }
        return Position(order: Int(position.order), row: Int(position.row), state: state)
    }

    /// The pattern played at `order` as text, one string per row.
    func patternRows(atOrder order: Int) -> [String] {
        guard let order = UInt16(exactly: order) else { return [] }
        var text = [CChar](repeating: 0, count: channels * cellColumns + 1)
        return (0..<rt_song_order_rows(handle, order)).map { row in
            _ = rt_song_row_text(handle, order, row, &text, text.count)
            return text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
    }

    /// Plays on with the cells and samples as they are in `editor` now. False if
    /// more than those was edited, which takes a new song.
    func update(from editor: SongEditor) -> Bool { rt_song_update(handle, editor.handle) }

    /// Silences channels, one bit each.
    /// How long the song plays until it ends or starts over. This takes a while,
    /// and the song must not be updated meanwhile.
    var seconds: Double { rt_song_seconds(handle) }

    /// When a row is played for the first time.
    struct Mark: Equatable, Sendable {
        var seconds: Double
        var order: Int
        var row: Int
    }

    /// As `seconds`, with the time of every row.
    func timeline() -> (seconds: Double, marks: [Mark]) {
        var seconds = 0.0
        let marks = [RtMark](unsafeUninitializedCapacity: 1 << 16) { buffer, count in
            count = rt_song_timeline(handle, buffer.baseAddress!, buffer.count, &seconds)
        }
        return (seconds, marks.map(Mark.init))
    }

    /// What is heard in every row, and how long the song is. This takes a while,
    /// and the song must not be updated meanwhile.
    func picture() -> (seconds: Double, picture: SongPicture) {
        let most = 1 << 16
        let marks = UnsafeMutableBufferPointer<RtMark>.allocate(capacity: most)
        let heard = UnsafeMutableBufferPointer<RtHeard>.allocate(capacity: most * channels)
        defer { marks.deallocate(); heard.deallocate() }
        var seconds = 0.0
        let count = rt_song_picture(handle, marks.baseAddress!, most, heard.baseAddress!, &seconds)
        let cells = Array(UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(heard)[..<(count * channels * SongPicture.cellBytes)]))
        return (seconds, SongPicture(channels: channels, marks: marks[..<count].map(Mark.init), cells: cells))
    }

    /// Where a sample of the song being edited is played now.
    func places(of slot: Int, instrument: Int, in editor: SongEditor) -> [SamplePlace] {
        SamplePlace.read { rt_song_sample_places(handle, editor.handle, instrument - 1, slot, $0, $1) }
    }

    func set(muted: UInt32) { rt_song_set_muted(handle, muted) }

    /// What a channel plays over the next `seconds`, from -1 to 1, or nil if it is silent.
    func scope(_ channel: Int, seconds: Double, points count: Int) -> [Float]? {
        var points = [Float](repeating: 0, count: count)
        return rt_song_scope(handle, UInt16(clamping: channel), seconds, &points, count) ? points : nil
    }

    /// Fills both with the last sound rendered, and returns how many frames there were in all.
    func heard(left: inout [Float], right: inout [Float]) -> UInt64 {
        rt_song_heard(handle, &left, &right, min(left.count, right.count))
    }

    enum Repeat: CaseIterable { case off, song, pattern }

    /// Chooses what follows the last row.
    func set(repeats: Repeat) {
        let mode: RtRepeat = switch repeats {
        case .off: RtRepeatOff
        case .song: RtRepeatSong
        case .pattern: RtRepeatPattern
        }
        rt_song_set_repeat(handle, mode)
    }

    /// Whether surround sound is out of phase between the sides or in the middle.
    func set(surround: Bool) { rt_song_set_surround(handle, surround) }

    func render(sampleRate: UInt32, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        rt_song_render(handle, sampleRate, left, right, frames)
    }
}

/// Where a sample is being played: the frame, frames a second and how loud.
struct SamplePlace {
    let frame: Double
    let speed: Double
    let level: Double

    fileprivate static func read(_ write: (UnsafeMutablePointer<RtPlace>, Int) -> Int) -> [SamplePlace] {
        [RtPlace](unsafeUninitializedCapacity: 32) { buffer, count in count = write(buffer.baseAddress!, buffer.count) }
            .map { SamplePlace(frame: Double($0.frame), speed: Double($0.speed), level: Double($0.level)) }
    }
}

/// Calls an engine function that reports failure through a text buffer.
func withReason<Result>(_ body: (UnsafeMutablePointer<CChar>, Int) -> Result?) throws -> Result {
    var reason = [CChar](repeating: 0, count: 256)
    guard let result = reason.withUnsafeMutableBufferPointer({ body($0.baseAddress!, $0.count) }) else {
        throw SongError(reason: reason.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
    }
    return result
}

/// The song being edited. It is only used from one thread at a time: read in
/// the background, then handed to the main actor for good.
final class SongEditor: @unchecked Sendable {
    struct Cell: Equatable {
        var order = 0
        var row = 0
        var channel = 0
    }

    /// A rectangle of cells in one pattern.
    struct Block: Equatable {
        var order: Int
        var rows: ClosedRange<Int>
        var channels: ClosedRange<Int>
    }

    /// An effect by its XM number: 0-9, then A = 10 up to X = 33.
    struct Effect: Equatable {
        var number: UInt8
        var operand: UInt8
    }

    struct Tempo: Equatable {
        var bpm: Int
        /// Ticks per row.
        var speed: Int
    }

    static let bpms = 32...255
    static let speeds = 1...31
    static let maxVolume = 0x40
    static let noteOff = UInt8(RT_NOTE_OFF)
    static let notes = UInt8(RT_FIRST_NOTE)...UInt8(RT_LAST_NOTE)

    /// Names by instrument number; the first belongs to number 1.
    var instruments: [String] {
        (0..<rt_editor_instrument_count(handle)).map { index in Self.text { rt_editor_instrument_name(handle, index, $0, $1) } }
    }

    let handle: OpaquePointer

    /// A new song with a few instruments and one empty pattern.
    convenience init() { self.init(handle: rt_editor_new()) }

    convenience init(data: Data) throws {
        let handle = try data.withUnsafeBytes { bytes in
            try withReason { rt_editor_open(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, $0, $1) }
        }
        self.init(handle: handle)
    }

    /// Goes on from what `draft` gave.
    convenience init(draft: Data) throws {
        let handle = try draft.withUnsafeBytes { bytes in
            try withReason { rt_editor_open_draft(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, $0, $1) }
        }
        self.init(handle: handle)
    }

    private init(handle: OpaquePointer) { self.handle = handle }

    /// Reads a name from the engine.
    static func text(_ write: (UnsafeMutablePointer<CChar>, Int) -> Void) -> String {
        var text = [CChar](repeating: 0, count: 64)
        return text.withUnsafeMutableBufferPointer { buffer in
            write(buffer.baseAddress!, buffer.count)
            return String(cString: buffer.baseAddress!)
        }.trimmingCharacters(in: .whitespaces)
    }

    deinit { rt_editor_free(handle) }

    /// A copy of the song as it is now, ready to play from a row.
    func song(order: Int = 0, row: Int = 0) throws -> Song {
        Song(handle: try withReason { rt_editor_song(handle, UInt16(clamping: order), UInt16(clamping: row), $0, $1) })
    }

    func previewVoice() -> PreviewVoice { PreviewVoice(handle: rt_preview_new(handle)) }

    func setNote(_ note: UInt8, instrument: Int, at cell: Cell) -> Bool {
        rt_editor_set_note(handle, cell.engineCell, note, UInt8(clamping: instrument))
    }

    func clear(_ cell: Cell) -> Bool { rt_editor_clear_cell(handle, cell.engineCell) }

    func volume(at cell: Cell) -> Int? { effect(at: cell, UInt8(RT_VOLUME_COLUMN), of: UInt8(RT_EFFECT_VOLUME)).map { Int($0.operand) } }
    /// `third` is for the effect that only cells of Impulse Tracker songs have.
    func effect(at cell: Cell, third: Bool = false) -> Effect? { effect(at: cell, Self.column(third)) }
    private static func column(_ third: Bool) -> UInt8 { UInt8(third ? RT_THIRD_EFFECT_COLUMN : RT_EFFECT_COLUMN) }

    /// `nil` clears the volume.
    func set(volume: Int?, at cell: Cell) -> Bool {
        let effect = volume.map { Effect(number: UInt8(RT_EFFECT_VOLUME), operand: UInt8(clamping: $0)) }
        return set(effect, at: cell, UInt8(RT_VOLUME_COLUMN))
    }

    func set(effect: Effect?, at cell: Cell, third: Bool = false) -> Bool { set(effect, at: cell, Self.column(third)) }

    private func effect(at cell: Cell, _ column: UInt8, of number: UInt8? = nil) -> Effect? {
        let effect = rt_editor_effect(handle, cell.engineCell, column)
        guard effect.number != RT_EFFECT_UNKNOWN, effect.number != 0 || effect.operand != 0,
              number == nil || number == effect.number else { return nil }
        return Effect(number: effect.number, operand: effect.operand)
    }

    private func set(_ effect: Effect?, at cell: Cell, _ column: UInt8) -> Bool {
        rt_editor_set_effect(handle, cell.engineCell, column, RtEffect(number: effect?.number ?? 0, operand: effect?.operand ?? 0))
    }

    func set(instrument: Int, at cell: Cell) -> Bool { rt_editor_set_instrument(handle, cell.engineCell, UInt8(clamping: instrument)) }

    func copy(_ block: Block) -> Bool { rt_editor_copy(handle, block.engineBlock) }
    func paste(at cell: Cell) -> Bool { rt_editor_paste(handle, cell.engineCell) }
    func clear(_ block: Block) -> Bool { rt_editor_clear_block(handle, block.engineBlock) }
    func transpose(_ block: Block, by semitones: Int) -> Bool { rt_editor_transpose(handle, block.engineBlock, Int8(clamping: semitones)) }
    /// Moves the notes of one instrument, or of all if it is 0. Returns how many
    /// would leave the range; if there are any, nothing changes.
    func transpose(_ block: Block, wholeSong: Bool, instrument: Int, by semitones: Int) -> (changed: Bool, outside: Int) {
        var outside: UInt32 = 0
        let changed = rt_editor_transpose_area(handle, block.engineBlock, wholeSong, UInt8(clamping: instrument), Int8(clamping: semitones), &outside)
        return (changed, Int(outside))
    }

    func replaceInstrument(_ old: Int, with new: Int, in block: Block, wholeSong: Bool) -> Bool {
        rt_editor_replace_instrument(handle, block.engineBlock, wholeSong, UInt8(clamping: old), UInt8(clamping: new))
    }

    /// Multiplies volumes by percentages that change from row to row.
    func fade(_ block: Block, from: Int, to: Int) -> Bool { rt_editor_fade(handle, block.engineBlock, Float(from), Float(to)) }
    /// Fills in the steps between volumes and between effects of the same kind.
    func fill(_ block: Block) -> Bool { rt_editor_fill(handle, block.engineBlock) }

    /// Spreads the rows of a pattern over twice as many, or keeps every other one.
    func stretch(patternAt order: Int, longer: Bool) -> Bool { rt_editor_stretch(handle, UInt16(clamping: order), longer) }
    func swapChannels(_ first: Int, _ second: Int) -> Bool { rt_editor_swap_channels(handle, UInt16(clamping: first), UInt16(clamping: second)) }

    /// What a song can do without.
    struct Unused: OptionSet {
        let rawValue: UInt8
        static let patterns = Unused(rawValue: UInt8(RT_CLEAN_PATTERNS))
        static let instruments = Unused(rawValue: UInt8(RT_CLEAN_INSTRUMENTS))
        static let samples = Unused(rawValue: UInt8(RT_CLEAN_SAMPLES))
        static let tails = Unused(rawValue: UInt8(RT_CLEAN_TAILS))
        static let sixteenBits = Unused(rawValue: UInt8(RT_CLEAN_SIXTEEN_BITS))
    }

    struct UnusedCount: Equatable {
        var patterns = 0
        var instruments = 0
        var samples = 0
        var tails = 0
        var sixteenBits = 0
        var isEmpty: Bool { self == UnusedCount() }
    }

    func unused(_ parts: Unused) -> UnusedCount {
        let count = rt_editor_count_unused(handle, parts.rawValue)
        return UnusedCount(patterns: Int(count.patterns), instruments: Int(count.instruments), samples: Int(count.samples),
                           tails: Int(count.tails), sixteenBits: Int(count.sixteen_bits))
    }

    func clean(_ parts: Unused) -> Bool { rt_editor_clean(handle, parts.rawValue) }

    func insertRow(at cell: Cell) -> Bool { rt_editor_insert_row(handle, cell.engineCell.order, cell.engineCell.row) }
    func deleteRow(at cell: Cell) -> Bool { rt_editor_delete_row(handle, cell.engineCell.order, cell.engineCell.row) }
    func play(pattern: Int, at order: Int) -> Bool {
        guard let pattern = UInt8(exactly: pattern) else { return false }
        return rt_editor_set_order_pattern(handle, UInt16(clamping: order), pattern)
    }

    /// Adds a position after `order`, with an empty pattern or a copy.
    func addPattern(after order: Int, copying: Bool) -> Bool { rt_editor_add_pattern(handle, UInt16(clamping: order), copying) }
    func repeatPattern(at order: Int) -> Bool { rt_editor_repeat_order(handle, UInt16(clamping: order)) }
    func removePosition(_ order: Int) -> Bool { rt_editor_remove_order(handle, UInt16(clamping: order)) }

    var tempo: Tempo {
        let tempo = rt_editor_tempo(handle)
        return Tempo(bpm: Int(tempo.bpm), speed: Int(tempo.speed))
    }

    /// The position the song goes on from when it repeats.
    var restart: Int { Int(rt_editor_restart(handle)) }

    /// Whether slides are even in pitch, or follow the Amiga.
    var isLinear: Bool { rt_editor_is_linear(handle) }

    func set(title: String, tempo: Tempo, restart: Int, isLinear: Bool) -> Bool {
        rt_editor_set_header(handle, title, RtTempo(bpm: UInt16(clamping: tempo.bpm), speed: UInt16(clamping: tempo.speed)),
                             UInt16(clamping: restart), isLinear)
    }

    static let patternLengths = 1...256
    static let mostChannels = 32

    /// Changes the length of the pattern at `order`, wherever it is played.
    func set(rows: Int, at order: Int) -> Bool { rt_editor_set_rows(handle, UInt16(clamping: order), UInt16(clamping: rows)) }
    func insertChannel(_ channel: Int) -> Bool { rt_editor_insert_channel(handle, UInt16(clamping: channel)) }
    func removeChannel(_ channel: Int) -> Bool { rt_editor_remove_channel(handle, UInt16(clamping: channel)) }

    var canUndo: Bool { rt_editor_can_undo(handle) }
    var canRedo: Bool { rt_editor_can_redo(handle) }
    func undo() -> Bool { rt_editor_undo(handle) }
    func redo() -> Bool { rt_editor_redo(handle) }

    /// Everything there is, with what can be undone. No song format holds that.
    func draft() -> Data {
        var length = 0
        let bytes = rt_editor_write_draft(handle, &length)
        defer { rt_bytes_free(bytes, length) }
        return Data(bytes: bytes, count: length)
    }

    /// The song as a MOD file, and what that cannot hold, a line for each.
    func mod() throws -> (data: Data, losses: String) {
        try file(rt_editor_write_mod)
    }

    /// The same as an XM file.
    func xm() throws -> (data: Data, losses: String) {
        try file(rt_editor_write_xm)
    }

    private typealias Writer = (OpaquePointer, UnsafeMutablePointer<Int>, UnsafeMutablePointer<CChar>, Int,
                                UnsafeMutablePointer<CChar>?, Int) -> UnsafeMutablePointer<UInt8>?

    private func file(_ write: Writer) throws -> (data: Data, losses: String) {
        var length = 0
        var losses = [CChar](repeating: 0, count: 1024)
        let bytes = try withReason { write(handle, &length, &losses, losses.count, $0, $1) }
        defer { rt_bytes_free(bytes, length) }
        return (Data(bytes: bytes, count: length), losses.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
    }
}

/// Single notes, played with the instruments of the song being edited.
///
/// `render` belongs to the audio thread, the rest to the main thread.
final class PreviewVoice: @unchecked Sendable {
    private let handle: OpaquePointer

    fileprivate init(handle: OpaquePointer) { self.handle = handle }

    deinit { rt_preview_free(handle) }

    func play(note: UInt8, instrument: Int) { rt_preview_note(handle, UInt8(clamping: instrument), note) }
    func silence() { rt_preview_note(handle, 0, 0) }

    func places(of slot: Int, instrument: Int, in editor: SongEditor) -> [SamplePlace] {
        SamplePlace.read { rt_preview_sample_places(handle, editor.handle, instrument - 1, slot, $0, $1) }
    }

    func scope(seconds: Double, points count: Int) -> [Float]? {
        var points = [Float](repeating: 0, count: count)
        return rt_preview_scope(handle, seconds, &points, count) ? points : nil
    }

    func render(sampleRate: UInt32, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        rt_preview_render(handle, sampleRate, left, right, frames)
    }
}

private extension SongEditor.Cell {
    var engineCell: RtCell {
        RtCell(order: UInt16(clamping: order), row: UInt16(clamping: row), channel: UInt16(clamping: channel))
    }
}

private extension SongEditor.Block {
    var engineBlock: RtBlock {
        RtBlock(order: UInt16(clamping: order), first_row: UInt16(clamping: rows.lowerBound), last_row: UInt16(clamping: rows.upperBound),
                first_channel: UInt16(clamping: channels.lowerBound), last_channel: UInt16(clamping: channels.upperBound))
    }
}

extension Song.Mark {
    init(_ mark: RtMark) { self.init(seconds: Double(mark.seconds), order: Int(mark.order), row: Int(mark.row)) }
}
