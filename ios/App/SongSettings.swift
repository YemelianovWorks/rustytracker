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
            PanelForm {
                TextField("Title", text: $title)
                KeyStepper(title: "Tempo", unit: "BPM", value: $tempo.bpm, range: SongEditor.bpms)
                KeyStepper(title: "Speed", unit: "ticks per row", value: $tempo.speed, range: SongEditor.speeds)
                KeyStepper(title: "Repeat from position", value: $restart,
                           range: 0...max(player.orderPatterns.count - 1, 0), format: "%02X")
                HStack {
                    Text("Slides").frame(maxWidth: .infinity, alignment: .leading)
                    KeyRow(choices: [true, false], chosen: $isLinear) { $0 ? "Linear" : "Amiga" }.frame(width: 160)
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
