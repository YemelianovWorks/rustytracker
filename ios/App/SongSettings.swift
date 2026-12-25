import SwiftUI

/// The title and starting tempo of the song.
struct SongSettings: View {
    let player: Player
    @State var title: String
    @State var tempo: SongEditor.Tempo
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Stepper("Tempo: \(tempo.bpm) BPM", value: $tempo.bpm, in: SongEditor.bpms)
                Stepper("Speed: \(tempo.speed) ticks per row", value: $tempo.speed, in: SongEditor.speeds)
            }
            .navigationTitle("Song settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        player.set(title: title, tempo: tempo)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
