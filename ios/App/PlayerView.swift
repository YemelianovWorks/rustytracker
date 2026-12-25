import SwiftUI

struct PlayerView: View {
    @Bindable var player: Player
    @State private var choosingFile = false

    var body: some View {
        NavigationStack {
            Group {
                if let song = player.song {
                    nowPlaying(song)
                } else {
                    ContentUnavailableView {
                        Label("No song open", systemImage: "music.note")
                    } description: {
                        Text("Open an XM or MOD file to play it.")
                    } actions: {
                        Button("Open song") { choosingFile = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("RustyTracker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if player.song != nil {
                    Button("Open song", systemImage: "folder") { choosingFile = true }
                }
            }
        }
        // XM and MOD have no system file type, so any file can be picked and
        // the engine says whether it is a song.
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): Task { await player.open(url) }
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { url in Task { await player.open(url) } }
        .alert("Something went wrong", isPresented: showingError) {
            Button("OK") {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .task(id: player.isPlaying) {
            while player.isPlaying, !Task.isCancelled {
                player.refresh()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private var showingError: Binding<Bool> {
        Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })
    }

    private func nowPlaying(_ song: Song) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(song.title.isEmpty ? "Untitled" : song.title)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("title")
                Text("\(song.format) · \(song.channels) channels")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            PatternView(page: player.pattern, channels: song.channels, currentRow: player.position.row)
            VStack(spacing: 8) {
                ProgressView(value: Double(player.position.order), total: Double(max(song.orders, 1)))
                HStack {
                    Text("Position \(player.position.order + 1) of \(song.orders)")
                        .accessibilityIdentifier("position")
                    Spacer()
                    Text("Row \(player.position.row)").accessibilityIdentifier("row")
                }
                .font(.body.monospacedDigit())
            }
            .frame(maxWidth: 560)
            .padding(.horizontal)
            HStack(spacing: 40) {
                Button("Stop", systemImage: "stop.fill") { player.stop() }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if player.isPlaying { player.pause() } else { player.play() }
                }
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 36))
        }
        .padding(.vertical)
    }
}
