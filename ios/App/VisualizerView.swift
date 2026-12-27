import SwiftUI

/// The pictures to watch while the radio plays.
enum Visualizer: String, CaseIterable, Identifiable {
    case meters = "VU meters", disc = "Song disc", spectrum = "Spectrum", wave = "Wave", plasma = "Plasma", tunnel = "Tunnel", stars = "Stars"
    var id: Self { self }
}

/// One picture at a time; a swipe up brings the next.
struct VisualizerView: View {
    let player: Player
    let analyzer: AudioAnalyzer
    let song: SongPicture?
    /// Goes on from a row.
    let seek: (Song.Mark) -> Void
    /// What the edges of the screen cover, where only backgrounds go.
    let insets: EdgeInsets
    let tapped: () -> Void
    @AppStorage(Self.chosenKey) private var chosen = Visualizer.meters
    @AppStorage(Self.sensitivityKey) private var sensitivity = 0.0
    /// Runs until the pictures have come to rest.
    @State private var settling: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.3))) private var drag: CGFloat = 0

    @State private var motion = DiscMotion()
    /// The disc while a finger that went sideways turns it.
    @State private var grip: DiscGrip?

    static let chosenKey = "visualizer"
    static let sensitivityKey = "visualizerSensitivity"

    private var place: Int { Visualizer.allCases.firstIndex(of: chosen) ?? 0 }

    var body: some View {
        GeometryReader { area in
            let height = area.size.height
            ZStack {
                ForEach(Array(Visualizer.allCases.enumerated()), id: \.element) { index, visualizer in
                    let away = index - place
                    // Its neighbours are only there while they can be seen.
                    if away == 0 || abs(away) == 1 && (drag != 0 || settling != nil) {
                        moving(visualizer, isPaused: away != 0 && drag == 0)
                            .frame(width: area.size.width, height: height)
                            .clipped()
                            .offset(y: CGFloat(away) * height + drag)
                            .transition(.identity)
                    }
                }
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 12)
                .updating($drag) { value, drag, _ in
                    guard grip == nil, !isSideways(value) else { return }
                    let isOutside = value.translation.height > 0 ? place == 0 : place == Visualizer.allCases.count - 1
                    drag = value.translation.height * (isOutside ? 0.2 : 1)
                }
                .onChanged { value in
                    if grip == nil, drag == 0, isSideways(value) { grip = DiscGrip(turn: turn, at: value.location, in: area.size) }
                    grip?.move(to: value.location, in: area.size)
                }
                .onEnded { value in
                    if let grip {
                        motion.leave(at: grip.turn, of: song)
                        if let mark = song?.mark(at: grip.turn) { seek(mark) }
                        self.grip = nil
                        return
                    }
                    // A flick is as long on a large screen as on a small one.
                    let enough = min(height / 3, 110)
                    let end = value.predictedEndTranslation.height
                    move(by: end < -enough ? 1 : end > enough ? -1 : 0)
                })
            .onTapGesture(perform: tapped)
        }
        .clipped()
        .background(Theme.ink)
        .overlay(alignment: .trailing) { dots }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("visualizer")
        .accessibilityAction(named: "Next picture") { move(by: 1) }
        .accessibilityAction(named: "Previous picture") { move(by: -1) }
    }

    private var turn: Double { song?.turn(order: player.cursor.order, row: player.cursor.row) ?? 0 }

    /// Such a drag turns the disc; the others change the picture.
    private func isSideways(_ drag: DragGesture.Value) -> Bool {
        chosen == .disc && song != nil && abs(drag.translation.width) > abs(drag.translation.height)
    }

    private func move(by steps: Int) {
        grip = nil
        settling?.cancel()
        settling = Task {
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled { settling = nil }
        }
        let next = place + steps
        guard Visualizer.allCases.indices.contains(next) else { return }
        withAnimation(.snappy(duration: 0.3)) { chosen = Visualizer.allCases[next] }
    }

    private func moving(_ visualizer: Visualizer, isPaused: Bool) -> some View {
        // Needles and bars still have to fall after a pause.
        TimelineView(.animation(minimumInterval: 1 / 60, paused: isPaused)) { timeline in
            let _ = analyzer.sensitivity = sensitivity
            let _ = analyzer.flickers = !reducesMotion
            let _ = analyzer.update(player.song, isPlaying: player.isPlaying, sampleRate: player.sampleRate, at: timeline.date)
            picture(visualizer, at: timeline.date)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(visualizer.rawValue)
    }

    private var dots: some View {
        VStack(spacing: 6) {
            ForEach(Visualizer.allCases) { visualizer in
                Circle().fill(visualizer == chosen ? Theme.note : Theme.light.opacity(0.6)).frame(width: 5, height: 5)
            }
        }
        .padding(.horizontal, 3).padding(.vertical, 7)
        .background(Theme.ink.opacity(0.6), in: .capsule)
        .padding(.trailing, 1 + insets.trailing)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(_ visualizer: Visualizer, at date: Date) -> some View {
        switch visualizer {
        case .meters: VUMeters(needles: analyzer.needles.map(\.place), peaks: analyzer.peaks, lights: analyzer.lights, insets: insets)
        case .disc:
            let moving = motion.turn(song, order: player.cursor.order, row: player.cursor.row, isPlaying: player.isPlaying, at: date)
            SongDisc(picture: song, turn: grip?.turn ?? moving)
        case .spectrum: LEDSpectrum(levels: analyzer.levels, caps: analyzer.caps, insets: insets)
        case .wave: SoundWaveView(left: analyzer.left, right: analyzer.right, gain: Float(pow(10, sensitivity / 20)), date: date)
        case .plasma: shader(ShaderLibrary.plasma)
        case .tunnel: shader(ShaderLibrary.tunnel)
        case .stars: shader(ShaderLibrary.stars)
        }
    }

    private func shader(_ function: ShaderFunction) -> some View {
        let moment: [Shader.Argument] = [.float(analyzer.time), .float3(analyzer.bass, analyzer.middle, analyzer.treble)]
        return GeometryReader { area in
            Rectangle().colorEffect(Shader(function: function, arguments: [.float2(area.size)] + moment))
        }
    }
}

/// Both sides as on an oscilloscope, held still where the wave rises.
private struct SoundWaveView: View {
    let left: [Float]
    let right: [Float]
    let gain: Float
    let date: Date

    var body: some View {
        Canvas { context, size in
            let shown = left.count / 2
            var start = 0
            for frame in 1..<left.count - shown where left[frame - 1] + right[frame - 1] <= 0 && left[frame] + right[frame] > 0 {
                start = frame
                break
            }
            for (side, middle) in [(left, 0.25), (right, 0.75)] {
                context.beam(stride(from: 0, to: shown, by: 2).map { frame in
                    CGPoint(x: size.width * CGFloat(frame) / CGFloat(shown - 2),
                            y: size.height * (middle - CGFloat(min(max(side[start + frame] * gain, -1), 1)) * 0.23))
                })
            }
        }
        .sunken(Recess.tube)
        .background { Surface(kind: .phosphor).equatable() }
        .overlay { Recess(depth: Recess.tube) }
    }
}

/// How strongly the pictures answer to the music. A tap on the number resets it.
struct SensitivitySlider: View {
    @AppStorage(VisualizerView.sensitivityKey) private var sensitivity = 0.0

    private var value: String { sensitivity == 0 ? "0 dB" : String(format: "%+.0f dB", sensitivity) }

    /// The sign, then two places for the number.
    private var digits: String {
        let number = Int(sensitivity.rounded())
        return (number == 0 ? " " : number < 0 ? "-" : "+") + String(format: "%2d", abs(number))
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "dial.medium").engraved().accessibilityHidden(true)
            Fader(name: "Sensitivity", value: $sensitivity, range: AudioAnalyzer.sensitivities, spokenValue: value)
            Button { sensitivity = 0 } label: { Readout(text: digits).contentShape(.rect) }
                .buttonStyle(.plain)
                .accessibilityLabel("Reset the sensitivity")
            Text("dB").font(.panel(13, relativeTo: .caption)).engraved().accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .modifier(Plate())
    }
}
