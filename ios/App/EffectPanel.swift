import SwiftUI

/// Sets the volume of the selected cell.
struct VolumeEditor: View {
    let player: Player
    /// Where the slider is while it is dragged; the cell is written at the end.
    @State private var dragged: Double?

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                HStack(spacing: 8) {
                    Text("Volume").font(.panel(17)).engraved()
                    Readout(text: player.volume.map { String(format: "%2d", $0) } ?? "--", color: Theme.volume, height: 18)
                }
                .accessibilityElement()
                .accessibilityLabel(player.volume.map { "Volume \($0) of \(SongEditor.maxVolume)" } ?? "No volume")
                Spacer()
                Button("Clear") { player.set(volume: nil) }.disabled(player.volume == nil)
            }
            .monospacedDigit()
            .frame(height: 32)
            Fader(name: "Volume", value: Binding(get: { dragged ?? Double(player.volume ?? SongEditor.maxVolume) }, set: { dragged = $0 }),
                  range: 0...Double(SongEditor.maxVolume)) { end in
                // A fader let go where it was still sets a missing volume.
                player.set(volume: Int(end))
                dragged = nil
            }
        }
    }
}

/// Sets the effect of the selected cell: its kind from a menu, its two hex
/// digits from a keypad.
struct EffectEditor: View {
    let player: Player
    /// Kept from cell to cell, so one effect can be entered many times.
    @State private var number: UInt8 = 0x0a

    /// The effects the engine plays, by XM number. X is left out: its first digit
    /// must be 1 or 2, which the keypad cannot enter digit by digit.
    private static let xmNames: [(number: UInt8, name: String)] = [
        (0x00, "Arpeggio"), (0x01, "Slide up"), (0x02, "Slide down"), (0x03, "Slide to note"),
        (0x04, "Vibrato"), (0x05, "Slide to note and volume slide"), (0x06, "Vibrato and volume slide"), (0x07, "Tremolo"), (0x08, "Panning"),
        (0x09, "Sample offset"), (0x0a, "Volume slide"), (0x0b, "Jump to position"), (0x0c, "Volume"),
        (0x0d, "Pattern break"), (0x0e, "Extended"), (0x0f, "Speed or tempo"), (0x10, "Global volume"),
        (0x11, "Global volume slide"), (0x14, "Key off"), (0x15, "Envelope position"),
        (0x19, "Panning slide"), (0x1b, "Retrigger with volume"), (0x1d, "Tremor"),
    ]
    private static let names = xmNames + [(0x22, "Panbrello"), (0x23, "Filter")]
    /// An XM cannot store the last two, so only songs that came with more offer them.
    private var offered: [UInt8] { (player.pattern.hasThirdEffect ? Self.names : Self.xmNames).map(\.number) }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                PanelMenu {
                    MenuChoice(choices: offered, chosen: Binding(get: { number }, set: choose), name: Self.label)
                } label: {
                    HStack {
                        Text(Self.label(number)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                    }
                    .foregroundStyle(Theme.effect)
                    .padding(.horizontal, 8)
                    .frame(maxHeight: .infinity)
                    .modifier(Key())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("effect")
                Spacer()
                Text(player.effect.map { "\(Self.letter($0.number))\(String(format: "%02X", $0.operand))" } ?? "...")
                    .monospaced()
                    .foregroundStyle(Theme.effect)
                    .padding(.horizontal, 10)
                    .frame(maxHeight: .infinity)
                    .modifier(Display())
                Button("Clear") { player.set(effect: nil) }.disabled(player.effect == nil)
            }
            .frame(height: 30)
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<2, id: \.self) { row in
                    GridRow {
                        ForEach(0..<8, id: \.self) { column in key(UInt8(row * 8 + column)) }
                    }
                }
            }
        }
        .onChange(of: player.effect, initial: true) { if let effect = player.effect { number = effect.number } }
    }

    private func key(_ digit: UInt8) -> some View {
        Button {
            // Digits come in from the right: 0, then 4, makes 04.
            player.set(effect: .init(number: number, operand: (player.effect?.operand ?? 0) << 4 | digit))
        } label: {
            Text(String(digit, radix: 16, uppercase: true))
                .font(.body.monospaced())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityIdentifier("digit-\(digit)")
    }

    private func choose(_ new: UInt8) {
        number = new
        if let effect = player.effect { player.set(effect: .init(number: new, operand: effect.operand)) }
    }

    private static func letter(_ number: UInt8) -> String { String(number, radix: 36, uppercase: true) }

    private static func label(_ number: UInt8) -> String {
        "\(letter(number)) \(names.first { $0.number == number }?.name ?? "")"
    }
}
