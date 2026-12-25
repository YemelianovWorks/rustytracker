import AVFAudio
import Observation

@MainActor
@Observable
final class Player {
    private(set) var song: Song?
    private(set) var isPlaying = false
    /// The pattern on screen: the one being played, or the one at the cursor.
    private(set) var pattern = PatternPage(rows: [])
    /// The selected cell. It follows the song while it plays.
    private(set) var cursor = SongEditor.Cell()
    private(set) var canUndo = false
    private(set) var canRedo = false
    private(set) var hasUnsavedChanges = false
    private(set) var instruments: [String] = []
    private(set) var fileName = ""
    var instrument = 1
    var errorMessage: String?

    @ObservationIgnored private var editor: SongEditor?
    /// The song must be made again before it plays: it was edited, or the
    /// cursor was moved away from where playback stopped.
    @ObservationIgnored private var songIsStale = false
    @ObservationIgnored private let engine = AVAudioEngine()
    @ObservationIgnored private var node: AVAudioSourceNode?
    @ObservationIgnored private var observers: [Task<Void, Never>] = []

    init() {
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
            self.editor = editor
            fileName = url.deletingPathExtension().lastPathComponent
            instruments = editor.instruments
            instrument = 1
            hasUnsavedChanges = false
            canUndo = false
            canRedo = false
            cursor = SongEditor.Cell()
            use(song)
            showPattern()
            play()
        } catch {
            errorMessage = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func play() {
        guard let editor else { return }
        do {
            if songIsStale { use(try editor.song(order: cursor.order, row: cursor.row)) }
            guard let song else { return }
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            if node == nil { connect(song) }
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

    /// Stops and goes back to the start of the song.
    func stop() {
        guard let editor else { return }
        do {
            use(try editor.song())
            moveCursor(order: 0, row: 0)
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
            cursor.order = now.order
            cursor.row = now.row
            if newPattern { showPattern() }
        }
        guard isPlaying else { return }
        switch now.state {
        case .playing: break
        case .ended: stop()
        case .failed:
            stop()
            errorMessage = "Playback stopped: the song has something the engine cannot play."
        }
    }

    // MARK: Editing, while the song is not playing

    /// Selects a cell, keeping within the song.
    func moveCursor(order: Int? = nil, row: Int? = nil, channel: Int? = nil) {
        guard let song, !isPlaying else { return }
        let old = cursor
        cursor.order = min(max(order ?? cursor.order, 0), song.orders - 1)
        if cursor.order != old.order { showPattern() }
        cursor.row = min(max(row ?? cursor.row, 0), max(pattern.rows.count - 1, 0))
        cursor.channel = min(max(channel ?? cursor.channel, 0), song.channels - 1)
        if cursor.order != old.order || cursor.row != old.row { songIsStale = true }
    }

    /// Writes a note and moves on to the next row.
    func enter(note: UInt8) {
        edit { $0.setNote(note, instrument: instrument, at: cursor) }
        moveCursor(row: cursor.row + 1)
    }

    func clearCell() {
        edit { $0.clear(cursor) }
        moveCursor(row: cursor.row + 1)
    }

    func undo() { edit { $0.undo() } }
    func redo() { edit { $0.redo() } }

    /// The song as an XM file.
    func xm() throws -> Data { try editor?.xm() ?? Data() }

    func saved() { hasUnsavedChanges = false }

    private func edit(_ change: (SongEditor) -> Bool) {
        guard let editor, !isPlaying, change(editor) else { return }
        hasUnsavedChanges = true
        canUndo = editor.canUndo
        canRedo = editor.canRedo
        do {
            use(try editor.song())
            songIsStale = true
            showPattern()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showPattern() {
        pattern = PatternPage(rows: song?.patternRows(atOrder: cursor.order) ?? [])
    }

    private func use(_ song: Song) {
        // The engine must be stopped before the old song's node goes away.
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
        isPlaying = false
        self.song = song
        songIsStale = false
    }

    private func connect(_ song: Song) {
        let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        let format = AVAudioFormat(standardFormatWithSampleRate: hardwareRate > 0 ? hardwareRate : 48_000, channels: 2)!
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
