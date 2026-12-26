import AVFAudio

/// Tests set RUSTYTRACKER_MUTED: the audio engines run as usual, but at volume 0.
enum Sound {
    static let mutedKey = "RUSTYTRACKER_MUTED"
    static var isMuted: Bool { getenv(mutedKey) != nil }

    static func apply(to engine: AVAudioEngine, volume: Float = 1) {
        engine.mainMixerNode.outputVolume = isMuted ? 0 : volume
    }
}
