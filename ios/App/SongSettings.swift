import SwiftUI

/// The title and starting tempo of the song, and where it repeats from.
struct SongSettings: View {
    @Bindable var player: Player
    @AppStorage("showsScopes") private var showsScopes = true
    @State var title: String
    @State var tempo: SongEditor.Tempo
    @State var restart: Int
    @State var isLinear: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Title", text: $title)
                Stepper("Tempo: \(tempo.bpm) BPM", value: $tempo.bpm, in: SongEditor.bpms)
                Stepper("Speed: \(tempo.speed) ticks per row", value: $tempo.speed, in: SongEditor.speeds)
                Stepper("Repeat from position \(String(format: "%02X", restart))", value: $restart,
                        in: 0...max(player.orderPatterns.count - 1, 0))
                Picker("Slides", selection: $isLinear) {
                    Text("Linear").tag(true)
                    Text("Amiga").tag(false)
                }
                NavigationLink("Clean up") { CleanUpView(player: player) }
                Section("In every song") {
                    Toggle("Show scopes", isOn: $showsScopes)
                    Toggle("Record note offs while playing", isOn: $player.recordsNoteOffs)
                }
            }
            .navigationTitle("Song settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        player.set(title: title, tempo: tempo, restart: restart, isLinear: isLinear)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
