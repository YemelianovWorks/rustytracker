import SwiftUI

/// The parts of a cell the cursor can stand on.
enum CellField: Int, CaseIterable {
    case note, instrument, volume, effect, third

    /// Where the part is in the text of a cell: "C-4 01 C40 A0F", and
    /// a third effect if it came from Impulse Tracker.
    var columns: Range<Int> {
        switch self {
        case .note: 0..<3
        case .instrument: 4..<6
        case .volume: 7..<10
        case .effect: 11..<14
        case .third: 15..<18
        }
    }

    var tint: DotCells.Tint {
        switch self {
        case .note: .note
        case .instrument: .instrument
        case .volume: .volume
        case .effect, .third: .effect
        }
    }
}

/// One pattern as text.
struct PatternPage {
    /// Characters a cell takes, unless it has a third effect.
    static let leastColumns = 16

    let rows: [String]
    let cellColumns: Int
    /// The parts of these cells.
    let fields: [CellField]
    private let characters: [[UInt8]]
    /// Where the song does not simply go on to the next row.
    let flow: [Int: Flow]

    enum Flow {
        case leaves, tempo
        var color: Color { self == .leaves ? .red : Theme.cursor }
    }

    var hasThirdEffect: Bool { fields.contains(.third) }

    init(rows: [String], cellColumns: Int) {
        self.rows = rows
        self.cellColumns = cellColumns
        fields = CellField.allCases.filter { $0.columns.upperBound <= cellColumns }
        let characters = rows.map { Array($0.utf8) }
        self.characters = characters
        let effects = fields.filter { $0 == .effect || $0 == .third }.map(\.columns.lowerBound)
        flow = characters.indices.reduce(into: [:]) { flow, row in
            let text = characters[row]
            for cell in stride(from: 0, to: text.count - cellColumns + 1, by: cellColumns) {
                for effect in effects {
                    switch (text[cell + effect], text[cell + effect + 1]) {
                    case (UInt8(ascii: "B"), _), (UInt8(ascii: "D"), _), (UInt8(ascii: "E"), UInt8(ascii: "6")): flow[row] = .leaves
                    case (UInt8(ascii: "F"), _) where flow[row] == nil: flow[row] = .tempo
                    default: break
                    }
                }
            }
        }
    }

    /// The part closest to a column of a cell's text.
    func field(at column: Int) -> CellField { fields.last { column >= $0.columns.lowerBound } ?? .note }

    /// What the display of a channel shows for these rows; places for rows outside the pattern are dark.
    /// With `onlyNotes` that is their names, and nothing where there is none.
    func cells(_ shown: Range<Int>, channel: Int, onlyNotes: Bool = false) -> DotCells {
        let cellColumns = onlyNotes ? PatternView.narrowColumns : cellColumns
        let fields = onlyNotes ? [.note] : fields
        var cells = DotCells(columns: cellColumns)
        for row in shown {
            let start = channel * self.cellColumns
            let text = characters.indices.contains(row) && characters[row].count >= start + self.cellColumns ? characters[row][start..<start + self.cellColumns] : nil
            var column = 0
            for field in fields {
                cells.addGap(field.columns.lowerBound - column)
                let part = text.map { $0[start + field.columns.lowerBound..<start + field.columns.upperBound] }
                let isEmpty = part?.allSatisfy { $0 == UInt8(ascii: ".") } ?? true
                for place in field.columns {
                    cells.add(part?[start + place] ?? UInt8(ascii: " "), (isEmpty ? .faint : field.tint).rawValue, strength: isEmpty ? (onlyNotes ? 0 : 0.55) : 1)
                }
                column = field.columns.upperBound
            }
            cells.addGap(cellColumns - column)
        }
        return cells
    }
}

/// Shows a pattern with the current row held in the middle, as trackers do.
struct PatternView: View {
    let player: Player
    let channels: Int

    @AppStorage("patternFontSize") private var fontSize = 12.0
    @AppStorage(Self.picturesKey) private var showsPicture = false
    @AppStorage(NoteLook.key) private var look = NoteLook.segments
    @State private var picture: SongPicture?
    @State private var fontSizeBeforePinch: Double?
    @State private var rowBeforeDrag: Int?

    private var page: PatternPage { player.pattern }
    private var cursor: SongEditor.Cell { player.cursor }
    @Environment(\.displayScale) private var scale
    private var pitch: CGSize { DotMatrix.pitch(columnWidth: fontSize * 0.62, scale: scale) }
    private var columnWidth: CGFloat { pitch.width * 6 }
    private var cellWidth: CGFloat { columnWidth * CGFloat(page.cellColumns) }
    /// Among pictures only the channel with the cursor has its figures.
    nonisolated static let narrowColumns = 5
    static let picturesKey = "showsNotePictures"
    private var narrowWidth: CGFloat { columnWidth * CGFloat(Self.narrowColumns) }
    private func isNarrow(_ channel: Int) -> Bool { showsPicture && channel != cursor.channel }
    private func width(_ channel: Int) -> CGFloat { isNarrow(channel) ? narrowWidth : cellWidth }
    private func left(_ channel: Int) -> CGFloat {
        showsPicture ? CGFloat(channel) * narrowWidth + (channel > cursor.channel ? cellWidth - narrowWidth : 0) : CGFloat(channel) * cellWidth
    }
    /// How high the rows would like to be. They grow until an odd number fills the
    /// display, so that none is cut and the current one is in the middle.
    private var leastRowHeight: CGFloat { max((fontSize * 1.5).rounded(), (pitch.height * 10).rounded()) }
    private var rowCount: Int { Self.rowCount(cellsHeight, leastRowHeight) }
    private var rowHeight: CGFloat { max((cellsHeight / CGFloat(rowCount) * scale).rounded(.down) / scale, 1) }
    @State private var cellsHeight: CGFloat = 0

    static func rowCount(_ height: CGFloat, _ least: CGFloat) -> Int { max((Int(height / least) - 1) / 2 * 2 + 1, 1) }

    private let headerHeight: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            rowNumbers.frame(width: columnWidth * 3)
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(spacing: 0) {
                        channelHeaders.frame(height: headerHeight)
                        cells
                    }
                    .frame(width: left(channels - 1) + width(channels - 1))
                }
                .onChange(of: cursor.channel) { withAnimation(.easeOut(duration: 0.15)) { scroll.scrollTo(cursor.channel) } }
            }
            if showsPicture, let picture { ribbon(picture) }
        }
        .simultaneousGesture(dragRows, isEnabled: !player.isPlaying)
        .simultaneousGesture(pinch)
        .modifier(Display(keys: headerHeight))
        .onChange(of: player.opened) { picture = nil }
        .task(id: [showsPicture ? 1 : 0, player.opened, player.edits]) {
            guard showsPicture else { return }
            // Notes typed quickly are drawn together.
            if picture != nil { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            let drawn = await player.drawn()
            if !Task.isCancelled { picture = drawn }
        }
    }

    /// The whole pattern. A touch moves there.
    private func ribbon(_ picture: SongPicture) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: headerHeight).modifier(Key())
            GeometryReader { area in
                PatternRibbon(picture: picture, order: cursor.order, row: cursor.row, rows: page.rows.count, isPlaying: player.isPlaying)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { touch in
                        guard !player.isPlaying else { return }
                        player.moveCursor(row: Int(touch.location.y / area.size.height * CGFloat(page.rows.count)))
                    })
            }
        }
        .frame(width: 44)
    }

    // MARK: Channels

    private var channelHeaders: some View {
        HStack(spacing: 0) {
            ForEach(0..<channels, id: \.self) { channel in
                let isMuted = player.isMuted(channel)
                Group {
                    HStack(spacing: 4) {
                        Text("\(channel + 1)").bold()
                        if isMuted { Image(systemName: "speaker.slash.fill").imageScale(.small) }
                    }
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(isMuted ? Theme.light : Theme.note)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(Key(isPressed: isMuted))
                }
                .modifier(HeldMenu(name: "Channel menu", tapped: { player.toggleMute(channel) }) {
                    Button("Solo", systemImage: "headphones") { player.solo(channel) }
                    Button("Unmute all", systemImage: "speaker.wave.2") { player.unmuteAll() }
                    MenuLine()
                    ChannelButtons(player: player, channel: channel)
                })
                .accessibilityLabel("Channel \(channel + 1)")
                .accessibilityValue(isMuted ? "Muted" : "")
                .frame(width: width(channel))
                .id(channel)
            }
        }
    }

    private var rowNumbers: some View {
        VStack(spacing: 0) {
            Button { showsPicture.toggle() } label: {
                Image(systemName: showsPicture ? "capsule.portrait.fill" : "capsule.portrait")
                    .font(.footnote)
                    .foregroundStyle(showsPicture ? Theme.engraving : Theme.note)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(Key(isOn: showsPicture))
            }
            .buttonStyle(.plain)
            .frame(height: headerHeight)
            .accessibilityLabel("Draw the notes")
            .accessibilityValue(showsPicture ? "On" : "Off")
            GeometryReader { area in
                let shown = shownRows
                Canvas { context, size in drawRows(context, size) { _, _ in } }
                    .overlay { DotMatrix(cells: numbers(shown), pitch: pitch, rowHeight: rowHeight, left: columnWidth / 2, number: 96).equatable() }
                    .sunken()
            }
            .clipped()
            .accessibilityHidden(true)
        }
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
            let shown = shownRows
            canvas.overlay {
                // Only the channels in view are drawn.
                LazyHStack(spacing: 0) {
                    ForEach(0..<channels, id: \.self) { channel in
                        DotMatrix(cells: page.cells(shown, channel: channel, onlyNotes: isNarrow(channel)), pitch: pitch, rowHeight: rowHeight, left: columnWidth, number: channel)
                            .equatable()
                            .background(alignment: .leading) { lanes(shown, channel) }
                            .frame(width: width(channel))
                    }
                }
                if showsPicture { FlowLines(page: page, shown: shown, rowHeight: rowHeight) }
            }
            .sunken()
            .gesture(SpatialTapGesture().onEnded { tap in
                let row = cursor.row + Int(((tap.location.y - area.size.height / 2) / rowHeight).rounded())
                let channel = (0..<channels).last { left($0) <= tap.location.x } ?? 0
                // Text starts one column into the cell.
                player.field = isNarrow(channel) ? .note : page.field(at: Int((tap.location.x - left(channel)) / columnWidth) - 1)
                player.moveCursor(row: row, channel: channel)
            })
        }
        // Not over the keys above.
        .clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cellsHeight = $0 }
        .accessibilityElement()
        .accessibilityIdentifier("pattern")
        .accessibilityLabel("Pattern")
        .accessibilityValue(page.rows.indices.contains(cursor.row) ? page.rows[cursor.row] : "")
    }

    // MARK: Drawing

    /// The notes of a channel, under their names.
    @ViewBuilder private func lanes(_ shown: Range<Int>, _ channel: Int) -> some View {
        if showsPicture, let picture, channel < picture.channels {
            NoteLanes(look: look, cells: picture.rows(shown, at: cursor.order, in: [channel]), ranges: picture.ranges(of: [channel]), rows: shown.count,
                      rowHeight: rowHeight, now: player.isPlaying ? shown.count / 2 : nil)
                .equatable()
                .frame(width: narrowWidth)
        }
    }

    private var canvas: some View {
        Canvas { context, size in
            drawRows(context, size) { row, center in
                if let block = player.block, block.rows.contains(row) {
                    let marked = CGRect(x: left(block.channels.lowerBound), y: center - rowHeight / 2,
                                        width: left(block.channels.upperBound) + width(block.channels.upperBound) - left(block.channels.lowerBound), height: rowHeight)
                    context.fill(Path(marked), with: .color(Theme.instrument.opacity(0.35)))
                }
                if row == cursor.row {
                    let columns = player.field.columns
                    let field = CGRect(x: left(cursor.channel) + CGFloat(columns.lowerBound + 1) * columnWidth - 2,
                                       y: center - rowHeight / 2, width: CGFloat(columns.count) * columnWidth + 4, height: rowHeight)
                    context.fill(Path(field), with: .color(Theme.cursor.opacity(0.45)))
                    context.stroke(Path(field.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.cursor))
                }
            }
            for channel in 1..<max(channels, 2) {
                let border = CGRect(x: left(channel) - 0.5, y: 0, width: 1, height: size.height)
                context.fill(Path(border), with: .color(Theme.chrome))
            }
        }
    }

    /// An odd number of rows, with the current one in the middle.
    private var shownRows: Range<Int> {
        let reach = rowCount / 2
        return cursor.row - reach..<cursor.row + reach + 1
    }

    private func numbers(_ shown: Range<Int>) -> DotCells {
        var cells = DotCells(columns: 2)
        for row in shown {
            let text = page.rows.indices.contains(row) ? String(format: "%02X", row) : "  "
            cells.add(text, row % 4 == 0 || row == cursor.row ? .note : .faint, strength: 0.9)
        }
        return cells
    }

    /// Calls `draw` for the rows that fit, after filling in their backgrounds.
    private func drawRows(_ context: GraphicsContext, _ size: CGSize, draw: (Int, CGFloat) -> Void) {
        for row in page.rows.indices.clamped(to: shownRows) {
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
