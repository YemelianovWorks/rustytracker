import SwiftUI

@main
struct RustyTrackerApp: App {
    @State private var player: Player
    @State private var radio: Radio

    init() {
        let player = Player(draft: .standard)
        _player = State(initialValue: player)
        _radio = State(initialValue: Radio(player: player, nowPlaying: NowPlaying()))
    }

    var body: some Scene {
        WindowGroup { PlayerView(player: player, radio: radio) }
    }
}
