import SwiftUI

/// Sets the amounts of a tool before it changes the sample.
struct SampleToolView: View {
    let tool: SongEditor.SampleTool
    let target: String
    let apply: ([Int]) -> Void
    @State private var amounts: [Int]
    @Environment(\.dismiss) private var dismiss

    init(tool: SongEditor.SampleTool, target: String, apply: @escaping ([Int]) -> Void) {
        self.tool = tool
        self.target = target
        self.apply = apply
        _amounts = State(initialValue: tool.amounts.map(\.start))
    }

    var body: some View {
        ToolSheet(title: tool.name, target: target, action: "Apply") {
            ForEach(tool.amounts.indices, id: \.self) { index in
                let amount = tool.amounts[index]
                ValueSlider(name: amount.name, value: amounts[index], range: amount.range, text: amount.text) { amounts[index] = $0 }
            }
        } act: {
            apply(amounts)
            return true
        }
    }
}

/// Picks a computed wave.
struct WaveView: View {
    /// Whether there are no frames to fill yet.
    let isNew: Bool
    let target: String
    let make: (SongEditor.Wave, _ cycles: Int, _ length: Int) -> Void
    @State private var wave = SongEditor.Wave.sine
    @State private var cycles = 1
    @State private var length = 64

    var body: some View {
        ToolSheet(title: "Make a wave", target: target, action: "Make") {
            Picker("Wave", selection: $wave) {
                ForEach(SongEditor.Wave.allCases, id: \.self) { Text($0.name).tag($0) }
            }
            .pickerStyle(.segmented)
            if wave != .noise {
                ValueSlider(name: "Cycles", value: cycles, range: 1...64) { cycles = $0 }
            }
            if isNew {
                Picker("Length", selection: $length) {
                    ForEach([32, 64, 128, 256, 1_024, 4_096, 16_384], id: \.self) { Text("\($0) frames").tag($0) }
                }
                .pickerStyle(.menu)
            }
        } act: {
            make(wave, cycles, length)
            return true
        }
    }
}

/// Asks for something, then acts and closes if that worked.
struct ToolSheet<Controls: View>: View {
    let title: String
    let target: String
    let action: String
    @ViewBuilder let controls: Controls
    let act: () -> Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    controls
                    Text(target).font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(action) { if act() { dismiss() } } }
            }
        }
        .presentationDetents([.medium])
    }
}
