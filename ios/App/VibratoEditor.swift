import SwiftUI

/// Sets the vibrato an instrument puts on all of its notes, and shows how the
/// pitch of a note moves.
struct VibratoEditor: View {
    let player: Player
    let isWide: Bool
    /// The value under a dragged slider, so that the curve follows it.
    @State private var dragged: SongEditor.Vibrato?

    /// Sliders end where trackers end.
    private static let depths = 0...15
    private static let speeds = 0...63
    private static let ticks = 128

    var body: some View {
        let vibrato = player.read { $0.vibrato(of: $1) } ?? .init()
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            graph(dragged ?? vibrato)
            ScrollView { controls(vibrato).padding(8) }
                .frame(maxWidth: isWide ? 360 : .infinity, maxHeight: isWide ? .infinity : 170)
        }
    }

    private func graph(_ vibrato: SongEditor.Vibrato) -> some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.ink))
            let middle = size.height / 2
            context.fill(Path(CGRect(x: 0, y: middle, width: size.width, height: 1)), with: .color(Theme.chrome))
            let reach = middle - 14
            var line = Path()
            for x in stride(from: 0, through: size.width, by: 1) {
                let bend = vibrato.bend(atTick: Double(x / max(size.width, 1)) * Double(Self.ticks))
                let place = CGPoint(x: x, y: middle - reach * CGFloat(min(bend / Double(Self.depths.upperBound), 1)))
                if x == 0 { line.move(to: place) } else { line.addLine(to: place) }
            }
            context.stroke(line, with: .color(vibrato.isOn ? Theme.instrument : Theme.light), lineWidth: 2)
        }
        .accessibilityElement()
        .accessibilityLabel("Vibrato")
        .accessibilityValue(vibrato.isOn ? "Depth \(vibrato.depth), speed \(vibrato.speed)" : "Off")
    }

    private func controls(_ vibrato: SongEditor.Vibrato) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 0) {
                shape("Sine", .sine, vibrato)
                shape("Square", .square, vibrato)
                shape("Falling", .rampDown, vibrato)
                shape("Rising", .rampUp, vibrato)
            }
            .frame(height: 36)
            slider("Depth", vibrato, \.depth, Self.depths)
            slider("Speed", vibrato, \.speed, Self.speeds)
            slider("Fade in", vibrato, \.sweep, 0...255) { $0 == 0 ? "None" : "\($0) ticks" }
        }
    }

    private func shape(_ name: String, _ shape: SongEditor.Vibrato.Shape, _ vibrato: SongEditor.Vibrato) -> some View {
        Button { set(vibrato) { $0.shape = shape } } label: { Text(name).font(.footnote) }
            .buttonStyle(BevelButtonStyle(isOn: vibrato.shape == shape, fills: true))
            .accessibilityAddTraits(vibrato.shape == shape ? .isSelected : [])
    }

    private func slider(_ name: String, _ vibrato: SongEditor.Vibrato, _ value: WritableKeyPath<SongEditor.Vibrato, Int>, _ range: ClosedRange<Int>,
                        text: @escaping (Int) -> String = { "\($0)" }) -> some View {
        func changed(_ new: Int) -> SongEditor.Vibrato {
            var copy = vibrato
            copy[keyPath: value] = new
            return copy
        }
        return ValueSlider(name: name, value: vibrato[keyPath: value], range: range, text: text, whileDragging: { dragged = $0.map(changed) }) { new in
            player.editInstrument { $0.set(changed(new), of: $1) }
        }
    }

    private func set(_ vibrato: SongEditor.Vibrato, _ change: (inout SongEditor.Vibrato) -> Void) {
        var new = vibrato
        change(&new)
        player.editInstrument { $0.set(new, of: $1) }
    }
}
