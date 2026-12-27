import AVFAudio
import Observation

@MainActor
@Observable
final class Player {
    private(set) var song: Song?
    private(set) var isPlaying = false
    /// Whether a single note sounds, or did a moment ago.
    private(set) var isPreviewing = false
    @ObservationIgnored private var previewEnd: Task<Void, Never>?
    /// The pattern on screen: the one being played, or the one at the cursor.
    private(set) var pattern = PatternPage(rows: [], cellColumns: PatternPage.leastColumns)
    /// The selected cell. It follows the song while it plays.
    private(set) var cursor = SongEditor.Cell()
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var hasUnsavedChanges = false
    private(set) var instruments: [String] = []
    /// Counts the edits, so that views read the editor again after each.
    private(set) var edits = 0
    private(set) var fileName = ""
    /// Frames a second of the sound being played.
    @ObservationIgnored private(set) var sampleRate = 48_000.0
    /// Counts the songs opened.
    private(set) var opened = 0
    /// Called instead of stopping when a song has ended or cannot be played on.
    /// The audio engine keeps running, silently.
    @ObservationIgnored var onEnd: (() -> Void)?
    /// How loud everything is, for fading out. Not saved with the song.
    @ObservationIgnored var loudness: Float = 1 {
        didSet { if loudness != oldValue { Sound.apply(to: engine, volume: loudness) } }
    }
    var instrument = 1
    /// The part of the selected cell the cursor stands on.
    var field = CellField.note
    /// Rows to move down after something was entered.
    var step = 1
    private(set) var canPaste = false
    /// Silenced channels, one bit each.
    private(set) var muted: UInt32 = 0 { didSet { song?.set(muted: muted) } }
    /// What follows the last row. It stays set when another song is opened.
    /// One speaker plays surround sound only when it is off.
    static let surroundKey = "playsSurround"
    var playsSurround = UserDefaults.standard.object(forKey: Player.surroundKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(playsSurround, forKey: Player.surroundKey)
            song?.set(surround: playsSurround)
        }
    }
    var repeats = Song.Repeat.off { didSet { song?.set(repeats: repeats) } }
    private var mark: Mark?
    /// While the song plays, keys write notes as they go down and note offs as
    /// they come up.
    var recordsNoteOffs = UserDefaults.standard.bool(forKey: "recordsNoteOffs") {
        didSet { UserDefaults.standard.set(recordsNoteOffs, forKey: "recordsNoteOffs") }
    }
    /// Where the held key wrote its note.
    @ObservationIgnored private var held: SongEditor.Cell?
    @ObservationIgnored private var wroteOnPress = false
    var errorMessage: String?

    @ObservationIgnored private var editor: SongEditor?
    @ObservationIgnored private var preview: NotePreview?
    @ObservationIgnored private let draft: Draft?
    @ObservationIgnored private var draftTask: Task<Void, Never>?
    /// The song must be made again before it plays: it was edited, or the
    /// cursor was moved away from where playback stopped.
    @ObservationIgnored private var songIsStale = false
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var node: AVAudioSourceNode?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    /// Picks up the changes left in `draft` when the app was last closed.
    init(draft: Draft? = nil) {
        self.draft = draft
        observe(AVAudioSession.interruptionNotification) { player, info in
            player.interrupted(info)
        }
        observe(AVAudioSession.routeChangeNotification) { player, info in
            // Headphones were unplugged: do not carry on through the speaker.
            if info.routeChange == .oldDeviceUnavailable { player.pause() }
        }
        observe(.AVAudioEngineConfigurationChange) { player, _ in
            // The system stops the engine when the output device changes.
            if player.isPlaying, !player.engine.isRunning { player.play() }
        }
        restoreDraft()
    }

    /// Reads a file picked by the user. A bad file leaves the current song alone.
    func open(_ url: URL) async {
        do {
            let (editor, song) = try await Task.detached {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let editor = try SongEditor(data: Data(contentsOf: url))
                return (editor, try editor.song())
            }.value
            play(editor, song, named: url.deletingPathExtension().lastPathComponent)
        } catch {
            errorMessage = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Replaces the song that is open, with any changes to it.
    func play(_ editor: SongEditor, _ song: Song, named name: String) {
        discardDraft()
        show(editor, song, named: name)
        play()
    }

    /// Starts an empty song.
    func startNewSong() {
        do {
            let editor = SongEditor()
            let song = try editor.song()
            discardDraft()
            show(editor, song, named: "New song")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func show(_ editor: SongEditor, _ song: Song, named name: String) {
        self.editor = editor
        opened += 1
        dropPreview()
        fileName = name
        instruments = editor.instruments
        instrument = 1
        hasUnsavedChanges = false
        canUndo = false
        canRedo = false
        cursor = SongEditor.Cell()
        field = .note
        mark = nil
        canPaste = false
        muted = 0
        use(song)
        showPattern()
    }

    func play() {
        guard let editor else { return }
        preview?.stop()
        do {
            if songIsStale { use(try editor.song(order: cursor.order, row: cursor.row)) }
            guard let song else { return }
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            if node == nil { connect(song) }
            Sound.apply(to: engine, volume: loudness)
            try engine.start()
            isPlaying = true
        } catch {
            isPlaying = false
            errorMessage = "Audio could not start: \(error.localizedDescription)"
        }
    }

    func pause() {
        guard isPlaying else { return }
        engine.pause()
        isPlaying = false
        refresh()
    }

    /// Stops and goes back to the start of the song, or of the repeated pattern.
    func stop() {
        guard let editor else { return }
        do {
            let order = repeats == .pattern ? cursor.order : 0
            use(try editor.song(order: order))
            moveCursor(order: order, row: 0)
            songIsStale = false
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Called at the display's pace while a song plays.
    func refresh() {
        guard let song, !songIsStale else { return }
        let now = song.position
        if now.order != cursor.order || now.row != cursor.row {
            let newPattern = now.order != cursor.order
            if newPattern { mark = nil }
            cursor.order = now.order
            cursor.row = now.row
            if newPattern { showPattern() }
        }
        guard isPlaying else { return }
        switch now.state {
        case .playing: break
        case _ where onEnd != nil: onEnd?()
        case .ended: stop()
        case .failed:
            stop()
            errorMessage = "Playback stopped: the song has something the engine cannot play."
        }
    }

    // MARK: Moving around

    var orderPatterns: [Int] { song?.orderPatterns ?? [] }

    func instrumentLabel(_ number: Int) -> String {
        String(format: "%02X ", number) + (instruments.indices.contains(number - 1) ? instruments[number - 1] : "")
    }

    /// Goes to a position, and plays on from there if the song is playing.
    func jump(to order: Int) {
        let wasPlaying = isPlaying
        pause()
        moveCursor(order: order, row: 0)
        if wasPlaying { play() }
    }

    /// Goes to a row, and plays on from there if the song is playing.
    func jump(to mark: Song.Mark) {
        let wasPlaying = isPlaying
        pause()
        moveCursor(order: mark.order, row: mark.row)
        if wasPlaying { play() }
    }

    /// Where a sample of the picked instrument is being played.
    func places(of slot: Int) -> [SamplePlace] {
        guard let editor else { return [] }
        return (isPlaying ? song?.places(of: slot, instrument: instrument, in: editor) ?? [] : [])
            + (isPreviewing ? preview?.voice.places(of: slot, instrument: instrument, in: editor) ?? [] : [])
    }

    /// What the note played by itself looks like.
    func previewScope(seconds: Double, points: Int) -> [Float]? { isPreviewing ? preview?.voice.scope(seconds: seconds, points: points) : nil }

    /// Moves through the parts of a cell and on to the next channel.
    func moveField(by offset: Int) {
        guard let song else { return }
        let count = pattern.fields.count
        let place = min(max(cursor.channel * count + field.rawValue + offset, 0), song.channels * count - 1)
        field = CellField(rawValue: place % count) ?? .note
        moveCursor(channel: place / count)
    }

    /// Selects a cell, keeping within the song. While the song plays, it leads
    /// and only the channel can be picked.
    func moveCursor(order: Int? = nil, row: Int? = nil, channel: Int? = nil) {
        guard let song else { return }
        guard !isPlaying else {
            cursor.channel = min(max(channel ?? cursor.channel, 0), song.channels - 1)
            return
        }
        let old = cursor
        cursor.order = min(max(order ?? cursor.order, 0), song.orders - 1)
        if cursor.order != old.order { mark = nil; showPattern() }
        cursor.row = min(max(row ?? cursor.row, 0), max(pattern.rows.count - 1, 0))
        cursor.channel = min(max(channel ?? cursor.channel, 0), song.channels - 1)
        if cursor.order != old.order || cursor.row != old.row { songIsStale = true }
    }

    // MARK: Muting

    func isMuted(_ channel: Int) -> Bool { muted & 1 << channel != 0 }
    func toggleMute(_ channel: Int) { muted ^= 1 << channel }
    func solo(_ channel: Int) { muted = ~(1 << channel) }
    func unmuteAll() { muted = 0 }

    // MARK: Editing

    /// Sounds a note for as long as its key is held.
    func press(note: UInt8) {
        guard let editor else { return }
        held = nil
        if isPlaying, recordsNoteOffs {
            refresh()
            held = cursor
            edit { $0.setNote(note, instrument: instrument, at: cursor) }
        }
        wroteOnPress = held != nil
        if preview == nil { preview = NotePreview(voice: editor.previewVoice()) }
        // The note is still entered if it cannot be heard, for example during a call.
        previewEnd?.cancel()
        if (try? preview?.press(note: note, instrument: instrument)) != nil { isPreviewing = true }
    }

    func letGo() {
        preview?.letGo()
        previewEnd = Task { [weak self] in
            // The shortest note, and time for what it drew to fade.
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.isPreviewing = false }
        }
        guard let start = held else { return }
        held = nil
        guard isPlaying else { return }
        refresh()
        // A note let go in the row it is in would be written over.
        var end = cursor
        end.channel = start.channel
        if end != start { edit { $0.setNote(SongEditor.noteOff, instrument: 0, at: end) } }
    }

    /// Silences the held note. The next one is made with the instruments as they are then.
    private func dropPreview() {
        preview?.stop()
        preview = nil
    }

    // MARK: Instruments

    /// Looks something up about the picked instrument. The editor is not observed, the count is.
    func read<Value>(_ body: (SongEditor, Int) -> Value) -> Value? {
        _ = edits
        return editor.map { body($0, instrument - 1) }
    }

    /// The slots of the picked instrument that hold a sample.
    var sampleSlots: [Int] {
        read { editor, instrument in (0..<SongEditor.sampleSlots).filter { editor.sample($0, of: instrument) != nil } } ?? []
    }

    /// Changes the picked instrument.
    func editInstrument(_ change: (SongEditor, Int) -> Bool) {
        edit(changesInstruments: true) { change($0, instrument - 1) }
    }

    func duplicateInstrument() {
        let count = instruments.count
        edit(changesInstruments: true) { $0.duplicateInstrument(instrument - 1) }
        if instruments.count > count { instrument = instruments.count }
    }

    /// Gives the picked instrument another number, and that one's to it.
    func swapInstrument(with other: Int) {
        var changed = false
        edit(changesInstruments: true) {
            changed = $0.swapInstruments(instrument - 1, other - 1)
            return changed
        }
        if changed { instrument = other }
    }

    func addInstrument() {
        let count = instruments.count
        edit(changesInstruments: true) { $0.addInstrument() }
        if instruments.count > count { instrument = instruments.count }
    }

    /// Puts the instrument of an XI file in place of the picked one.
    func loadInstrument(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        var problem: Error?
        editInstrument { editor, instrument in
            do { return try editor.load(xi: data, into: instrument) } catch { problem = error }
            return false
        }
        if let problem { throw problem }
    }

    /// The picked instrument as an XI file.
    func xi() throws -> Data { try editor?.xi(of: instrument - 1) ?? Data() }

    /// Stops everything that sounds, before the microphone is used.
    func silence() {
        pause()
        dropPreview()
    }

    /// Writes a note and moves on. While the song plays, the note goes where the
    /// song is.
    func enter(note: UInt8) {
        // The key wrote its note when it went down.
        if wroteOnPress, note != SongEditor.noteOff {
            wroteOnPress = false
            return
        }
        if isPlaying { refresh() }
        edit { $0.setNote(note, instrument: instrument, at: cursor) }
        moveCursor(row: cursor.row + step)
    }

    /// Picks an instrument, and gives it to the cell if there is a note.
    func enter(instrument number: Int) {
        instrument = number
        guard let song, let row = song.patternRows(atOrder: cursor.order).dropFirst(cursor.row).first else { return }
        let cell = row.dropFirst(cursor.channel * song.cellColumns)
        guard !cell.hasPrefix("..."), !cell.hasPrefix("===") else { return }
        edit { $0.set(instrument: number, at: cursor) }
    }

    /// Empties the volume or effect under the cursor, or else the whole cell.
    func erase() {
        switch field {
        case .note, .instrument: edit { $0.clear(cursor) }
        case .volume: set(volume: nil)
        case .effect, .third: set(effect: nil)
        }
        moveCursor(row: cursor.row + step)
    }

    // MARK: Blocks

    private struct Mark {
        var start: SongEditor.Cell
        /// Nil while the block reaches to the cursor.
        var end: SongEditor.Cell?
    }

    enum Area: String, CaseIterable {
        case block = "Block", channel = "Channel", pattern = "Pattern", song = "Song"
    }

    var block: SongEditor.Block? {
        guard let mark else { return nil }
        let end = mark.end ?? cursor
        return .init(order: mark.start.order,
                     rows: min(mark.start.row, end.row)...max(mark.start.row, end.row),
                     channels: min(mark.start.channel, end.channel)...max(mark.start.channel, end.channel))
    }

    func startBlock() { mark = Mark(start: cursor) }
    func unmark() { mark = nil }

    func mark(_ area: Area) {
        guard area != .block, let block = cells(of: area) else { return }
        mark = Mark(start: .init(order: block.order, row: block.rows.lowerBound, channel: block.channels.lowerBound),
                    end: .init(order: block.order, row: block.rows.upperBound, channel: block.channels.upperBound))
    }

    /// The cells of an area in the pattern on screen.
    private func cells(of area: Area) -> SongEditor.Block? {
        guard area != .block else { return block }
        guard let song else { return nil }
        return .init(order: cursor.order, rows: 0...max(pattern.rows.count - 1, 0),
                     channels: area == .channel ? cursor.channel...cursor.channel : 0...max(song.channels - 1, 0))
    }

    // MARK: Tools

    /// Moves notes and says what went wrong, if anything did.
    func transpose(_ area: Area, instrument: Int, by semitones: Int) -> String? {
        guard let cells = cells(of: area) else { return nil }
        var result = (changed: false, outside: 0)
        edit {
            result = $0.transpose(cells, wholeSong: area == .song, instrument: instrument, by: semitones)
            return result.changed
        }
        if result.outside > 0 {
            return "Nothing was changed: notes that would leave the range C-0 to B-7: \(result.outside)."
        }
        return result.changed || semitones == 0 ? nil : "There are no such notes here."
    }

    func replaceInstrument(_ old: Int, with new: Int, in area: Area) -> String? {
        guard old != new else { return "Pick two different instruments." }
        guard let cells = cells(of: area) else { return nil }
        var changed = false
        edit {
            changed = $0.replaceInstrument(old, with: new, in: cells, wholeSong: area == .song)
            return changed
        }
        return changed ? nil : "This instrument is not used here."
    }

    func fade(_ area: Area, from: Int, to: Int) -> String? {
        guard let cells = cells(of: area) else { return nil }
        var changed = false
        edit {
            changed = $0.fade(cells, from: from, to: to)
            return changed
        }
        return changed || (from, to) == (100, 100) ? nil : "There are no volumes to change here."
    }

    func fillBlock() {
        guard let block else { return }
        edit { $0.fill(block) }
    }

    func stretchPattern(longer: Bool) { edit { $0.stretch(patternAt: cursor.order, longer: longer) } }

    /// Swaps a channel with the one beside it, and follows it.
    func moveChannel(_ channel: Int, by offset: Int) {
        var changed = false
        edit {
            changed = $0.swapChannels(channel, channel + offset)
            return changed
        }
        guard changed else { return }
        // The channels have other numbers now.
        muted = 0
        mark = nil
        moveCursor(channel: channel + offset)
    }

    func unused(_ parts: SongEditor.Unused) -> SongEditor.UnusedCount { read { editor, _ in editor.unused(parts) } ?? .init() }
    func clean(_ parts: SongEditor.Unused) { edit(changesInstruments: true) { $0.clean(parts) } }

    func copyBlock() {
        guard let editor, let block, editor.copy(block) else { return }
        canPaste = true
        mark = nil
    }

    func cutBlock() {
        guard let block else { return }
        copyBlock()
        edit { $0.clear(block) }
    }

    func clearBlock() {
        guard let block else { return }
        edit { $0.clear(block) }
        mark = nil
    }

    /// Keeps the block marked, to go on transposing it.
    func transposeBlock(by semitones: Int) {
        guard let block else { return }
        if mark?.end == nil { mark?.end = cursor }
        edit { $0.transpose(block, by: semitones) }
    }

    func paste() { edit { $0.paste(at: cursor) } }
    func insertRow() { edit { $0.insertRow(at: cursor) } }
    func deleteRow() { edit { $0.deleteRow(at: cursor) } }

    /// The selected cell's volume and effect.
    var volume: Int? { selected?.volume(at: cursor) }
    /// The third effect if the cursor is on it.
    var effect: SongEditor.Effect? { selected?.effect(at: cursor, third: field == .third) }

    func set(volume: Int?) { edit { $0.set(volume: volume, at: cursor) } }
    func set(effect: SongEditor.Effect?) { edit { $0.set(effect: effect, at: cursor, third: field == .third) } }

    /// The editor is not observed, but every edit makes a new pattern page.
    private var selected: SongEditor? {
        _ = pattern
        return editor
    }

    /// Adds a position after this one, with an empty pattern or a copy, and goes there.
    func addPattern(copying: Bool) {
        edit { $0.addPattern(after: cursor.order, copying: copying) }
        moveCursor(order: cursor.order + 1, row: 0)
    }

    func repeatPattern() { edit { $0.repeatPattern(at: cursor.order) } }
    /// Plays another of the song's patterns at this position.
    func changePattern(by offset: Int) {
        guard orderPatterns.indices.contains(cursor.order) else { return }
        edit { $0.play(pattern: orderPatterns[cursor.order] + offset, at: cursor.order) }
    }

    /// Changes the length of the pattern on screen, wherever it is played.
    func set(rows: Int) { edit { $0.set(rows: rows, at: cursor.order) } }

    /// Adds an empty channel to the right of one, and goes there.
    func addChannel(after channel: Int) {
        let old = song?.channels
        edit { $0.insertChannel(channel + 1) }
        if song?.channels != old { moveCursor(channel: channel + 1) }
    }

    func removeChannel(_ channel: Int) { edit { $0.removeChannel(channel) } }

    func removePosition() { edit { $0.removePosition(cursor.order) } }

    var tempo: SongEditor.Tempo { editor?.tempo ?? .init(bpm: 125, speed: 6) }
    var restart: Int { editor?.restart ?? 0 }
    var isLinear: Bool { editor?.isLinear ?? true }
    func set(title: String, tempo: SongEditor.Tempo, restart: Int, isLinear: Bool? = nil) {
        edit { $0.set(title: title, tempo: tempo, restart: restart, isLinear: isLinear ?? $0.isLinear) }
    }

    func undo() { edit(changesInstruments: true) { $0.undo() } }
    func redo() { edit(changesInstruments: true) { $0.redo() } }

    /// The song as a file, and what that cannot hold.
    func xm() throws -> (data: Data, losses: String) { try editor?.xm() ?? (Data(), "") }
    func mod() throws -> (data: Data, losses: String) { try editor?.mod() ?? (Data(), "") }

    /// A copy of the song to play into a file, without the muted channels.
    func songToExport() throws -> Song? {
        let song = try editor?.song()
        song?.set(muted: muted)
        return song
    }

    /// Nothing is lost any more if the app closes.
    func saved() { discardDraft() }

    // MARK: Draft

    /// Writes unsaved changes to disk now, for when the app may be closed.
    func keepDraft() {
        draftTask?.cancel()
        draftTask = nil
        guard let draft, let editor, hasUnsavedChanges else { return }
        do {
            try draft.write(editor.draft(), name: fileName)
        } catch {
            errorMessage = "Your changes could not be kept: \(error.localizedDescription)"
        }
    }

    /// Waits for a pause in editing, because each draft is a whole file.
    private func keepDraftSoon() {
        guard draft != nil else { return }
        draftTask?.cancel()
        draftTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.keepDraft() }
        }
    }

    private func discardDraft() {
        draftTask?.cancel()
        draftTask = nil
        hasUnsavedChanges = false
        draft?.remove()
    }

    private func restoreDraft() {
        guard let url = draft?.file else { return }
        do {
            let editor = try SongEditor(draft: Data(contentsOf: url))
            show(editor, try editor.song(), named: url.deletingPathExtension().lastPathComponent)
            hasUnsavedChanges = true
            canUndo = editor.canUndo
            canRedo = editor.canRedo
        } catch {
            errorMessage = "Your last changes could not be read: \(error.localizedDescription)"
        }
    }

    private func edit(changesInstruments: Bool = false, _ change: (SongEditor) -> Bool) {
        guard let editor, change(editor) else { return }
        edits += 1
        hasUnsavedChanges = true
        keepDraftSoon()
        canUndo = editor.canUndo
        canRedo = editor.canRedo
        if changesInstruments {
            instruments = editor.instruments
            instrument = min(instrument, max(instruments.count, 1))
            // It plays the instruments as they were.
            dropPreview()
        }
        let wasPlaying = isPlaying
        if isPlaying, let song, song.update(from: editor) {
            showPattern()
            return
        }
        do {
            let new = try editor.song()
            // The channels have other numbers now.
            if new.channels != song?.channels { muted = 0; mark = nil }
            let rows = pattern.rows.count
            use(new)
            songIsStale = true
            showPattern()
            if pattern.rows.count != rows { mark = nil }
            // The position or row may be gone.
            moveCursor()
            if wasPlaying { play() }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// What is heard of the song as it is now.
    func drawn() async -> SongPicture? {
        // A copy, which no edit changes meanwhile.
        guard let song = try? editor?.song() else { return nil }
        return await Task.detached(priority: .userInitiated) { song.picture().picture }.value
    }

    private func showPattern() {
        pattern = PatternPage(rows: song?.patternRows(atOrder: cursor.order) ?? [], cellColumns: song?.cellColumns ?? PatternPage.leastColumns)
    }

    private func use(_ song: Song) {
        // The engine must be stopped before the old song's node goes away.
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
        isPlaying = false
        self.song = song
        song.set(muted: muted)
        song.set(repeats: repeats)
        song.set(surround: playsSurround)
        songIsStale = false
    }

    private func connect(_ song: Song) {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 48_000, channels: 2)!
        sampleRate = format.sampleRate
        let node = Self.sourceNode(song, format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        self.node = node
    }

    /// Outside the main actor, because the audio thread runs the block.
    private nonisolated static func sourceNode(_ song: Song, _ format: AVAudioFormat) -> AVAudioSourceNode {
        let sampleRate = UInt32(format.sampleRate)
        return AVAudioSourceNode(format: format) { _, _, frameCount, output in
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard buffers.count == 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return kAudio_ParamError }
            song.render(sampleRate: sampleRate, left: left, right: right, frames: Int(frameCount))
            return noErr
        }
    }

    private func interrupted(_ info: AudioNotice) {
        switch info.interruption {
        case .began: pause()
        case .ended where info.shouldResume: play()
        default: break
        }
    }

    private func observe(_ name: Notification.Name, _ handle: @escaping @MainActor (Player, AudioNotice) -> Void) {
        observers.append(Task { [weak self] in
            for await notice in NotificationCenter.default.notifications(named: name).map(AudioNotice.init) {
                guard let self else { return }
                handle(self, notice)
            }
        })
    }
}

/// The parts of an audio notification the player needs, safe to pass between threads.
private struct AudioNotice: Sendable {
    let interruption: AVAudioSession.InterruptionType?
    let shouldResume: Bool
    let routeChange: AVAudioSession.RouteChangeReason?

    init(_ notification: Notification) {
        func value(_ key: String) -> UInt? { notification.userInfo?[key] as? UInt }
        interruption = value(AVAudioSessionInterruptionTypeKey).flatMap(AVAudioSession.InterruptionType.init)
        shouldResume = AVAudioSession.InterruptionOptions(rawValue: value(AVAudioSessionInterruptionOptionKey) ?? 0)
            .contains(.shouldResume)
        routeChange = value(AVAudioSessionRouteChangeReasonKey).flatMap(AVAudioSession.RouteChangeReason.init)
    }
}
