import SwiftUI

/// Enters what belongs where the cursor stands: notes from a piano, an
/// instrument from a list, a volume or an effect.
struct InputPanel: View {
    let player: Player
    let octave: Int
    let octaves: Int

    var body: some View {
        Group {
            switch player.field {
            case .note: Piano(octave: octave, octaves: octaves, enter: player.enter, press: player.press, letGo: player.letGo)
            case .instrument: InstrumentGrid(player: player)
            case .volume: VolumeEditor(player: player).padding(10).frame(maxWidth: 640)
            case .effect, .third: EffectEditor(player: player).padding(8).frame(maxWidth: 640)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// All instruments. The one picked is used for new notes and for the cell.
private struct InstrumentGrid: View {
    let player: Player

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 0)], spacing: 0) {
                ForEach(1...max(player.instruments.count, 1), id: \.self) { number in
                    Button { player.enter(instrument: number) } label: {
                        Text(player.instrumentLabel(number))
                            .font(.footnote.monospaced())
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(KeyStyle(isOn: number == player.instrument))
                    .frame(height: 36)
                }
            }
        }
    }
}

struct Piano: View {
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
            Surface(kind: isBlack ? .ebony : .ivory, radius: 4).equatable()
                .shadow(color: .black.opacity(isBlack ? 0.6 : 0), radius: 2, y: 2)
                .contentShape(.rect)
                .overlay(alignment: .bottom) {
                    if semitone == 0 {
                        // The octave is on the display: letters on a key cannot change.
                        Text(Self.names[semitone].prefix(1)).font(.panel(12, relativeTo: .caption)).foregroundStyle(Theme.engraving).padding(.bottom, 6)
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
            .overlay { if configuration.isPressed { UnevenRoundedRectangle(bottomLeadingRadius: 4, bottomTrailingRadius: 4).fill(Theme.effect.opacity(0.55)) } }
            .opacity(isEnabled ? 1 : 0.3)
            .onChange(of: configuration.isPressed) { pressed(configuration.isPressed) }
    }
}
