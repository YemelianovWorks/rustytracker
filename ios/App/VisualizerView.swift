import SwiftUI

/// The pictures to watch while the radio plays.
enum Visualizer: String, CaseIterable, Identifiable {
    case meters = "VU meters", spectrum = "Spectrum", wave = "Wave", plasma = "Plasma", tunnel = "Tunnel", stars = "Stars"
    var id: Self { self }
}

/// One picture at a time; a swipe up brings the next.
struct VisualizerView: View {
    let player: Player
    let analyzer: AudioAnalyzer
    /// What the edges of the screen cover, where only backgrounds go.
    let insets: EdgeInsets
    let tapped: () -> Void
    @AppStorage("visualizer") private var chosen = Visualizer.meters
    @AppStorage(Self.sensitivityKey) private var sensitivity = 0.0
    /// Runs until the pictures have come to rest.
    @State private var settling: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @GestureState(resetTransaction: Transaction(animation: .snappy(duration: 0.3))) private var drag: CGFloat = 0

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
                    let isOutside = value.translation.height > 0 ? place == 0 : place == Visualizer.allCases.count - 1
                    drag = value.translation.height * (isOutside ? 0.2 : 1)
                }
                .onEnded { value in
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

    private func move(by steps: Int) {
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
        case .spectrum: SpectrumView(levels: analyzer.levels, caps: analyzer.caps).padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14)).padding(insets)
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

/// Bars of lamps, with marks that stay at the top for a moment.
private struct SpectrumView: View {
    let levels: [Float]
    let caps: [Float]

    var body: some View {
        Canvas { context, size in
            let width = size.width / CGFloat(levels.count)
            let lamps = max(Int(size.height / 7), 8)
            let height = size.height / CGFloat(lamps)
            for (band, level) in levels.enumerated() {
                let lit = Int((CGFloat(level) * CGFloat(lamps)).rounded())
                let cap = Int((CGFloat(caps[band]) * CGFloat(lamps)).rounded())
                for lamp in 0..<lamps {
                    let place = CGRect(x: CGFloat(band) * width + 1, y: size.height - CGFloat(lamp + 1) * height + 1, width: width - 2, height: height - 2)
                    let part = Double(lamp) / Double(lamps)
                    let color = part > 0.85 ? Theme.cursor : part > 0.62 ? Theme.effect : Theme.volume
                    let isLit = lamp < lit || lamp == cap - 1
                    context.fill(Path(place), with: .color(isLit ? color : color.opacity(0.1)))
                }
            }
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
            var grid = Path()
            for column in 1..<10 {
                let x = size.width * CGFloat(column) / 10
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: size.height))
            }
            for row in 1..<8 {
                let y = size.height * CGFloat(row) / 8
                grid.move(to: CGPoint(x: 0, y: y)); grid.addLine(to: CGPoint(x: size.width, y: y))
            }
            context.stroke(grid, with: .color(Theme.light.opacity(0.16)), lineWidth: 0.5)
            for (side, color, middle) in [(left, Theme.volume, 0.27), (right, Theme.instrument, 0.73)] {
                var line = Path()
                for frame in stride(from: 0, to: shown, by: 2) {
                    let place = CGPoint(x: size.width * CGFloat(frame) / CGFloat(shown - 2),
                                        y: size.height * (middle - CGFloat(min(max(side[start + frame] * gain, -1), 1)) * 0.25))
                    if frame == 0 { line.move(to: place) } else { line.addLine(to: place) }
                }
                context.stroke(line, with: .color(color.opacity(0.25)), lineWidth: 5)
                context.stroke(line, with: .color(color), lineWidth: 1.5)
            }
        }
    }
}

/// How strongly the pictures answer to the music. A tap on the number resets it.
struct SensitivitySlider: View {
    @AppStorage(VisualizerView.sensitivityKey) private var sensitivity = 0.0

    private var value: String { sensitivity == 0 ? "0 dB" : String(format: "%+.0f dB", sensitivity) }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "dial.medium").foregroundStyle(Theme.light).accessibilityHidden(true)
            Slider(value: $sensitivity, in: AudioAnalyzer.sensitivities, step: 1) { Text("Sensitivity") }
                .tint(Theme.effect)
                .accessibilityValue(value)
            Button(value) { sensitivity = 0 }
                .buttonStyle(.plain)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.note)
                .frame(width: 48, alignment: .trailing)
                .accessibilityLabel("Reset the sensitivity")
        }
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .modifier(Bevel())
    }
}
