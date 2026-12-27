import SwiftUI

/// The wave each channel plays, as in the top of MilkyTracker's window. A tap
/// silences a channel.
struct ScopesView: View {
    let player: Player
    let song: Song

    /// Long enough for a cycle of the lowest notes in use.
    private static let seconds = 0.016
    private static let rowHeight: CGFloat = 40

    private var perRow: Int { song.channels > 16 ? 16 : max(song.channels, 1) }
    private var rows: Int { (song.channels + perRow - 1) / perRow }

    static func height(channels: Int) -> CGFloat { channels > 16 ? rowHeight * 1.5 : rowHeight }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !player.isPlaying && !player.isPreviewing)) { time in
            Canvas { context, size in
                // A canvas that does not use the time is not drawn again.
                _ = time.date
                let cell = CGSize(width: size.width / CGFloat(perRow), height: size.height / CGFloat(rows))
                for channel in 0..<song.channels {
                    let frame = CGRect(x: CGFloat(channel % perRow) * cell.width, y: CGFloat(channel / perRow) * cell.height,
                                       width: cell.width, height: cell.height)
                    draw(channel, in: frame, context)
                }
            }
        }
        .overlay {
            // One button for each, to tap and for VoiceOver.
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                ForEach(0..<rows, id: \.self) { row in
                    GridRow {
                        ForEach(0..<perRow, id: \.self) { column in
                            let channel = row * perRow + column
                            if channel < song.channels { button(channel) } else { Color.clear }
                        }
                    }
                }
            }
        }
        .modifier(Display())
    }

    private func button(_ channel: Int) -> some View {
        Button { player.toggleMute(channel) } label: { Color.clear.contentShape(.rect) }
            .buttonStyle(.plain)
            .accessibilityLabel("Scope \(channel + 1)")
            .accessibilityValue(player.isMuted(channel) ? "Muted" : "")
    }

    private func draw(_ channel: Int, in frame: CGRect, _ context: GraphicsContext) {
        let isMuted = player.isMuted(channel)
        let inner = frame.insetBy(dx: 1, dy: 2)
        var line = Path()
        let count = max(Int(inner.width), 2)
        // A note played by itself is heard at the cursor.
        let points = player.isPlaying && !isMuted ? song.scope(channel, seconds: Self.seconds, points: count)
            : !player.isPlaying && channel == player.cursor.channel ? player.previewScope(seconds: Self.seconds, points: count) : nil
        if let points {
            for (index, point) in points.enumerated() {
                let place = CGPoint(x: inner.minX + inner.width * CGFloat(index) / CGFloat(points.count - 1),
                                    y: inner.midY - CGFloat(min(max(point, -1), 1)) * inner.height / 2)
                if index == 0 { line.move(to: place) } else { line.addLine(to: place) }
            }
        } else {
            line.move(to: CGPoint(x: inner.minX, y: inner.midY))
            line.addLine(to: CGPoint(x: inner.maxX, y: inner.midY))
        }
        // Drawn often, so with a simpler glow than `beam`.
        if !isMuted { context.stroke(line, with: .color(Theme.phosphor.opacity(0.22)), lineWidth: 4) }
        context.stroke(line, with: .color(Theme.phosphor.opacity(isMuted ? 0.25 : 1)), lineWidth: 1)
        context.stroke(Path(frame), with: .color(Theme.chrome), lineWidth: 0.5)
        let number = Text("\(channel + 1)").font(.system(size: 9, design: .monospaced)).foregroundStyle(isMuted ? Theme.cursor : Theme.light)
        context.draw(number, at: CGPoint(x: frame.minX + 3, y: frame.minY + 2), anchor: .topLeading)
    }
}
