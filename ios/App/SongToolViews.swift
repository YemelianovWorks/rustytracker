import SwiftUI

/// Tools that change the notes of an area, with something to choose first.
enum NoteTool: String, Identifiable {
    case transpose = "Transpose"
    case instrument = "Change instrument"
    case fade = "Fade volume"

    var id: Self { self }
}

struct NoteToolView: View {
    let player: Player
    let tool: NoteTool
    @State private var area: Player.Area
    /// 0 stands for all instruments.
    @State private var instrument = 0
    @State private var old: Int
    @State private var new: Int
    @State private var semitones = 12
    @State private var from = 100
    @State private var to = 0
    @State private var problem: String?

    init(player: Player, tool: NoteTool) {
        self.player = player
        self.tool = tool
        _area = State(initialValue: player.block == nil ? .pattern : .block)
        _old = State(initialValue: player.instrument)
        _new = State(initialValue: player.instrument == 1 ? min(2, player.instruments.count) : 1)
    }

    private var areas: [Player.Area] {
        var areas = Player.Area.allCases
        if player.block == nil { areas.removeAll { $0 == .block } }
        // A fade runs over the rows of one pattern.
        if tool == .fade { areas.removeAll { $0 == .song } }
        return areas
    }

    var body: some View {
        ToolSheet(title: tool.rawValue, target: problem ?? "Undo brings everything back.", action: "Apply") {
            Picker("Where", selection: $area) {
                ForEach(areas, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch tool {
            case .transpose:
                ValueSlider(name: "Semitones", value: semitones, range: -24...24, text: { String(format: "%+d", $0) }) { semitones = $0 }
                picker("Notes of", $instrument, withAll: true)
            case .instrument:
                picker("Replace", $old)
                picker("With", $new)
            case .fade:
                let percent = { (value: Int) in "\(value)%" }
                ValueSlider(name: "First row", value: from, range: 0...200, text: percent) { from = $0 }
                ValueSlider(name: "Last row", value: to, range: 0...200, text: percent) { to = $0 }
            }
        } act: {
            switch tool {
            case .transpose: problem = player.transpose(area, instrument: instrument, by: semitones)
            case .instrument: problem = player.replaceInstrument(old, with: new, in: area)
            case .fade: problem = player.fade(area, from: from, to: to)
            }
            return problem == nil
        }
    }

    private func picker(_ name: String, _ choice: Binding<Int>, withAll: Bool = false) -> some View {
        HStack {
            Text(name).font(.footnote)
            Spacer()
            Picker(name, selection: choice) {
                if withAll { Text("All instruments").tag(0) }
                ForEach(Array(player.instruments.enumerated()), id: \.offset) { index, instrument in
                    Text("\(String(format: "%02X", index + 1)) \(instrument)").tag(index + 1)
                }
            }
            .pickerStyle(.menu)
        }
    }
}

/// Removes what the song does not use.
struct CleanUpView: View {
    let player: Player
    @State private var parts: SongEditor.Unused = [.patterns, .instruments, .samples, .tails]

    var body: some View {
        Form {
            Section {
                row("Unused patterns", .patterns, \.patterns)
                row("Unused instruments", .instruments, \.instruments)
                row("Unused samples", .samples, \.samples)
                row("Sound after loops", .tails, \.tails)
            } footer: {
                Text("None of this is heard in the song. Instruments get new numbers, and text that authors left in the names of empty ones goes too.")
            }
            Section {
                row("Make samples 8-bit", .sixteenBits, \.sixteenBits)
            } footer: {
                Text("Halves their size, but adds noise.")
            }
            Button("Clean up") { player.clean(parts) }
                .disabled(player.unused(parts).isEmpty)
        }
        .navigationTitle("Clean up")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ name: String, _ part: SongEditor.Unused, _ count: KeyPath<SongEditor.UnusedCount, Int>) -> some View {
        Toggle(isOn: Binding(get: { parts.contains(part) }, set: { if $0 { parts.insert(part) } else { parts.remove(part) } })) {
            LabeledContent(name, value: "\(player.unused(parts.union(part))[keyPath: count])")
        }
    }
}
