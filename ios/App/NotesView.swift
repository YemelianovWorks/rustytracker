import SwiftUI

/// The notes around the one that plays, without anything else a pattern has.
struct NotesView: View {
    let player: Player
    let song: Song
    @State private var busyChannels: [Int] = []

    private static let columnWidth: CGFloat = 40
    private static let rowHeight: CGFloat = 19

    var body: some View {
        GeometryReader { area in
            let channels = busyChannels.prefix(max(Int(area.size.width / Self.columnWidth), 1)).sorted()
            Canvas { context, size in draw(channels, player.pattern.rows, at: player.cursor.row, size, context) }
        }
        .background(Theme.ink)
        .task(id: player.opened) { busyChannels = SimpleNote.busiest(in: song) }
        .accessibilityElement()
        .accessibilityLabel("Notes")
    }

    private func draw(_ channels: [Int], _ rows: [String], at current: Int, _ size: CGSize, _ context: GraphicsContext) {
        guard !channels.isEmpty else { return }
        let width = size.width / CGFloat(channels.count)
        let middle = size.height / 2
        let bar = CGRect(x: 0, y: middle - Self.rowHeight / 2, width: size.width, height: Self.rowHeight)
        context.fill(Path(bar), with: .color(Theme.playing.opacity(0.55)))
        let around = Int(middle / Self.rowHeight) + 1
        for row in max(current - around, 0)..<max(min(current + around + 1, rows.count), max(current - around, 0)) {
            let cells = Array(rows[row].utf8)
            let y = middle + CGFloat(row - current) * Self.rowHeight
            let isCurrent = row == current
            // Fainter towards the edges.
            let strength = isCurrent ? 1 : max(0.75 - 0.6 * Double(abs(row - current)) / Double(around), 0.1)
            for (column, channel) in channels.enumerated() {
                let place = CGPoint(x: (CGFloat(column) + 0.5) * width, y: y)
                guard let note = SimpleNote(cells, channel) else {
                    context.fill(Path(ellipseIn: CGRect(x: place.x - 1, y: place.y - 1, width: 2, height: 2)), with: .color(Theme.light.opacity(strength * 0.6)))
                    continue
                }
                let text = Text(note.name).font(.system(size: isCurrent ? 14 : 12, weight: isCurrent ? .bold : .medium, design: .rounded))
                    .foregroundStyle(isCurrent ? Color.white : Theme.sample(note.instrument).opacity(strength))
                context.draw(text, at: place)
            }
        }
    }
}

/// A note as a musician would write it.
struct SimpleNote: Equatable {
    let name: String
    let instrument: Int

    /// Nil if the cell of a row of pattern text starts no note.
    init?(_ row: [UInt8], _ channel: Int) {
        let start = channel * PatternPage.cellColumns
        guard row.count >= start + 6, (UInt8(ascii: "A")...UInt8(ascii: "G")).contains(row[start]) else { return nil }
        let letter = String(UnicodeScalar(row[start]))
        let sharp = row[start + 1] == UInt8(ascii: "#") ? "♯" : ""
        name = letter + sharp + String(UnicodeScalar(row[start + 2]))
        instrument = Int(String(decoding: row[start + 4..<start + 6], as: UTF8.self), radix: 16) ?? 0
    }

    /// The channels of a song, those with the most notes first.
    @MainActor
    static func busiest(in song: Song) -> [Int] {
        var counts = [Int](repeating: 0, count: song.channels)
        for order in 0..<song.orders {
            for row in song.patternRows(atOrder: order) {
                let cells = Array(row.utf8)
                for channel in 0..<song.channels where SimpleNote(cells, channel) != nil { counts[channel] += 1 }
            }
        }
        return counts.indices.filter { counts[$0] > 0 }.sorted { (counts[$0], -$0) > (counts[$1], -$1) }
    }
}
