import SwiftUI

/// The notes around the one that plays as pictures, and the whole pattern beside them.
struct NotesView: View {
    let player: Player
    let song: Song
    let picture: SongPicture?
    @AppStorage(NoteLook.key) private var look = NoteLook.segments

    @Environment(\.displayScale) private var scale

    private static let columnWidth: CGFloat = 42
    private static let rowHeight: CGFloat = 23
    private static let ribbonWidth: CGFloat = 54

    var body: some View {
        GeometryReader { area in
            let pitch = DotMatrix.pitch(columnWidth: 9.6, scale: scale)
            let numbersWidth = pitch.width * 6 * 3
            let space = area.size.width - numbersWidth - Self.ribbonWidth
            let channels = (picture?.busiest ?? Array(0..<song.channels)).prefix(max(Int(space / Self.columnWidth), 1)).sorted()
            let width = space / CGFloat(max(channels.count, 1))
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
                    ZStack {
                        if let picture {
                            NoteLanes(look: look, cells: picture.rows(current - reach..<current + reach + 1, at: player.cursor.order, in: channels),
                                      ranges: picture.ranges(of: channels), rows: count, rowHeight: rowHeight, now: reach)
                                .equatable()
                        }
                        HStack(spacing: 0) {
                            ForEach(channels, id: \.self) { channel in
                                DotMatrix(cells: names(shown, channel * columns, reach), pitch: pitch, rowHeight: rowHeight,
                                          left: (width - pitch.width * 17) / 2, number: channel)
                                    .equatable().frame(width: width)
                            }
                        }
                        FlowLines(page: player.pattern, shown: current - reach..<current + reach + 1, rowHeight: rowHeight)
                    }
                    if let picture {
                        PatternRibbon(picture: picture, order: player.cursor.order, row: current, rows: rows.count, isPlaying: true)
                            .frame(width: Self.ribbonWidth)
                    }
                }
            }
        }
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

    /// Whether the cell that begins at `start` in a row of pattern text starts a note.
    static func startsNote(_ row: [UInt8], _ start: Int) -> Bool {
        row.count >= start + 3 && (UInt8(ascii: "A")...UInt8(ascii: "G")).contains(row[start])
    }

    /// The names of the notes of the channel whose cells begin at `start`.
    private func names(_ rows: [[UInt8]], _ start: Int, _ reach: Int) -> DotCells {
        var cells = DotCells(columns: 3)
        for (index, row) in rows.enumerated() {
            guard Self.startsNote(row, start) else { cells.add("   ", .faint, strength: 0); continue }
            let tint = index == reach ? DotCells.Tint.bright : .note
            for character in row[start..<start + 3] { cells.add(character, tint.rawValue, strength: Self.strength(abs(index - reach), reach)) }
        }
        return cells
    }
}
