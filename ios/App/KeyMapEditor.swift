import SwiftUI

/// Gives keys to the samples of an instrument. Every octave is a row; a drag
/// from one key to another gives all keys between them to the picked sample.
struct KeyMapEditor: View {
    let player: Player
    @Binding var slot: Int
    let isWide: Bool

    @State private var dragged: ClosedRange<Int>?

    var body: some View {
        let samples = player.sampleSlots
        let keys = player.read { $0.keyMap(of: $1) } ?? []
        let picked = samples.contains(slot) ? slot : samples.first
        let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            KeyGrid(keys: shown(keys, picked), dragged: $dragged) { range in
                if let picked { player.editInstrument { $0.map(keys: range, to: picked, of: $1) } }
            }
            .disabled(picked == nil)
            VStack(spacing: 0) {
                Text(hint(samples)).font(.footnote).foregroundStyle(Theme.light).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(samples, id: \.self) { sample in row(sample, keys, isPicked: sample == picked) }
                    }
                }
                Button { if let picked { player.editInstrument { $0.map(keys: 0...SongEditor.keys - 1, to: picked, of: $1) } } } label: {
                    Text("All keys to this sample").font(.footnote)
                }
                .buttonStyle(BevelButtonStyle(fills: true))
                .frame(height: 36)
                .disabled(picked == nil)
            }
            .frame(maxWidth: isWide ? 300 : .infinity, maxHeight: isWide ? .infinity : 190)
        }
    }

    private func hint(_ samples: [Int]) -> String {
        switch samples.count {
        case 0: "This instrument has no sample yet."
        case 1: "All keys play one sample. Add another on the Sample page."
        default: "Pick a sample, then drag over the keys that should play it."
        }
    }

    /// The keys as they will be when the finger is lifted.
    private func shown(_ keys: [Int?], _ picked: Int?) -> [Int?] {
        guard let dragged, let picked else { return keys }
        return keys.indices.map { dragged.contains($0) ? picked : keys[$0] }
    }

    private func row(_ sample: Int, _ keys: [Int?], isPicked: Bool) -> some View {
        let count = keys.count { $0 == sample }
        return Button { slot = sample } label: {
            HStack(spacing: 8) {
                Text("\(sample + 1)").font(.footnote.monospaced().bold()).foregroundStyle(Theme.ink)
                    .frame(width: 26, height: 22).background(Theme.sample(sample), in: .rect(cornerRadius: 3))
                Text(player.read { $0.sampleName(sample, of: $1) } ?? "").font(.footnote).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count) \(count == 1 ? "key" : "keys")").font(.footnote.monospaced())
            }
            .padding(.horizontal, 8)
        }
        .buttonStyle(BevelButtonStyle(isOn: isPicked, fills: true))
        .frame(height: 36)
        .accessibilityLabel("Sample \(sample + 1)")
        .accessibilityValue("\(count) keys")
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}

/// All keys, low octaves at the bottom. Dragging along the octave numbers takes
/// whole octaves.
private struct KeyGrid: View {
    let keys: [Int?]
    @Binding var dragged: ClosedRange<Int>?
    let give: (ClosedRange<Int>) -> Void

    private static let octaves = SongEditor.keys / 12
    private static let numbers: CGFloat = 28

    var body: some View {
        GeometryReader { area in
            let cell = CGSize(width: (area.size.width - Self.numbers) / 12, height: area.size.height / CGFloat(Self.octaves))
            let (keys, dragged) = (keys, dragged)
            Canvas { context, size in
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.ink))
                for octave in 0..<SongEditor.keys / 12 {
                    let y = CGFloat(SongEditor.keys / 12 - 1 - octave) * cell.height
                    context.draw(Text("\(octave)").font(.caption.monospaced()).foregroundStyle(Theme.light), at: CGPoint(x: 14, y: y + cell.height / 2))
                    for semitone in 0..<12 {
                        let key = octave * 12 + semitone
                        let place = CGRect(x: 28 + CGFloat(semitone) * cell.width, y: y, width: cell.width, height: cell.height).insetBy(dx: 1, dy: 1)
                        let sample = keys.indices.contains(key) ? keys[key] : nil
                        let isBlack = [1, 3, 6, 8, 10].contains(semitone)
                        context.fill(Path(place), with: .color(sample.map { Theme.sample($0).opacity(isBlack ? 0.55 : 0.9) } ?? Theme.chrome))
                        if dragged?.contains(key) == true { context.stroke(Path(place), with: .color(Theme.cursor), lineWidth: 2) }
                        if let sample {
                            context.draw(Text("\(sample + 1)").font(.caption.monospaced()).foregroundStyle(isBlack ? Theme.note : Theme.ink), at: CGPoint(x: place.midX, y: place.midY))
                        }
                    }
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    let (start, end) = (touched(drag.startLocation, cell), touched(drag.location, cell))
                    self.dragged = min(start.lowerBound, end.lowerBound)...max(start.upperBound, end.upperBound)
                }
                .onEnded { _ in
                    if let range = self.dragged { give(range) }
                    self.dragged = nil
                })
        }
        .accessibilityElement()
        .accessibilityLabel("Keys")
        .accessibilityValue(SongEditor.describe(keys: keys))
    }

    /// The key under a finger, or a whole octave at its number.
    private func touched(_ place: CGPoint, _ cell: CGSize) -> ClosedRange<Int> {
        let row = min(max(Int(place.y / max(cell.height, 1)), 0), Self.octaves - 1)
        let first = (Self.octaves - 1 - row) * 12
        if place.x < Self.numbers { return first...first + 11 }
        let key = first + min(Int((place.x - Self.numbers) / max(cell.width, 1)), 11)
        return key...key
    }
}
