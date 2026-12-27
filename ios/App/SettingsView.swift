import SwiftUI

/// What stays the same whichever song is open.
struct SettingsView: View {
    @Bindable var player: Player
    @AppStorage(NoteLook.key) private var look = NoteLook.segments
    @AppStorage("showsScopes") private var showsScopes = true
    @AppStorage(Radio.onlyKeptKey) private var playsOnlyKept = false

    var body: some View {
        PanelForm {
            Section("Sound") {
                Toggle("Surround sound", isOn: $player.playsSurround)
            }
            Section("Display") {
                HStack {
                    Text("Drawn notes").frame(maxWidth: .infinity, alignment: .leading)
                    KeyRow(choices: NoteLook.allCases, chosen: $look, name: \.rawValue).frame(width: 180)
                }
                Toggle("Show scopes in the editor", isOn: $showsScopes)
            }
            Section("Recording") {
                Toggle("Record note offs while playing", isOn: $player.recordsNoteOffs)
            }
            Section("Radio") {
                Toggle("Play only downloaded songs", isOn: $playsOnlyKept)
            }
        }
        // Closes the sheet if this is its first page.
        .panelBarWithBack("Settings")
    }
}
