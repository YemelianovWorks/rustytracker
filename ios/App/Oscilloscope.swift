import SwiftUI

/// The tube of an oscilloscope: green phosphor with a grid cut into the glass.
struct Tube: ViewModifier {
    func body(content: Content) -> some View {
        content
            // The grid is cut into the glass, the phosphor is behind it.
            .sunken(Recess.tube)
            .background { Surface(kind: .phosphor, radius: 9).equatable() }
            .overlay { ZStack { Recess(depth: Recess.tube); Surface(kind: .glass).equatable() } }
            .clipShape(.rect(cornerRadius: 9))
            .padding(3)
            .background { Surface(kind: .plastic, isSunken: true, radius: 4).equatable().padding(1) }
    }
}

extension GraphicsContext {
    /// Draws what a beam leaves on phosphor. It is brightest where the beam is
    /// slow, and faint where it jumps.
    func beam(_ points: [CGPoint], strength: Double = 1, width: CGFloat = 1.6, color: Color = Theme.phosphor) {
        guard points.count > 1, strength > 0.01 else { return }
        var slow = Path(), quick = Path(), jumps = Path()
        for (from, to) in zip(points, points.dropFirst()) {
            let across = abs(to.x - from.x), down = abs(to.y - from.y)
            func add(_ path: inout Path) {
                if path.currentPoint != from { path.move(to: from) }
                path.addLine(to: to)
            }
            if down <= across * 2 { add(&slow) } else if down <= across * 12 { add(&quick) } else { add(&jumps) }
        }
        var light = self
        light.blendMode = .plusLighter
        let style = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        for (path, part) in [(slow, 1.0), (quick, 0.62), (jumps, 0.34)] where !path.isEmpty {
            let part = part * strength
            light.stroke(path, with: .color(color.opacity(0.07 * part)), style: style(width * 9))
            light.stroke(path, with: .color(color.opacity(0.13 * part)), style: style(width * 4.5))
            light.stroke(path, with: .color(color.opacity(0.85 * part)), style: style(width))
            light.stroke(path, with: .color(.white.opacity(0.45 * part)), style: style(width * 0.4))
        }
    }

    /// A spot where the beam rests. A picked one has a ring.
    func spot(_ place: CGPoint, isPicked: Bool, strength: Double = 1) {
        func circle(_ radius: CGFloat) -> Path { Path(ellipseIn: CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2)) }
        var light = self
        light.blendMode = .plusLighter
        light.fill(circle(12), with: .radialGradient(Gradient(colors: [Theme.phosphor.opacity(0.6 * strength), .clear]), center: place, startRadius: 0, endRadius: 12))
        light.fill(circle(4), with: .color(Theme.phosphor.opacity(strength)))
        light.fill(circle(2.2), with: .color(.white.opacity(0.7 * strength)))
        if isPicked { light.stroke(circle(10), with: .color(Theme.phosphor), lineWidth: 1.6) }
    }

    /// A lighter part of the screen between two lines.
    func band(_ from: CGFloat, _ to: CGFloat, _ height: CGFloat, strength: Double, dash: [CGFloat] = []) {
        fill(Path(CGRect(x: from, y: 0, width: max(to - from, 1), height: height)), with: .color(Theme.phosphor.opacity(strength)))
        for x in [from, to] { marker(x, height, dash: dash) }
    }

    func marker(_ x: CGFloat, _ height: CGFloat, dash: [CGFloat] = []) {
        var line = Path()
        line.move(to: CGPoint(x: x, y: 0))
        line.addLine(to: CGPoint(x: x, y: height))
        stroke(line, with: .color(Theme.phosphor.opacity(0.14)), lineWidth: 5)
        stroke(line, with: .color(Theme.phosphor.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: dash))
    }
}

/// A line on phosphor. When it changes, the old one glows on for a moment.
struct Trace: View {
    let points: [CGPoint]
    var strength = 1.0
    var width: CGFloat = 1.6
    @State private var old: [(points: [CGPoint], strength: Double, end: Date)] = []
    @Environment(\.accessibilityReduceMotion) private var reducesMotion

    private static let glow = 0.7

    var body: some View {
        TimelineView(.animation(paused: old.isEmpty)) { time in
            Canvas { context, _ in
                for trace in old {
                    let left = max(trace.end.timeIntervalSince(time.date) / Self.glow, 0)
                    context.beam(trace.points, strength: trace.strength * 0.5 * left * left, width: width)
                }
                context.beam(points, strength: strength, width: width)
            }
        }
        .onChange(of: points) { before, _ in
            guard !reducesMotion else { return }
            // A drag changes the line often: a few of the old ones are enough.
            let end = Date.now.addingTimeInterval(Self.glow)
            if let last = old.last, end.timeIntervalSince(last.end) < 0.06 { return }
            old = old.suffix(7) + [(before, strength, end)]
        }
        .task(id: old.last?.end) {
            guard let end = old.last?.end else { return }
            try? await Task.sleep(for: .seconds(max(end.timeIntervalSinceNow, 0) + 0.05))
            if !Task.isCancelled { old = [] }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
