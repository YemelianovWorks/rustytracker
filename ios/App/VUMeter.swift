import SwiftUI

/// An analogue meter that has been in use for decades: a lit paper scale, a
/// needle with weight, a lamp for peaks, and worn glass.
struct VUMeter: View {
    let side: String
    let needle: Double
    let isPeak: Bool
    /// How bright the bulbs are, up to 1.
    let light: Double

    /// Two millimetres on an iPhone.
    private static let tip: CGFloat = 12

    /// How far the paper is behind the glass, the needle and the lamp less so,
    /// as parts of the width.
    private static let bulb = 0.085, paper = 0.030, middle = 0.014, near = 0.007

    var body: some View {
        GeometryReader { area in layers(area.size) }
            .clipped()
            .accessibilityElement()
            .accessibilityLabel("VU meter, \(side.lowercased())")
    }

    private func layers(_ size: CGSize) -> some View {
        let lean = Tilt.shared.lean
        func shift(_ depth: Double) -> CGPoint { CGPoint(x: lean.width * depth * size.width, y: lean.height * depth * size.width) }
        let paper = shift(Self.paper), middle = shift(Self.middle), near = shift(Self.near)
        return ZStack {
            VUFace(side: side, margin: size.width * Self.paper).padding(-size.width * Self.paper).offset(x: paper.x, y: paper.y)
            Canvas { context, size in
                let dial = Dial(size)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.16, green: 0.07, blue: 0).opacity(1 - light)))

                let slant = min(hypot(lean.width, lean.height), 1)
                for bulb in Bulb.pair(side) { bulb.draw(at: shift(Self.bulb), light: light, slant: slant, size, context) }
                drawWalls(paper, size, context)

                let line = Self.needle(dial, at: dial.angle(needle), width: max(size.width / 95, 1.8))
                func layer(_ place: CGPoint) -> GraphicsContext {
                    var layer = context
                    layer.translateBy(x: place.x, y: place.y)
                    return layer
                }
                // It falls on the paper, and moves with that.
                var shadow = layer(CGPoint(x: paper.x + size.width * 0.014, y: paper.y + size.height * 0.022))
                shadow.addFilter(.blur(radius: 1.6))
                shadow.fill(line, with: .color(.black.opacity(0.32)))
                layer(middle).fill(line, with: .color(Color(red: 0.12, green: 0.08, blue: 0.07)))
                // The glass reflects it faintly.
                layer(CGPoint(x: -middle.x - size.width * 0.012, y: -middle.y - size.height * 0.008)).fill(line, with: .color(.white.opacity(0.10)))
                dial.drawCover(layer(near))

                let lamp = CGRect(x: size.width * 0.865 + paper.x, y: size.height * 0.655 + paper.y, width: size.width * 0.085, height: size.height * 0.10)
                let shape = Path(roundedRect: lamp, cornerRadius: 2)
                if isPeak {
                    var glow = context
                    glow.addFilter(.blur(radius: lamp.width * 0.35))
                    glow.fill(Path(lamp.insetBy(dx: -lamp.width * 0.3, dy: -lamp.width * 0.3)), with: .color(.red.opacity(0.75)))
                }
                context.fill(shape, with: .color(isPeak ? Color(red: 1, green: 0.17, blue: 0.12) : Color(red: 0.40, green: 0.07, blue: 0.06)))
                var lens = context
                lens.clip(to: shape)
                Reflector.draw(in: lamp, cell: CGSize(width: lamp.width / 4, height: lamp.height / 2), strength: isPeak ? 1.1 : 0.7, lens)
                context.stroke(shape, with: .color(.black.opacity(0.7)))
                // The acrylic below spreads what reaches it.
                for bulb in Bulb.pair(side) { bulb.drawSpread(shift(Self.bulb), light: light, size, context) }
            }
            Reflection(strength: 0.20, width: side == "Left" ? 0.41 : 0.45, slant: 0.24)
            VUGlass(side: side)
        }
    }

    /// The sides of the case, which come into view when it is seen from the side.
    /// The bulbs light them too.
    private func drawWalls(_ depth: CGPoint, _ size: CGSize, _ context: GraphicsContext) {
        func lit(_ red: Double, _ green: Double, _ blue: Double) -> Color { Color(red: red * light, green: green * light, blue: blue * light) }
        let dim = lit(0.56, 0.36, 0.17), bright = lit(1, 0.86, 0.58)
        let across = abs(depth.x), down = abs(depth.y)
        // Shade in the corner between the paper and the wall.
        func corner(_ from: CGPoint, _ to: CGPoint, _ area: CGRect) {
            context.fill(Path(area), with: .linearGradient(Gradient(colors: [Color(red: 0.24, green: 0.11, blue: 0.02).opacity(0.42), .clear]), startPoint: from, endPoint: to))
        }
        if down > 0.3 {
            let isTop = depth.y > 0
            let wall = CGRect(x: 0, y: isTop ? 0 : size.height - down, width: size.width, height: down)
            context.fill(Path(wall), with: .color(isTop ? dim : bright))
            if isTop { corner(CGPoint(x: 0, y: down), CGPoint(x: 0, y: down * 2.2), CGRect(x: 0, y: down, width: size.width, height: down * 1.2)) }
        }
        if across > 0.3 {
            let isLeft = depth.x > 0
            let wall = CGRect(x: isLeft ? 0 : size.width - across, y: 0, width: across, height: size.height)
            context.fill(Path(wall), with: .linearGradient(Gradient(stops: [.init(color: dim, location: 0), .init(color: bright, location: Bulb.height), .init(color: dim, location: 1)]),
                                                           startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            let from = isLeft ? across : size.width - across, to = isLeft ? across * 2.2 : size.width - across * 2.2
            corner(CGPoint(x: from, y: 0), CGPoint(x: to, y: 0), CGRect(x: min(from, to), y: 0, width: across * 1.2, height: size.height))
        }
    }

    /// A blade that ends in a hair.
    private static func needle(_ dial: Dial, at angle: Angle, width: CGFloat) -> Path {
        let end = dial.radius * 1.04
        let hair: CGFloat = 0.35
        let across = CGPoint(x: cos(angle.radians), y: sin(angle.radians))
        let outline: [(distance: CGFloat, half: CGFloat)] = [
            (dial.radius * 0.1, width / 2), (end - tip * 1.4, width * 0.36), (end - tip, hair), (end, hair),
        ]
        let sides = [1.0, -1.0].map { side in
            outline.map { part in
                let middle = dial.point(angle, part.distance)
                return CGPoint(x: middle.x + across.x * part.half * side, y: middle.y + across.y * part.half * side)
            }
        }
        return Path { $0.addLines(sides[0] + sides[1].reversed()); $0.closeSubpath() }
    }
}

/// One of the two bulbs behind the paper. It shows through as a hot spot.
private struct Bulb {
    /// As parts of the width and height of the meter.
    let place: CGFloat
    static let height: CGFloat = 0.78
    let strength: CGFloat

    /// One of them is weaker by now.
    static func pair(_ side: String) -> [Bulb] {
        var wear = Wear(side)
        return [(0.24...0.32, 0.75...1), (0.66...0.76, 0.6...0.9)].map { Bulb(place: wear.number($0.0), strength: wear.number($0.1)) }
    }

    /// `slant` is how far from the side it is seen, where the paper hides less of it.
    func draw(at shift: CGPoint, light: Double, slant: Double, _ size: CGSize, _ context: GraphicsContext) {
        let middle = CGPoint(x: size.width * place + shift.x, y: size.height * Self.height + shift.y)
        let power = min(strength * light * light * (0.72 + 0.38 * slant), 1)
        func spot(_ width: CGFloat, _ height: CGFloat, _ colors: [Color]) {
            var place = context
            place.translateBy(x: middle.x, y: middle.y)
            place.scaleBy(x: 1, y: height / width)
            place.opacity = power
            place.fill(Path(ellipseIn: CGRect(x: -width, y: -width, width: width * 2, height: width * 2)),
                       with: .radialGradient(Gradient(colors: colors), center: .zero, startRadius: 0, endRadius: width))
        }
        let warm = Color(red: 1, green: 0.80, blue: 0.42), hot = Color(red: 1, green: 0.95, blue: 0.76)
        spot(size.width * 0.34, size.width * 0.31, [warm.opacity(0.85), warm.opacity(0.42), warm.opacity(0.14), warm.opacity(0)])
        spot(size.width * 0.115, size.width * 0.10, [hot.opacity(0.95), hot.opacity(0.62), hot.opacity(0.14), hot.opacity(0)])
        // The wire, blurred by the paper.
        spot(size.width * 0.045, size.width * 0.020, [.white, .white.opacity(0.85), .white.opacity(0)])
    }

    func drawSpread(_ shift: CGPoint, light: Double, _ size: CGSize, _ context: GraphicsContext) {
        let (width, height) = (size.width * 0.15, size.height * 0.135)
        var spread = context
        spread.translateBy(x: size.width * place + shift.x, y: size.height * 0.865)
        spread.clip(to: Path(CGRect(x: -width, y: 0, width: width * 2, height: height)))
        spread.opacity = min(strength * light * light, 1)
        spread.fill(Path(CGRect(x: -width, y: 0, width: width * 2, height: height)),
                   with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.90, blue: 0.62).opacity(0.95), Color(red: 1, green: 0.72, blue: 0.32).opacity(0)]),
                                         center: .zero, startRadius: 0, endRadius: width))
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
        // The last number must not go behind the frame when it is seen from the side.
        radius = min(size.width * 0.54, size.height * 0.78)
        pivot = CGPoint(x: size.width / 2, y: size.height * 0.28 + radius)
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
        let top = pivot.y - size.height * 0.175
        let width = max(size.width * 0.21, (size.height - top) * 1.1)
        let cover = CGRect(x: pivot.x - width / 2, y: top, width: width, height: width)
        context.fill(Path(ellipseIn: cover), with: .linearGradient(Gradient(colors: [Color(white: 0.22), Color(white: 0.05)]),
                                                                   startPoint: CGPoint(x: cover.midX, y: cover.minY), endPoint: CGPoint(x: cover.midX, y: size.height)))
    }
}

/// The same marks every time, but others for each meter.
struct Wear: RandomNumberGenerator {
    private var state: UInt64

    init(_ name: String) { state = name.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 } }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func number(_ range: ClosedRange<CGFloat>) -> CGFloat { .random(in: range, using: &self) }
    mutating func point(_ size: CGSize) -> CGPoint { CGPoint(x: number(0...size.width), y: number(0...size.height)) }
}

/// The paper and what is printed on it, which stand still, so that they are
/// drawn once.
private struct VUFace: View {
    let side: String
    /// Paper around what the meter shows, which comes into view from the side.
    let margin: CGFloat

    private static let ink = Color(red: 0.16, green: 0.12, blue: 0.09)
    private static let red = Color(red: 0.80, green: 0.10, blue: 0.09)
    private static let brown = Color(red: 0.42, green: 0.24, blue: 0.08)
    private static let marks: [(decibels: Int, label: String)] = [
        (-20, "20"), (-10, "10"), (-7, "7"), (-5, "5"), (-3, "3"), (-2, "2"), (-1, "1"), (0, "0"), (1, "1"), (2, "2"), (3, "3"),
    ]

    var body: some View {
        Canvas { context, size in
            var context = context
            let whole = Path(CGRect(x: -margin, y: -margin, width: size.width, height: size.height))
            context.translateBy(x: margin, y: margin)
            let size = CGSize(width: size.width - margin * 2, height: size.height - margin * 2)
            var wear = Wear(side)
            let dial = Dial(size)
            context.fill(whole, with: .color(Color(red: 0.68, green: 0.485, blue: 0.25)))
            // What the bulbs light evenly; their spots move, and are drawn apart.
            for bulb in Bulb.pair(side) {
                spot(at: CGPoint(x: size.width * bulb.place, y: size.height * Bulb.height), size.width * 0.62, Color(red: 1, green: 0.90, blue: 0.64), bulb.strength * 0.5, context)
            }
            drawAge(&wear, size, context)

            let line = max(size.width / 200, 0.8)
            context.stroke(dial.arc(0, 1, dial.radius), with: .color(Self.ink), lineWidth: line)
            // The red was printed separately, and not quite in place.
            var second = context
            second.translateBy(x: wear.number(-0.8...0.8), y: wear.number(-0.6...0.6))
            second.stroke(dial.arc(1, 1.41, dial.radius + line * 2.2), with: .color(Self.red.opacity(0.92)), lineWidth: line * 5.5)
            for mark in Self.marks {
                let level = pow(10, Double(mark.decibels) / 20)
                let angle = dial.angle(level)
                let isRed = mark.decibels > 0
                var tick = Path()
                tick.move(to: dial.point(angle, dial.radius))
                tick.addLine(to: dial.point(angle, dial.radius * 1.075))
                let print = isRed ? second : context
                print.stroke(tick, with: .color(isRed ? Self.red : Self.ink), lineWidth: line * 1.3)
                write(mark.label, size.width * 0.052, .semibold, isRed ? Self.red : Self.ink, at: dial.point(angle, dial.radius * 1.155), print)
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
            write("+", size.width * 0.07, .bold, Self.red, at: CGPoint(x: size.width * 0.93, y: size.height * 0.16), second)
            write("VU", size.width * 0.085, .bold, Self.ink, at: CGPoint(x: size.width / 2, y: dial.pivot.y - dial.radius * 0.49), context)
            write(side, size.width * 0.036, .medium, Self.ink.opacity(0.75), at: CGPoint(x: size.width * 0.1, y: size.height * 0.805), context)
            write("Peak", size.width * 0.036, .medium, Self.ink.opacity(0.75), at: CGPoint(x: size.width * 0.907, y: size.height * 0.805), context)
        }
    }

    /// Browned edges, spots and the grain of the paper.
    private func drawAge(_ wear: inout Wear, _ size: CGSize, _ context: GraphicsContext) {
        for corner in [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)] {
            spot(at: corner, size.width * wear.number(0.22...0.5), Self.brown, wear.number(0.2...0.5), context)
        }
        // Where damp once got in.
        let damp = CGPoint(x: size.width * wear.number(0.1...0.9), y: size.height * wear.number(-0.05...0.08))
        let reach = size.width * wear.number(0.11...0.17)
        let edge = Path(ellipseIn: CGRect(x: damp.x - reach, y: damp.y - reach * 0.7, width: reach * 2, height: reach * 1.4))
        context.fill(edge, with: .color(Self.brown.opacity(0.07)))
        context.stroke(edge, with: .color(Self.brown.opacity(0.22)), lineWidth: 1)
        for _ in 0..<14 { spot(at: wear.point(size), size.width * wear.number(0.006...0.022), Self.brown, wear.number(0.15...0.45), context) }
        for _ in 0..<700 {
            let place = wear.point(size)
            let speck = CGRect(x: place.x, y: place.y, width: wear.number(0.4...1.3), height: wear.number(0.4...1))
            context.fill(Path(speck), with: .color((wear.number(0...1) < 0.6 ? Self.brown : .white).opacity(wear.number(0.05...0.2))))
        }
        for _ in 0..<30 {
            let place = wear.point(size)
            var fibre = Path()
            fibre.move(to: place)
            fibre.addQuadCurve(to: CGPoint(x: place.x + wear.number(-9...9), y: place.y + wear.number(-5...5)),
                               control: CGPoint(x: place.x + wear.number(-6...6), y: place.y + wear.number(-6...6)))
            context.stroke(fibre, with: .color(Self.brown.opacity(wear.number(0.08...0.22))), lineWidth: 0.4)
        }
    }

    private func spot(at place: CGPoint, _ radius: CGFloat, _ color: Color, _ strength: CGFloat, _ context: GraphicsContext) {
        let area = CGRect(x: place.x - radius, y: place.y - radius, width: radius * 2, height: radius * 2)
        context.fill(Path(ellipseIn: area), with: .radialGradient(Gradient(colors: [color.opacity(strength), color.opacity(0)]),
                                                                  center: place, startRadius: 0, endRadius: radius))
    }

    private func write(_ text: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color, at place: CGPoint, _ context: GraphicsContext) {
        context.draw(Text(text).font(.system(size: size, weight: weight)).foregroundStyle(color), at: place)
    }
}

/// Moulded acrylic, as on the back of a bicycle: diamonds of four facets, each
/// catching the light in its own way.
private enum Reflector {
    static func draw(in area: CGRect, cell: CGSize, strength: CGFloat = 1, _ context: GraphicsContext) {
        let facets: [(from: CGPoint, to: CGPoint, light: CGFloat)] = [
            (CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1), 0.24), (CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), -0.05),
            (CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1), -0.22), (CGPoint(x: 0, y: 1), CGPoint(x: -1, y: 0), 0.09),
        ]
        var paths = facets.map { _ in Path() }
        var glints = Path(), seams = Path(), tops = Path()
        let half = CGSize(width: cell.width / 2, height: cell.height / 2)
        for row in 0...Int(area.height / half.height) + 1 {
            for column in 0...Int(area.width / cell.width) + 1 {
                let middle = CGPoint(x: area.minX + (CGFloat(column) + (row % 2 == 0 ? 0 : 0.5)) * cell.width, y: area.minY + CGFloat(row) * half.height)
                func corner(_ part: CGPoint) -> CGPoint { CGPoint(x: middle.x + part.x * half.width, y: middle.y + part.y * half.height) }
                for (index, facet) in facets.enumerated() {
                    paths[index].addLines([middle, corner(facet.from), corner(facet.to)])
                    paths[index].closeSubpath()
                }
                let corners = [CGPoint(x: -1, y: 0), CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)]
                seams.addLines(corners.map(corner))
                seams.closeSubpath()
                tops.addLines(corners.map { corner(CGPoint(x: $0.x * 0.45, y: $0.y * 0.45)) })
                tops.closeSubpath()
                if (column * 7 + row * 3) % 5 == 0 { glints.addEllipse(in: CGRect(x: middle.x - 1.6, y: middle.y - 1.6, width: 2, height: 2)) }
            }
        }
        for (path, facet) in zip(paths, facets) {
            context.fill(path, with: .color((facet.light > 0 ? Color.white : .black).opacity(abs(facet.light) * strength)))
        }
        // Edges between the diamonds, or they look like triangles.
        context.stroke(seams, with: .color(.black.opacity(min(0.55 * strength, 1))), lineWidth: 0.9)
        context.fill(tops, with: .color(.white.opacity(0.26 * strength)))
        context.fill(glints, with: .color(.white.opacity(min(0.7 * strength, 1))))
    }
}

/// Light on glass. It moves against what is behind the glass.
struct Reflection: View {
    let strength: Double
    /// Of the glass, how much is lit on top, and how much less at the bottom.
    let width: CGFloat
    let slant: CGFloat

    var body: some View {
        let lean = Tilt.shared.lean
        GeometryReader { area in
            let size = area.size
            // Starts far outside, so that its end never comes into view.
            Path { $0.addLines([CGPoint(x: -size.width, y: 0), CGPoint(x: size.width * width, y: 0),
                                CGPoint(x: size.width * (width - slant), y: size.height), CGPoint(x: -size.width, y: size.height)]) }
                .fill(LinearGradient(colors: [.white.opacity(strength), .white.opacity(strength * 0.15)], startPoint: .top, endPoint: .bottom))
                .offset(x: -(lean.width + lean.height * 0.4) * size.width * 0.22)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The glass over it all: scratches and dust, and moulded acrylic along the
/// bottom. Also drawn once.
private struct VUGlass: View {
    let side: String

    var body: some View {
        Canvas { context, size in
            var wear = Wear(side + " glass")
            let whole = Path(CGRect(origin: .zero, size: size))
            context.fill(whole, with: .linearGradient(Gradient(stops: [.init(color: .black.opacity(0.4), location: 0), .init(color: .clear, location: 0.13)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.fill(whole, with: .linearGradient(Gradient(stops: [.init(color: .black.opacity(0.25), location: 0), .init(color: .clear, location: 0.05)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)))
            let strip = CGRect(x: 0, y: size.height * 0.865, width: size.width, height: size.height * 0.135)
            var acrylic = context
            acrylic.clip(to: Path(strip))
            acrylic.fill(Path(strip), with: .color(Color(red: 1, green: 0.55, blue: 0.12).opacity(0.38)))
            Reflector.draw(in: strip, cell: CGSize(width: size.width / 24, height: size.width / 15), acrylic)
            context.fill(Path(CGRect(x: 0, y: strip.minY - 1, width: size.width, height: 1)), with: .color(.white.opacity(0.45)))
            context.fill(Path(CGRect(x: 0, y: strip.minY, width: size.width, height: 1)), with: .color(.black.opacity(0.35)))

            // Most scratches come from wiping, so they go much the same way.
            let wiped = wear.number(-0.5...0.1)
            for _ in 0..<16 {
                let place = wear.point(size)
                let length = size.width * wear.number(0.03...0.22)
                let angle = wiped + wear.number(-0.25...0.25)
                var scratch = Path()
                scratch.move(to: place)
                scratch.addQuadCurve(to: CGPoint(x: place.x + cos(angle) * length, y: place.y + sin(angle) * length),
                                     control: CGPoint(x: place.x + cos(angle) * length / 2, y: place.y + sin(angle) * length / 2 + wear.number(-3...3)))
                context.stroke(scratch, with: .color(.white.opacity(wear.number(0.10...0.34))), lineWidth: wear.number(0.3...0.8))
            }
            for _ in 0..<45 {
                let place = wear.point(size)
                let width = wear.number(0.6...1.7)
                context.fill(Path(ellipseIn: CGRect(x: place.x, y: place.y, width: width, height: width)), with: .color(.white.opacity(wear.number(0.15...0.45))))
            }
            // Dust gathers at the bottom of the frame.
            for _ in 0..<120 {
                let place = CGPoint(x: wear.number(0...size.width), y: size.height - pow(wear.number(0...1), 3) * size.height * 0.12)
                context.fill(Path(ellipseIn: CGRect(x: place.x, y: place.y, width: 1, height: 1)), with: .color(Color(white: 0.85).opacity(wear.number(0.1...0.4))))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Both meters in the front of an amplifier, next to each other or stacked,
/// whichever makes them larger.
struct VUMeters: View {
    /// Values, because a view given only the analyzer would not be drawn again.
    let needles: [Double]
    let peaks: [Bool]
    let lights: [Double]
    /// Only the metal goes there.
    let insets: EdgeInsets
    private static let shapes = 1.2...1.42
    private static let gap: CGFloat = 12

    var body: some View {
        GeometryReader { area in
            let width = area.size.width - insets.leading - insets.trailing - Self.gap * 2
            let height = area.size.height - insets.top - insets.bottom - Self.gap * 2
            let beside = Self.fit((width - Self.gap) / 2, height)
            let stacked = Self.fit(width, (height - Self.gap) / 2)
            let size = beside.width >= stacked.width ? beside : stacked
            let layout = beside.width >= stacked.width ? AnyLayout(HStackLayout(spacing: Self.gap)) : AnyLayout(VStackLayout(spacing: Self.gap))
            layout {
                ForEach(0..<2, id: \.self) { side in
                    VUMeter(side: side == 0 ? "Left" : "Right", needle: needles[side], isPeak: peaks[side], light: lights[side])
                        .padding(5)
                        .background { Surface(kind: .anodised, radius: 3).equatable() }
                        .frame(width: size.width, height: size.height)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(insets)
        }
        .background { FrontPanel() }
    }

    private static func fit(_ width: CGFloat, _ height: CGFloat) -> CGSize {
        let shape = min(max(width / max(height, 1), shapes.lowerBound), shapes.upperBound)
        let width = max(min(width, height * shape), 1)
        return CGSize(width: width, height: width / shape)
    }
}

/// Brushed metal, drawn once.
struct FrontPanel: View {
    var body: some View {
        Canvas { context, size in
            var wear = Wear("panel")
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(white: 0.21), Color(white: 0.13), Color(white: 0.17), Color(white: 0.09)]),
                startPoint: .zero, endPoint: CGPoint(x: size.width * 0.2, y: size.height)))
            for _ in 0..<Int(size.height * 1.6) {
                let start = CGPoint(x: wear.number(-size.width * 0.3...size.width), y: wear.number(0...size.height))
                var stroke = Path()
                stroke.move(to: start)
                stroke.addLine(to: CGPoint(x: start.x + size.width * wear.number(0.1...0.7), y: start.y))
                context.stroke(stroke, with: .color((wear.number(0...1) < 0.5 ? Color.white : .black).opacity(wear.number(0.02...0.09))), lineWidth: 0.5)
            }
        }
        .accessibilityHidden(true)
    }
}
