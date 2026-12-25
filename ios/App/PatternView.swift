import RustyTrackerBridge
import SwiftUI

/// One pattern, ready to draw. Styling a whole pattern takes far longer than a
/// frame may, so it happens once per pattern and not on every row change.
struct PatternPage: Sendable {
    static let cellColumns = Int(RT_CELL_COLUMNS)
    /// Where the parts of a cell start and how long they are: "C-4 01 C40 A0F".
    private static let fields: [(start: Int, length: Int, color: Color)] = [
        (0, 3, .primary), (4, 2, .blue), (7, 3, .green), (11, 3, .orange),
    ]

    let rows: [String]
    let lines: [AttributedString]

    init(rows: [String]) {
        self.rows = rows
        lines = rows.map(Self.style)
    }

    private static func style(_ row: String) -> AttributedString {
        let characters = Array(row)
        var line = AttributedString()
        for start in stride(from: 0, to: characters.count, by: cellColumns) {
            var column = 0
            for field in fields {
                line += AttributedString(String(characters[start + column..<start + field.start]))
                let text = String(characters[start + field.start..<start + field.start + field.length])
                var part = AttributedString(text)
                part.foregroundColor = text.allSatisfy { $0 == "." } ? .secondary.opacity(0.4) : field.color
                line += part
                column = field.start + field.length
            }
            line += AttributedString(String(characters[start + column..<start + cellColumns]))
        }
        return line
    }
}

/// Shows a pattern with the current row held in the middle, as trackers do.
struct PatternView: View {
    let page: PatternPage
    let channels: Int
    let currentRow: Int

    @ScaledMetric(relativeTo: .footnote) private var fontSize = 13.0

    private var font: Font { .system(size: fontSize, design: .monospaced) }
    /// Every glyph of the system's monospaced font has the same advance.
    private var columnWidth: CGFloat {
        ("0" as NSString).size(withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)]).width
    }
    private var rowHeight: CGFloat { (fontSize * 1.5).rounded() }

    var body: some View {
        HStack(spacing: 0) {
            rowNumbers.frame(width: columnWidth * 5)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    channelNames
                    cells
                }
                .frame(width: columnWidth * CGFloat(channels * PatternPage.cellColumns))
            }
        }
        .background(Color(.secondarySystemBackground))
        .accessibilityElement()
        .accessibilityIdentifier("pattern")
        .accessibilityLabel("Pattern")
        .accessibilityValue(page.rows.indices.contains(currentRow) ? page.rows[currentRow] : "")
    }

    private var channelNames: some View {
        HStack(spacing: 0) {
            ForEach(1...max(channels, 1), id: \.self) { channel in
                Text("\(channel)")
                    .frame(width: columnWidth * CGFloat(PatternPage.cellColumns), alignment: .leading)
            }
        }
        .font(font.bold())
        .foregroundStyle(.secondary)
        .frame(height: rowHeight)
    }

    private var rowNumbers: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: rowHeight)
            Canvas { context, size in
                drawRows(context, size) { row, center in
                    let text = Text("\(row)").font(font)
                        .foregroundStyle(row % 4 == 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                    context.draw(text, at: CGPoint(x: size.width - columnWidth, y: center), anchor: .trailing)
                }
            }
        }
    }

    private var cells: some View {
        Canvas { context, size in
            drawRows(context, size) { row, center in
                context.draw(Text(page.lines[row]).font(font), at: CGPoint(x: 0, y: center), anchor: .leading)
            }
        }
    }

    /// Calls `draw` for the rows that fit, after filling in their backgrounds.
    private func drawRows(_ context: GraphicsContext, _ size: CGSize, draw: (Int, CGFloat) -> Void) {
        let reach = Int(size.height / rowHeight / 2) + 1
        for row in page.lines.indices.clamped(to: currentRow - reach..<currentRow + reach + 1) {
            let center = size.height / 2 + CGFloat(row - currentRow) * rowHeight
            let band = Path(CGRect(x: 0, y: center - rowHeight / 2, width: size.width, height: rowHeight))
            if row == currentRow {
                context.fill(band, with: .color(.accentColor.opacity(0.3)))
            } else if row % 4 == 0 {
                context.fill(band, with: .color(.primary.opacity(0.05)))
            }
            draw(row, center)
        }
    }
}
