import SwiftUI

@main
struct RustyTrackerApp: App {
    @State private var player = Player(draft: .standard)

    var body: some Scene {
        WindowGroup { PlayerView(player: player) }
    }
}
