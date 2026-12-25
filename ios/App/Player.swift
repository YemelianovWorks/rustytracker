import AVFAudio
import Observation

@MainActor
@Observable
final class Player {
    private(set) var song: Song?
    private(set) var isPlaying = false
    private(set) var position = Song.Position()
    /// The pattern being played.
    private(set) var pattern = PatternPage(rows: [])
    var errorMessage: String?

    @ObservationIgnored private var data = Data()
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
            let (data, song) = try await Task.detached {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let data = try Data(contentsOf: url)
                return (data, try Song(data: data))
            }.value
            use(song, data)
            play()
        } catch {
            errorMessage = "\(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    func play() {
        guard let song else { return }
        do {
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
        engine.pause()
        isPlaying = false
    }

    /// Stops and goes back to the start of the song.
    func stop() {
        guard song != nil else { return }
        do {
            use(try Song(data: data), data)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Called at the display's pace while a song plays.
    func refresh() {
        guard let song else { return }
        let now = song.position
        if now.order != position.order { pattern = PatternPage(rows: song.patternRows(atOrder: now.order)) }
        if now != position { position = now }
        guard isPlaying else { return }
        switch now.state {
        case .playing: break
        case .ended: stop()
        case .failed:
            stop()
            errorMessage = "Playback stopped: the song has something the engine cannot play."
        }
    }

    private func use(_ song: Song, _ data: Data) {
        // The engine must be stopped before the old song's node goes away.
        engine.stop()
        if let node { engine.detach(node) }
        node = nil
        isPlaying = false
        self.data = data
        self.song = song
        position = song.position
        pattern = PatternPage(rows: song.patternRows(atOrder: position.order))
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
