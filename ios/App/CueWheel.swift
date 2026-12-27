import SwiftUI

/// Winds through a song: one turn is `secondsPerTurn`.
struct CueWheel: View {
    /// Where the song is, and how long it is.
    let played: Double
    let seconds: Double
    /// The time under the finger, and nil once the wheel is let go.
    @Binding var cue: Double?
    let seek: (Double) -> Void

    @State private var angle = 0.0
    @State private var last: Double?
    @GestureState private var isTurning = false
    static let secondsPerTurn = 20.0

    var body: some View {
        GeometryReader { area in
            let middle = CGPoint(x: area.size.width / 2, y: area.size.height / 2)
            Rectangle()
                .colorEffect(ShaderLibrary.default.cueWheel(.float2(area.size), .float2(37, 11), .float(angle)))
                .contentShape(.circle)
                .gesture(DragGesture(minimumDistance: 2)
                    .updating($isTurning) { _, isTurning, _ in isTurning = true }
                    .onChanged { drag in
                        // At the very middle a small move would be half a turn.
                        func angle(_ place: CGPoint) -> Double? {
                            let (x, y) = (place.x - middle.x, place.y - middle.y)
                            return hypot(x, y) > 8 ? atan2(y, x) : nil
                        }
                        // A quick turn is well on its way when it is first noticed.
                        let before = cue == nil ? angle(drag.startLocation) : last
                        last = angle(drag.location)
                        if let before, let last { turn(by: remainder(last - before, 2 * .pi)) }
                    })
        }
        // Also when something else takes the finger away.
        .onChange(of: isTurning) {
            guard !isTurning else { return }
            last = nil
            if let cue { seek(cue) }
            cue = nil
        }
        .sensoryFeedback(.selection, trigger: Int((angle / (2 * .pi) * 24).rounded(.down)))
        .accessibilityElement()
        .accessibilityLabel("Cue wheel")
        .accessibilityValue(ProgressLamps.clock(cue ?? played))
        .accessibilityAdjustableAction { seek(limited(played + ($0 == .increment ? 5 : -5))) }
    }

    private func turn(by change: Double) {
        guard seconds > 0 else { return }
        let from = cue ?? played
        let to = limited(from + change / (2 * .pi) * Self.secondsPerTurn)
        cue = to
        // It stops at both ends of the song.
        angle += (to - from) / Self.secondsPerTurn * 2 * .pi
    }

    private func limited(_ time: Double) -> Double { min(max(time, 0), max(seconds - 1, 0)) }
}
