import RustyTrackerBridge
import SwiftUI

/// The parts of a cell the cursor can stand on.
enum CellField: Int, CaseIterable {
    case note, instrument, volume, effect

    /// Where the part is in the text of a cell: "C-4 01 C40 A0F".
    var columns: Range<Int> {
        switch self {
        case .note: 0..<3
        case .instrument: 4..<6
        case .volume: 7..<10
        case .effect: 11..<14
        }
    }

    var color: Color {
        switch self {
        case .note: Theme.note
        case .instrument: Theme.instrument
        case .volume: Theme.volume
        case .effect: Theme.effect
        }
    }

    /// The part closest to a column of text.
    init(column: Int) {
        self = Self.allCases.last { column >= $0.columns.lowerBound } ?? .note
    }
}

/// One pattern, ready to draw. Styling text is slow, so a row is styled when it
/// first comes into view and then kept.
@MainActor
struct PatternPage {
    nonisolated static let cellColumns = Int(RT_CELL_COLUMNS)

    let rows: [String]
    private let styled = StyledRows()

    init(rows: [String]) { self.rows = rows }

    func line(_ row: Int) -> AttributedString {
        if let line = styled.lines[row] { return line }
        let line = Self.style(rows[row])
        styled.lines[row] = line
        return line
    }

    private final class StyledRows {
        var lines: [Int: AttributedString] = [:]
    }

    private static func style(_ row: String) -> AttributedString {
        let characters = Array(row)
        var line = AttributedString()
        for start in stride(from: 0, to: characters.count, by: cellColumns) {
            var column = 0
            for field in CellField.allCases {
                line += AttributedString(String(characters[start + column..<start + field.columns.lowerBound]))
                let text = String(characters[start + field.columns.lowerBound..<start + field.columns.upperBound])
                var part = AttributedString(text)
                part.foregroundColor = text.allSatisfy { $0 == "." } ? Theme.light.opacity(0.55) : field.color
                line += part
                column = field.columns.upperBound
            }
            line += AttributedString(String(characters[start + column..<start + cellColumns]))
        }
        return line
    }
}

/// Shows a pattern with the current row held in the middle, as trackers do.
struct PatternView: View {
    let player: Player
    let channels: Int

    @AppStorage("patternFontSize") private var fontSize = 12.0
    @State private var fontSizeBeforePinch: Double?
    @State private var rowBeforeDrag: Int?

    private var page: PatternPage { player.pattern }
    private var cursor: SongEditor.Cell { player.cursor }
    private var font: Font { .system(size: fontSize, weight: .medium, design: .monospaced) }
    /// Every glyph of the system's monospaced font has the same advance.
    private var columnWidth: CGFloat {
        ("0" as NSString).size(withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .medium)]).width
    }
    private var cellWidth: CGFloat { columnWidth * CGFloat(PatternPage.cellColumns) }
    private var rowHeight: CGFloat { (fontSize * 1.5).rounded() }
    private let headerHeight: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            rowNumbers.frame(width: columnWidth * 3.5)
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(spacing: 0) {
                        channelHeaders.frame(height: headerHeight)
                        cells
                    }
                    .frame(width: cellWidth * CGFloat(channels))
                }
                .onChange(of: cursor.channel) { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(cursor.channel) } }
            }
        }
        .simultaneousGesture(dragRows, isEnabled: !player.isPlaying)
        .simultaneousGesture(pinch)
        .background(Theme.ink)
        .clipped()
    }

    // MARK: Channels

    private var channelHeaders: some View {
        HStack(spacing: 0) {
            ForEach(0..<channels, id: \.self) { channel in
                let isMuted = player.isMuted(channel)
                Button { player.toggleMute(channel) } label: {
                    HStack(spacing: 4) {
                        Text("\(channel + 1)").bold()
                        if isMuted { Image(systemName: "speaker.slash.fill").imageScale(.small) }
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(isMuted ? Theme.light : Theme.note)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(Bevel(isSunken: isMuted, fill: isMuted ? Theme.shade : Theme.chrome))
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Solo", systemImage: "headphones") { player.solo(channel) }
                    Button("Unmute all", systemImage: "speaker.wave.2") { player.unmuteAll() }
                    Divider()
                    ChannelButtons(player: player, channel: channel)
                }
                .accessibilityLabel("Channel \(channel + 1)")
                .accessibilityValue(isMuted ? "Muted" : "")
                .frame(width: cellWidth)
                .id(channel)
            }
        }
    }

    private var rowNumbers: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: headerHeight).modifier(Bevel())
            Canvas { context, size in
                drawRows(context, size) { row, center in
                    let text = Text(String(format: "%02X", row)).font(font).foregroundStyle(row % 4 == 0 || row == cursor.row ? Theme.note : Theme.light)
                    context.draw(text, at: CGPoint(x: size.width / 2, y: center))
                }
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Touch

    /// Moves through the rows. Sideways drags are left to the scroll view.
    private var dragRows: some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { drag in
                guard fontSizeBeforePinch == nil else { return }
                let start = rowBeforeDrag ?? cursor.row
                if rowBeforeDrag == nil {
                    guard abs(drag.translation.height) > abs(drag.translation.width) else { return }
                    rowBeforeDrag = start
                }
                player.moveCursor(row: start - Int((drag.translation.height / rowHeight).rounded()))
            }
            .onEnded { _ in rowBeforeDrag = nil }
    }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { pinch in
                let start = fontSizeBeforePinch ?? fontSize
                fontSizeBeforePinch = start
                fontSize = min(max((start * pinch.magnification).rounded(), 8), 22)
            }
            .onEnded { _ in fontSizeBeforePinch = nil }
    }

    private var cells: some View {
        GeometryReader { area in
            canvas.gesture(SpatialTapGesture().onEnded { tap in
                let row = cursor.row + Int(((tap.location.y - area.size.height / 2) / rowHeight).rounded())
                // Text starts one column into the cell.
                let column = Int(tap.location.x / columnWidth)
                player.field = CellField(column: column % PatternPage.cellColumns - 1)
                player.moveCursor(row: row, channel: column / PatternPage.cellColumns)
            })
        }
        .accessibilityElement()
        .accessibilityIdentifier("pattern")
        .accessibilityLabel("Pattern")
        .accessibilityValue(page.rows.indices.contains(cursor.row) ? page.rows[cursor.row] : "")
    }

    // MARK: Drawing

    private var canvas: some View {
        Canvas { context, size in
            drawRows(context, size) { row, center in
                if let block = player.block, block.rows.contains(row) {
                    let marked = CGRect(x: CGFloat(block.channels.lowerBound) * cellWidth, y: center - rowHeight / 2,
                                        width: CGFloat(block.channels.count) * cellWidth, height: rowHeight)
                    context.fill(Path(marked), with: .color(Theme.instrument.opacity(0.35)))
                }
                if row == cursor.row {
                    let columns = player.field.columns
                    let field = CGRect(x: CGFloat(cursor.channel) * cellWidth + CGFloat(columns.lowerBound + 1) * columnWidth - 2,
                                       y: center - rowHeight / 2, width: CGFloat(columns.count) * columnWidth + 4, height: rowHeight)
                    context.fill(Path(field), with: .color(Theme.cursor.opacity(0.45)))
                    context.stroke(Path(field.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.cursor))
                }
                context.draw(Text(page.line(row)).font(font), at: CGPoint(x: columnWidth, y: center), anchor: .leading)
            }
            for channel in 1..<max(channels, 2) {
                let border = CGRect(x: CGFloat(channel) * cellWidth - 0.5, y: 0, width: 1, height: size.height)
                context.fill(Path(border), with: .color(Theme.chrome))
            }
        }
    }

    /// Calls `draw` for the rows that fit, after filling in their backgrounds.
    private func drawRows(_ context: GraphicsContext, _ size: CGSize, draw: (Int, CGFloat) -> Void) {
        let reach = Int(size.height / rowHeight / 2) + 1
        for row in page.rows.indices.clamped(to: cursor.row - reach..<cursor.row + reach + 1) {
            let center = size.height / 2 + CGFloat(row - cursor.row) * rowHeight
            let band = Path(CGRect(x: 0, y: center - rowHeight / 2, width: size.width, height: rowHeight))
            if row == cursor.row {
                context.fill(band, with: .color(Theme.playing))
            } else if row % 4 == 0 {
                context.fill(band, with: .color(Theme.chrome.opacity(row % 16 == 0 ? 0.6 : 0.3)))
            }
            draw(row, center)
        }
    }
}

/// Changes the number of channels, for menus.
struct ChannelButtons: View {
    let player: Player
    let channel: Int

    var body: some View {
        let channels = player.song?.channels ?? 0
        Button("Add channel after \(channel + 1)", systemImage: "plus.rectangle.portrait") { player.addChannel(after: channel) }
            .disabled(channels >= SongEditor.mostChannels)
        Button("Move channel \(channel + 1) left", systemImage: "arrow.left") { player.moveChannel(channel, by: -1) }
            .disabled(channel == 0)
        Button("Move channel \(channel + 1) right", systemImage: "arrow.right") { player.moveChannel(channel, by: 1) }
            .disabled(channel + 1 >= channels)
        Button("Delete channel \(channel + 1)", systemImage: "trash", role: .destructive) { player.removeChannel(channel) }
            .disabled(channels <= 1)
    }
}
