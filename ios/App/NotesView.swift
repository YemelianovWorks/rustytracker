import SwiftUI

/// The notes around the one that plays, without anything else a pattern has.
struct NotesView: View {
    let player: Player
    let song: Song
    @State private var busyChannels: [Int] = []

    @Environment(\.displayScale) private var scale

    private static let columnWidth: CGFloat = 42
    private static let rowHeight: CGFloat = 23

    var body: some View {
        GeometryReader { area in
            let pitch = DotMatrix.pitch(columnWidth: 9.6, scale: scale)
            let numbersWidth = pitch.width * 6 * 3
            let channels = busyChannels.prefix(max(Int((area.size.width - numbersWidth) / Self.columnWidth), 1)).sorted()
            let width = (area.size.width - numbersWidth) / CGFloat(max(channels.count, 1))
            let count = PatternView.rowCount(area.size.height, Self.rowHeight)
            let rowHeight = max((area.size.height / CGFloat(count) * scale).rounded(.down) / scale, 1)
            let reach = count / 2
            let current = player.cursor.row
            let rows = player.pattern.rows
            let columns = player.pattern.cellColumns
            let shown = (current - reach..<current + reach + 1).map { rows.indices.contains($0) ? Array(rows[$0].utf8) : [] }
            ZStack {
                Theme.playing.opacity(0.7).frame(height: rowHeight)
                HStack(spacing: 0) {
                    DotMatrix(cells: numbers(rows.count, current, reach), pitch: pitch, rowHeight: rowHeight, left: pitch.width * 3, number: 96)
                        .equatable().frame(width: numbersWidth)
                    ForEach(channels, id: \.self) { channel in
                        let (cells, colors) = notes(shown, channel * columns, reach)
                        DotMatrix(cells: cells, pitch: pitch, rowHeight: rowHeight, left: (width - pitch.width * 17) / 2, colors: colors, number: channel)
                            .equatable().frame(width: width)
                    }
                }
            }
        }
        .task(id: player.opened) { busyChannels = SimpleNote.busiest(in: song) }
        .accessibilityElement()
        .accessibilityLabel("Notes")
    }

    /// Fainter towards the edges.
    private static func strength(_ away: Int, _ reach: Int) -> Double { away == 0 ? 1 : max(0.85 - 0.6 * Double(away) / Double(max(reach, 1)), 0.2) }

    private func numbers(_ count: Int, _ current: Int, _ reach: Int) -> DotCells {
        var cells = DotCells(columns: 2)
        for row in current - reach...current + reach {
            cells.add((0..<count).contains(row) ? String(format: "%02X", row) : "  ", .faint, strength: Self.strength(abs(row - current), reach))
        }
        return cells
    }

    /// The notes of the channel whose cells begin at `start`, each in the colour of its instrument.
    private func notes(_ rows: [[UInt8]], _ start: Int, _ reach: Int) -> (DotCells, [Color]) {
        var cells = DotCells(columns: 3)
        var colors = [Theme.light, .white]
        var instruments: [Int: UInt8] = [:]
        for (index, row) in rows.enumerated() {
            let strength = Self.strength(abs(index - reach), reach)
            guard let note = SimpleNote(row, start) else {
                cells.add(row.isEmpty ? "   " : " . ", .faint, strength: strength * 0.6)
                continue
            }
            var color: UInt8 = 1
            if index != reach {
                // The display has eight colours.
                color = instruments[note.instrument] ?? UInt8(min(colors.count, 7))
                if instruments[note.instrument] == nil, colors.count < 8 { colors.append(Theme.sample(note.instrument)) }
                instruments[note.instrument] = color
            }
            for character in row[start..<start + 3] { cells.add(character, color, strength: strength) }
        }
        return (cells, colors)
    }
}

/// A note as a musician would write it.
struct SimpleNote: Equatable {
    let name: String
    let instrument: Int

    /// Nil if the cell that begins at `start` in a row of pattern text starts no note.
    init?(_ row: [UInt8], _ start: Int) {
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
                for channel in 0..<song.channels where SimpleNote(cells, channel * song.cellColumns) != nil { counts[channel] += 1 }
            }
        }
        return counts.indices.filter { counts[$0] > 0 }.sorted { (counts[$0], -$0) > (counts[$1], -$1) }
    }
}
