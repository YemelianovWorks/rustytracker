import SwiftUI

/// An analogue meter: a lit paper scale, a needle with weight, and a lamp for
/// peaks.
struct VUMeter: View {
    let side: String
    let needle: Double
    let isPeak: Bool

    var body: some View {
        ZStack {
            VUFace(side: side)
            Canvas { context, size in
                let dial = Dial(size)
                let angle = dial.angle(needle)
                var line = Path()
                line.move(to: dial.point(angle, dial.radius * 0.2))
                line.addLine(to: dial.point(angle, dial.radius * 1.04))
                var shadow = context
                shadow.translateBy(x: size.width * 0.012, y: size.height * 0.02)
                shadow.addFilter(.blur(radius: 1.5))
                shadow.stroke(line, with: .color(.black.opacity(0.3)), lineWidth: 2)
                context.stroke(line, with: .color(Color(red: 0.12, green: 0.08, blue: 0.07)), style: .init(lineWidth: max(size.width / 170, 1), lineCap: .round))
                dial.drawCover(context)

                let lamp = CGRect(x: size.width * 0.885, y: size.height * 0.70, width: size.width * 0.045, height: size.width * 0.045)
                if isPeak {
                    var glow = context
                    glow.addFilter(.blur(radius: lamp.width * 0.6))
                    glow.fill(Path(ellipseIn: lamp.insetBy(dx: -lamp.width * 0.5, dy: -lamp.width * 0.5)), with: .color(.red.opacity(0.75)))
                }
                context.fill(Path(ellipseIn: lamp), with: .color(isPeak ? Color(red: 1, green: 0.2, blue: 0.15) : Color(red: 0.36, green: 0.08, blue: 0.07)))
                context.stroke(Path(ellipseIn: lamp), with: .color(.black.opacity(0.6)))
            }
        }
        .accessibilityElement()
        .accessibilityLabel("VU meter, \(side.lowercased())")
    }
}

/// Where things are on a meter of some size.
private struct Dial {
    let size: CGSize
    let pivot: CGPoint
    let radius: CGFloat
    /// The marks at the ends of the scale are this far from the middle.
    private static let reach = 47.0

    init(_ size: CGSize) {
        self.size = size
        pivot = CGPoint(x: size.width / 2, y: size.height * 1.06)
        radius = min(size.width * 0.56, size.height * 0.78)
    }

    /// The scale is even in volts, so loud steps are far apart.
    func angle(_ level: Double) -> Angle { .degrees(-Self.reach - 4 + min(level, AudioAnalyzer.Needle.end) / 1.41 * (Self.reach * 2 + 4)) }

    func point(_ angle: Angle, _ distance: CGFloat) -> CGPoint {
        CGPoint(x: pivot.x + sin(angle.radians) * distance, y: pivot.y - cos(angle.radians) * distance)
    }

    func arc(_ from: Double, _ to: Double, _ distance: CGFloat) -> Path {
        Path { $0.addArc(center: pivot, radius: distance, startAngle: angle(from) - .degrees(90), endAngle: angle(to) - .degrees(90), clockwise: false) }
    }

    /// Hides where the needle turns.
    func drawCover(_ context: GraphicsContext) {
        let width = size.width * 0.21
        let cover = CGRect(x: pivot.x - width / 2, y: size.height * 0.885, width: width, height: width)
        context.fill(Path(ellipseIn: cover), with: .linearGradient(Gradient(colors: [Color(white: 0.22), Color(white: 0.05)]),
                                                                   startPoint: CGPoint(x: cover.midX, y: cover.minY), endPoint: CGPoint(x: cover.midX, y: size.height)))
    }
}

/// Everything that stands still, so that it is drawn once.
private struct VUFace: View {
    let side: String

    private static let ink = Color(red: 0.16, green: 0.12, blue: 0.09)
    private static let red = Color(red: 0.80, green: 0.10, blue: 0.09)
    private static let marks: [(decibels: Int, label: String)] = [
        (-20, "20"), (-10, "10"), (-7, "7"), (-5, "5"), (-3, "3"), (-2, "2"), (-1, "1"), (0, "0"), (1, "1"), (2, "2"), (3, "3"),
    ]

    var body: some View {
        Canvas { context, size in
            let dial = Dial(size)
            let whole = Path(CGRect(origin: .zero, size: size))
            // Lit from below, like the bulbs behind real ones.
            context.fill(whole, with: .radialGradient(
                Gradient(colors: [Color(red: 1.0, green: 0.95, blue: 0.76), Color(red: 0.97, green: 0.85, blue: 0.58), Color(red: 0.74, green: 0.55, blue: 0.30)]),
                center: CGPoint(x: size.width / 2, y: size.height * 0.8), startRadius: 0, endRadius: size.width * 0.68))

            let line = max(size.width / 200, 0.8)
            context.stroke(dial.arc(0, 1, dial.radius), with: .color(Self.ink), lineWidth: line)
            context.stroke(dial.arc(1, 1.41, dial.radius + line * 2.2), with: .color(Self.red), lineWidth: line * 5.5)
            for mark in Self.marks {
                let level = pow(10, Double(mark.decibels) / 20)
                let angle = dial.angle(level)
                let color = mark.decibels > 0 ? Self.red : Self.ink
                var tick = Path()
                tick.move(to: dial.point(angle, dial.radius))
                tick.addLine(to: dial.point(angle, dial.radius * 1.075))
                context.stroke(tick, with: .color(color), lineWidth: line * 1.3)
                write(mark.label, size.width * 0.052, .semibold, color, at: dial.point(angle, dial.radius * 1.155), context)
            }
            for percent in stride(from: 0, through: 100, by: 20) {
                let angle = dial.angle(Double(percent) / 100)
                var tick = Path()
                tick.move(to: dial.point(angle, dial.radius))
                tick.addLine(to: dial.point(angle, dial.radius * 0.965))
                context.stroke(tick, with: .color(Self.ink), lineWidth: line)
                write("\(percent)", size.width * 0.034, .regular, Self.ink.opacity(0.8), at: dial.point(angle, dial.radius * 0.905), context)
            }
            write("−", size.width * 0.07, .bold, Self.ink, at: CGPoint(x: size.width * 0.07, y: size.height * 0.16), context)
            write("+", size.width * 0.07, .bold, Self.red, at: CGPoint(x: size.width * 0.93, y: size.height * 0.16), context)
            write("VU", size.width * 0.085, .bold, Self.ink, at: CGPoint(x: size.width / 2, y: size.height * 0.68), context)
            write(side, size.width * 0.036, .medium, Self.ink.opacity(0.75), at: CGPoint(x: size.width * 0.1, y: size.height * 0.91), context)
            write("Peak", size.width * 0.036, .medium, Self.ink.opacity(0.75), at: CGPoint(x: size.width * 0.907, y: size.height * 0.91), context)

            // Shade under the frame, and a reflection on the glass.
            context.fill(whole, with: .linearGradient(Gradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.12)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            var glass = Path()
            glass.addLines([.zero, CGPoint(x: size.width * 0.44, y: 0), CGPoint(x: size.width * 0.2, y: size.height), CGPoint(x: 0, y: size.height)])
            context.fill(glass, with: .linearGradient(Gradient(colors: [.white.opacity(0.22), .white.opacity(0.03)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
    }

    private func write(_ text: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color, at place: CGPoint, _ context: GraphicsContext) {
        context.draw(Text(text).font(.system(size: size, weight: weight)).foregroundStyle(color), at: place)
    }
}

/// Both sides, next to each other or stacked, whichever makes them larger.
struct VUMeters: View {
    /// Values, because a view given only the analyzer would not be drawn again.
    let needles: [Double]
    let peaks: [Bool]
    private static let shape = 1.42
    private static let gap: CGFloat = 6

    var body: some View {
        GeometryReader { area in
            let size = area.size
            let beside = min((size.width - Self.gap * 3) / 2, (size.height - Self.gap * 2) * Self.shape)
            let stacked = min(size.width - Self.gap * 2, (size.height - Self.gap * 3) / 2 * Self.shape)
            let width = max(beside, stacked, 1)
            let layout = beside >= stacked ? AnyLayout(HStackLayout(spacing: Self.gap)) : AnyLayout(VStackLayout(spacing: Self.gap))
            layout {
                ForEach(0..<2, id: \.self) { side in
                    VUMeter(side: side == 0 ? "Left" : "Right", needle: needles[side], isPeak: peaks[side])
                        .padding(5)
                        .modifier(Bevel())
                        .frame(width: width, height: width / Self.shape)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
