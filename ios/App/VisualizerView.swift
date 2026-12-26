import SwiftUI

/// The pictures to watch while the radio plays.
enum Visualizer: String, CaseIterable, Identifiable {
    case meters = "VU meters", spectrum = "Spectrum", wave = "Wave", plasma = "Plasma", tunnel = "Tunnel", stars = "Stars"
    var id: Self { self }
}

/// One picture at a time; a swipe brings the next.
struct VisualizerView: View {
    let player: Player
    /// What the edges of the screen cover, where only the shaders go.
    var insets = EdgeInsets()
    @AppStorage("visualizer") private var chosen = Visualizer.meters
    @State private var analyzer = AudioAnalyzer()

    var body: some View {
        TabView(selection: $chosen) {
            ForEach(Visualizer.allCases) { visualizer in
                // Needles and bars still have to fall after a pause.
                TimelineView(.animation(minimumInterval: 1 / 60, paused: visualizer != chosen)) { timeline in
                    let _ = analyzer.update(player.song, isPlaying: player.isPlaying, sampleRate: player.sampleRate, at: timeline.date)
                    picture(visualizer, at: timeline.date)
                }
                .tag(visualizer)
                .accessibilityElement(children: .contain)
                .accessibilityLabel(visualizer.rawValue)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .background(Theme.ink)
        .overlay(alignment: .bottom) { dots }
        .accessibilityIdentifier("visualizer")
    }

    private var dots: some View {
        HStack(spacing: 6) {
            ForEach(Visualizer.allCases) { visualizer in
                Circle().fill(visualizer == chosen ? Theme.note : Theme.light.opacity(0.6)).frame(width: 5, height: 5)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Theme.ink.opacity(0.6), in: .capsule)
        .padding(.bottom, 4 + insets.bottom)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func picture(_ visualizer: Visualizer, at date: Date) -> some View {
        switch visualizer {
        case .meters: VUMeters(needles: analyzer.needles.map(\.place), peaks: analyzer.peaks).padding(.bottom, 14).padding(insets)
        case .spectrum: SpectrumView(levels: analyzer.levels, caps: analyzer.caps).padding(EdgeInsets(top: 8, leading: 8, bottom: 20, trailing: 8)).padding(insets)
        case .wave: SoundWaveView(left: analyzer.left, right: analyzer.right, date: date)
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
                                        y: size.height * (middle - CGFloat(min(max(side[start + frame], -1), 1)) * 0.25))
                    if frame == 0 { line.move(to: place) } else { line.addLine(to: place) }
                }
                context.stroke(line, with: .color(color.opacity(0.25)), lineWidth: 5)
                context.stroke(line, with: .color(color), lineWidth: 1.5)
            }
        }
    }
}
