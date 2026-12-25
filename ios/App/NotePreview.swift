import AVFAudio

/// Plays single notes while the song is paused. It has an audio engine of its
/// own, because the song's engine is rebuilt on every edit.
@MainActor
final class NotePreview {
    /// A quick tap would otherwise be too short to hear.
    private static let shortestNote = Duration.milliseconds(300)
    /// The engine stops when no note has been played for a while.
    private static let idleTime = Duration.seconds(3)

    private let engine = AVAudioEngine()
    private let voice: PreviewVoice
    private var pressedAt = ContinuousClock.now
    private var release: Task<Void, Never>?

    init(voice: PreviewVoice) {
        self.voice = voice
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let node = Self.sourceNode(voice, format)
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
    }

    var isRunning: Bool { engine.isRunning }

    func press(note: UInt8, instrument: Int) throws {
        release?.cancel()
        if !engine.isRunning {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            Sound.apply(to: engine)
            try engine.start()
        }
        voice.play(note: note, instrument: instrument)
        pressedAt = .now
    }

    func letGo() {
        release?.cancel()
        release = Task { [weak self, pressedAt] in
            try? await Task.sleep(until: pressedAt + Self.shortestNote, clock: .continuous)
            guard !Task.isCancelled else { return }
            self?.voice.silence()
            try? await Task.sleep(for: Self.idleTime)
            guard !Task.isCancelled else { return }
            self?.engine.stop()
        }
    }

    func stop() {
        release?.cancel()
        voice.silence()
        engine.stop()
    }

    /// Outside the main actor, because the audio thread runs the block.
    private nonisolated static func sourceNode(_ voice: PreviewVoice, _ format: AVAudioFormat) -> AVAudioSourceNode {
        let sampleRate = UInt32(format.sampleRate)
        return AVAudioSourceNode(format: format) { _, _, frameCount, output in
            let buffers = UnsafeMutableAudioBufferListPointer(output)
            guard buffers.count == 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else { return kAudio_ParamError }
            voice.render(sampleRate: sampleRate, left: left, right: right, frames: Int(frameCount))
            return noErr
        }
    }
}
