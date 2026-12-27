import SwiftUI

/// What stays the same whichever song is open.
struct SettingsView: View {
    @Bindable var player: Player
    @AppStorage(NoteLook.key) private var look = NoteLook.segments
    @AppStorage("showsScopes") private var showsScopes = true
    @AppStorage(Motion.tiltKey) private var followsTilt: Bool?
    @AppStorage(Motion.flickerKey) private var flickers: Bool?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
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
                Toggle("Depth when the phone is turned", isOn: Binding(get: { followsTilt ?? !reducesMotion }, set: { followsTilt = $0 }))
                Toggle("Flickering meter lamps", isOn: Binding(get: { flickers ?? !reducesMotion }, set: { flickers = $0 }))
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
