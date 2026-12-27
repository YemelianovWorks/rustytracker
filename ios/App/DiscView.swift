import SwiftUI

/// The song being edited as a disc. A touch goes to the place under the finger,
/// and the disc can be turned by hand.
struct DiscView: View {
    let player: Player
    @State private var picture: SongPicture?
    /// Where the disc is held while a finger turns it.
    @State private var held: Double?
    /// How far around the finger was a moment ago.
    @State private var lastAngle: Double?
    @Environment(\.dismiss) private var dismiss

    private var turn: Double { picture?.turn(order: player.cursor.order, row: player.cursor.row) ?? 0 }
    private var place: Song.Mark? { held.flatMap { picture?.mark(at: $0) } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                SongDisc(picture: picture, turn: held ?? turn)
                    .contentShape(.rect)
                    .gesture(touch(in: area.size))
            }
            .modifier(Display())
            .accessibilityElement()
            .accessibilityIdentifier("disc")
            .accessibilityLabel("Song disc")
            .accessibilityValue("Position \(player.cursor.order + 1), row \(player.cursor.row)")
            .accessibilityAdjustableAction { direction in go(to: min(max(turn + (direction == .increment ? 0.02 : -0.02), 0), 0.999)) }
            HStack(spacing: 0) {
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if player.isPlaying { player.pause() } else { player.play() }
                }
                .buttonStyle(KeyStyle(isOn: player.isPlaying, minWidth: 72))
                HStack(spacing: 14) {
                    reading("Pos", place?.order ?? player.cursor.order)
                    reading("Row", place?.row ?? player.cursor.row)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .modifier(Display())
            }
            .frame(height: 48)
        }
        .panelBar("Song disc", trailing: { BarKey(title: "Done") { dismiss() } })
        .background { Chassis() }
        .foregroundStyle(Theme.note)
        .presentationDetents([.medium, .large])
        // Turning it down must not close it.
        .interactiveDismissDisabled()
        .task { picture = await player.drawn() }
    }

    private func reading(_ name: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.panel(10, relativeTo: .caption2)).foregroundStyle(Theme.light).fixedSize()
            Segments(text: String(format: "%02X", value), color: Theme.volume).equatable()
        }
        .accessibilityHidden(true)
    }

    private func go(to turn: Double) {
        if let mark = picture?.mark(at: turn) { player.jump(to: mark) }
    }

    private func touch(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let angle = Self.angle(of: drag.location, in: size)
                if held == nil, hypot(drag.translation.width, drag.translation.height) > 8 {
                    held = turn
                    lastAngle = angle
                }
                guard let held, let lastAngle else { return }
                var moved = angle - lastAngle
                moved -= moved.rounded()
                // The ends of the song do not meet.
                self.held = min(max(held - moved, 0), 0.9999)
                self.lastAngle = angle
            }
            .onEnded { drag in
                let (middle, radius) = SongDisc.place(in: size)
                let isOnDisc = hypot(drag.location.x - middle.x, drag.location.y - middle.y) <= radius
                if let held { go(to: held) } else if isOnDisc { go(to: turn + Self.angle(of: drag.location, in: size)) }
                held = nil
                lastAngle = nil
            }
    }

    /// How far around the disc a point is, clockwise from the top, from -0.5 to 0.5.
    static func angle(of point: CGPoint, in size: CGSize) -> Double {
        let middle = SongDisc.place(in: size).middle
        return atan2(point.x - middle.x, middle.y - point.y) / (2 * .pi)
    }
}
