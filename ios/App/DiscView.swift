import SwiftUI

/// The song being edited as a disc. A touch goes to the place under the finger,
/// and the disc can be turned by hand.
struct DiscView: View {
    let player: Player
    @State private var picture: SongPicture?
    @State private var grip: DiscGrip?
    @State private var motion = DiscMotion()
    /// Runs on until the disc has come to rest.
    @State private var isMoving = false
    @Environment(\.dismiss) private var dismiss

    private var turn: Double { picture?.turn(order: player.cursor.order, row: player.cursor.row) ?? 0 }
    private var place: Song.Mark? { grip.flatMap { picture?.mark(at: $0.turn) } }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { area in
                TimelineView(.animation(minimumInterval: 1 / 60, paused: !player.isPlaying && !isMoving)) { timeline in
                    let moving = motion.turn(picture, order: player.cursor.order, row: player.cursor.row, isPlaying: player.isPlaying, at: timeline.date)
                    SongDisc(picture: picture, turn: grip?.turn ?? moving, showsTop: Self.showsTop(area.size))
                }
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
        .task(id: [player.cursor.order, player.cursor.row, player.isPlaying ? 1 : 0]) {
            isMoving = true
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { isMoving = false }
        }
    }

    private func reading(_ name: String, _ value: Int) -> some View {
        HStack(spacing: 4) {
            Text(name).font(.panel(10, relativeTo: .caption2)).foregroundStyle(Theme.light).fixedSize()
            Segments(text: String(format: "%02X", value), color: Theme.volume).equatable()
        }
        .accessibilityHidden(true)
    }

    /// On a phone on its side the whole disc would be tiny.
    private static func showsTop(_ size: CGSize) -> Bool { size.width > size.height * 1.6 }

    private func go(to turn: Double) {
        if let mark = picture?.mark(at: turn) { player.jump(to: mark) }
    }

    private func touch(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                if grip == nil, hypot(drag.translation.width, drag.translation.height) > 8 {
                    grip = DiscGrip(turn: turn, at: drag.location, in: size, showsTop: Self.showsTop(size))
                }
                grip?.move(to: drag.location, in: size)
            }
            .onEnded { drag in
                let (middle, radius) = SongDisc.place(in: size, showsTop: Self.showsTop(size))
                let isOnDisc = hypot(drag.location.x - middle.x, drag.location.y - middle.y) <= radius
                if let grip {
                    motion.leave(at: grip.turn, of: picture)
                    go(to: grip.turn)
                } else if isOnDisc {
                    go(to: turn + SongDisc.angle(of: drag.location, in: size, showsTop: Self.showsTop(size)))
                }
                grip = nil
            }
    }
}
