import SwiftUI

/// Tools for the selected cell: undo, erase, and a piano or controls for its
/// volume or effect.
struct EditPanel: View {
    @Bindable var player: Player
    @State private var octave = 4
    @State private var column = Column.notes
    @Environment(\.horizontalSizeClass) private var sizeClass

    private enum Column: String, CaseIterable { case notes = "Notes", volume = "Volume", effect = "Effect" }

    private var octaves: Int { sizeClass == .compact ? 1 : 2 }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 20) {
                history
                Picker("Column", selection: $column) {
                    ForEach(Column.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)
                Spacer(minLength: 0)
                Button("Erase", systemImage: "delete.left") { player.clearCell() }
                    .labelStyle(.iconOnly)
                    .font(.title3)
            }
            // One height for all three, so the pattern does not jump.
            Group {
                switch column {
                case .notes:
                    VStack(spacing: 12) {
                        HStack(spacing: 20) {
                            instrument
                            Spacer()
                            Button("Note off") { player.enter(note: SongEditor.noteOff) }.fixedSize()
                            octavePicker
                        }
                        Piano(octave: octave, octaves: octaves, enter: player.enter, press: player.press, letGo: player.letGo)
                    }
                case .volume: VolumeEditor(player: player).frame(maxWidth: 560)
                case .effect: EffectEditor(player: player).frame(maxWidth: 560)
                }
            }
            .frame(height: 160)
        }
        .padding(.horizontal)
    }

    private var history: some View {
        HStack(spacing: 20) {
            Button("Undo", systemImage: "arrow.uturn.backward") { player.undo() }.disabled(!player.canUndo)
            Button("Redo", systemImage: "arrow.uturn.forward") { player.redo() }.disabled(!player.canRedo)
        }
        .labelStyle(.iconOnly)
        .font(.title3)
    }

    private var instrument: some View {
        Menu {
            Picker("Instrument", selection: $player.instrument) {
                ForEach(player.instruments.indices, id: \.self) { Text(instrumentLabel($0 + 1)).tag($0 + 1) }
            }
        } label: {
            Label(instrumentLabel(player.instrument), systemImage: "pianokeys").lineLimit(1)
        }
        .accessibilityLabel("Instrument")
        .accessibilityValue(instrumentLabel(player.instrument))
    }

    private func instrumentLabel(_ number: Int) -> String {
        let name = player.instruments.indices.contains(number - 1) ? player.instruments[number - 1] : ""
        return String(format: "%02X ", number) + name
    }

    private var octavePicker: some View {
        HStack(spacing: 8) {
            Text("Oct \(octave)").monospacedDigit().accessibilityLabel("Octave \(octave)")
            Stepper("Octave", value: $octave, in: 0...7).labelsHidden()
        }
        .fixedSize()
    }
}

private struct Piano: View {
    let octave: Int
    let octaves: Int
    let enter: (UInt8) -> Void
    let press: (UInt8) -> Void
    let letGo: () -> Void

    private static let names = ["C-", "C#", "D-", "D#", "E-", "F-", "F#", "G-", "G#", "A-", "A#", "B-"]
    private static let white = [0, 2, 4, 5, 7, 9, 11]
    /// Black keys and how many white keys lie to their left.
    private static let black = [(1, 1), (3, 2), (6, 4), (8, 5), (10, 6)]

    var body: some View {
        GeometryReader { area in
            let width = area.size.width / CGFloat(octaves * 7)
            ZStack(alignment: .topLeading) {
                ForEach(0..<octaves, id: \.self) { step in
                    ForEach(Array(Self.white.enumerated()), id: \.offset) { index, semitone in
                        key(step, semitone, isBlack: false)
                            .frame(width: width - 2, height: area.size.height)
                            .offset(x: CGFloat(step * 7 + index) * width + 1)
                    }
                }
                ForEach(0..<octaves, id: \.self) { step in
                    ForEach(Self.black, id: \.0) { semitone, whitesBefore in
                        key(step, semitone, isBlack: true)
                            .frame(width: width * 0.64, height: area.size.height * 0.6)
                            .offset(x: (CGFloat(step * 7 + whitesBefore) - 0.32) * width)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func key(_ step: Int, _ semitone: Int, isBlack: Bool) -> some View {
        let note = (octave + step) * 12 + semitone + 1
        let name = "\(Self.names[semitone])\(octave + step)"
        Button { enter(UInt8(note)) } label: {
            RoundedRectangle(cornerRadius: 5)
                .fill(isBlack ? Color.black : Color.white)
                .strokeBorder(.gray, lineWidth: 1)
                .overlay(alignment: .bottom) {
                    if semitone == 0 {
                        Text(name).font(.caption).foregroundStyle(.black).padding(.bottom, 6)
                    }
                }
        }
        .buttonStyle(PianoKeyStyle { $0 ? press(UInt8(note)) : letGo() })
        .disabled(note > Int(SongEditor.notes.upperBound))
        .accessibilityLabel(name)
    }
}

private struct PianoKeyStyle: ButtonStyle {
    let pressed: (Bool) -> Void
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { if configuration.isPressed { RoundedRectangle(cornerRadius: 5).fill(.blue.opacity(0.4)) } }
            .opacity(isEnabled ? 1 : 0.3)
            .onChange(of: configuration.isPressed) { pressed(configuration.isPressed) }
    }
}
