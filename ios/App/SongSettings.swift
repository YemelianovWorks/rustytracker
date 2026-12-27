import SwiftUI

/// The title and starting tempo of the song, and where it repeats from.
struct SongSettings: View {
    @Bindable var player: Player
    @AppStorage(NoteLook.key) private var look = NoteLook.segments
    @AppStorage("showsScopes") private var showsScopes = true
    @State var title: String
    @State var tempo: SongEditor.Tempo
    @State var restart: Int
    @State var isLinear: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        PanelPages {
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
                    Toggle("Surround sound", isOn: $player.playsSurround)
                    Toggle("Show scopes", isOn: $showsScopes)
                    HStack {
                        Text("Drawn notes").frame(maxWidth: .infinity, alignment: .leading)
                        KeyRow(choices: NoteLook.allCases, chosen: $look, name: \.rawValue).frame(width: 180)
                    }
                    Toggle("Record note offs while playing", isOn: $player.recordsNoteOffs)
                }
            }
            .panelBar("Song settings", leading: { BarKey(title: "Cancel") { dismiss() } }, trailing: {
                BarKey(title: "Done") {
                    player.set(title: title, tempo: tempo, restart: restart, isLinear: isLinear)
                    dismiss()
                }
            })
        }
        .presentationDetents([.medium, .large])
    }
}
