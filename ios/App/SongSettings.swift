import SwiftUI

/// The title and starting tempo of the song, and where it repeats from.
struct SongSettings: View {
    let player: Player
    @State var title: String
    @State var tempo: SongEditor.Tempo
    @State var restart: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Stepper("Tempo: \(tempo.bpm) BPM", value: $tempo.bpm, in: SongEditor.bpms)
                Stepper("Speed: \(tempo.speed) ticks per row", value: $tempo.speed, in: SongEditor.speeds)
                Stepper("Repeat from position \(String(format: "%02X", restart))", value: $restart,
                        in: 0...max(player.orderPatterns.count - 1, 0))
                NavigationLink("Clean up") { CleanUpView(player: player) }
            }
            .navigationTitle("Song settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        player.set(title: title, tempo: tempo, restart: restart)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
