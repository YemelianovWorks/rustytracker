import SwiftUI

@main
struct RustyTrackerApp: App {
    @State private var player = Player()

    var body: some Scene {
        WindowGroup { PlayerView(player: player) }
    }
}
