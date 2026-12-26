@preconcurrency import ActivityKit
import MediaPlayer

/// Shows the radio outside the app: a Live Activity, and the system's own
/// player, which headphones and cars control.
@MainActor
final class NowPlaying {
    struct Song {
        let station: String
        let title: String
        let artist: String
        let isPlaying: Bool
        let played: Double
        let seconds: Double
        let canGoBack: Bool
    }

    var handle: (RadioAction) async -> Void = { _ in } {
        didSet { RadioRemote.handle = handle }
    }
    private var activity: Activity<RadioAttributes>?
    /// Changes reach the system one at a time and in order.
    private var last: Task<Void, Never>?

    init() {
        // What the app showed when it was closed.
        let old = Activity<RadioAttributes>.activities
        last = Task { for activity in old { await activity.end(nil, dismissalPolicy: .immediate) } }
        let center = MPRemoteCommandCenter.shared()
        for (command, action) in [(center.playCommand, RadioAction.play), (center.pauseCommand, .pause),
                                  (center.togglePlayPauseCommand, .playOrPause), (center.nextTrackCommand, .next), (center.previousTrackCommand, .previous)] {
            command.isEnabled = false
            command.addTarget { @Sendable _ in
                Task { @MainActor in await RadioRemote.handle(action) }
                return .success
            }
        }
    }

    func show(_ song: Song) {
        enableCommands(true)
        MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = song.canGoBack
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: song.title, MPMediaItemPropertyArtist: song.artist, MPMediaItemPropertyAlbumTitle: song.station,
            MPMediaItemPropertyPlaybackDuration: song.seconds, MPNowPlayingInfoPropertyElapsedPlaybackTime: song.played,
            MPNowPlayingInfoPropertyPlaybackRate: song.isPlaying ? 1.0 : 0.0,
        ]
        let start = Date.now - song.played
        let state = RadioAttributes.ContentState(
            station: song.station, title: song.title, artist: song.artist, isPlaying: song.isPlaying,
            time: start...(start + max(song.seconds, 1)), progress: min(song.played / max(song.seconds, 1), 1),
            canGoBack: song.canGoBack)
        let content = ActivityContent(state: state, staleDate: nil)
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            then { await activity.update(content) }
        } else {
            // Turned off in Settings, or in the background: the radio plays on without it.
            activity = try? Activity.request(attributes: RadioAttributes(), content: content)
        }
    }

    func clear() {
        enableCommands(false)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        guard let activity else { return }
        self.activity = nil
        then { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func enableCommands(_ isEnabled: Bool) {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand, center.nextTrackCommand, center.previousTrackCommand] {
            command.isEnabled = isEnabled
        }
    }

    private func then(_ change: @escaping @MainActor () async -> Void) {
        last = Task { [last] in
            await last?.value
            await change()
        }
    }
}
