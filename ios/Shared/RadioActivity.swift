import ActivityKit
import AppIntents

/// What the Lock Screen and the Dynamic Island show while the radio is on.
struct RadioAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var station: String
        var title: String
        var artist: String
        var isPlaying: Bool
        /// When the song would have started and will end if it plays on.
        var time: ClosedRange<Date>
        /// The part already played, for while it is paused.
        var progress: Double
    }
}

enum RadioAction { case playOrPause, next }

/// Passes the widget's buttons on to the radio. They run in the app, which sets
/// this when it starts.
@MainActor
enum RadioRemote {
    static var handle: (RadioAction) async -> Void = { _ in }
}

struct PlayOrPauseRadio: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause Radio"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        await RadioRemote.handle(.playOrPause)
        return .result()
    }
}

struct SkipRadioSong: LiveActivityIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Next Radio Song"
    static let isDiscoverable = false

    @MainActor func perform() async throws -> some IntentResult {
        await RadioRemote.handle(.next)
        return .result()
    }
}
