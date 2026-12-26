import SwiftUI

/// The spectrum on columns of rectangular light-emitting diodes, behind smoked
/// acrylic in the front of an amplifier.
struct LEDSpectrum: View {
    let levels: [Float]
    /// Marks that stay at the top for a moment.
    let caps: [Float]
    /// Only the metal goes there.
    let insets: EdgeInsets

    var body: some View {
        GeometryReader { area in
            let size = CGSize(width: max(area.size.width - insets.leading - insets.trailing - 28, 1),
                              height: max(area.size.height - insets.top - insets.bottom - 24, 1))
            let grid = LEDGrid(size, bands: levels.count)
            ZStack {
                ZStack {
                    UnlitLEDs(grid: grid)
                    Canvas { context, _ in draw(grid, context) }
                }
                .drawingGroup()
                .colorEffect(ShaderLibrary.wornDiodes(.float2(grid.pitch), .float2(grid.gap), .float(size.height - LEDGrid.labelHeight)))
                LEDCover()
            }
            .frame(width: size.width, height: size.height)
            .padding(2)
            .background { Surface(kind: .display).equatable() }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(insets)
        }
        .background { FrontPanel() }
        .accessibilityElement()
        .accessibilityLabel("Spectrum")
    }

    private func draw(_ grid: LEDGrid, _ context: GraphicsContext) {
        // One path for each colour and strength is much faster than one for each diode.
        var lit: [LEDGrid.Lamp: (whole: Path, core: Path)] = [:]
        for column in 0..<grid.columns {
            let top = grid.count(levels, column), cap = grid.count(caps, column)
            for row in 0..<grid.rows where row < top || row == cap - 1 {
                let place = grid.place(column, row)
                let lamp = LEDGrid.Lamp(color: grid.color(row), isWeak: grid.isWeak(column, row))
                lit[lamp, default: (Path(), Path())].whole.addRoundedRect(in: place, cornerSize: grid.corner)
                lit[lamp]?.core.addRoundedRect(in: place.insetBy(dx: place.width * 0.13, dy: place.height * 0.24), cornerSize: grid.corner)
            }
        }
        var glow = context
        glow.addFilter(.blur(radius: grid.pitch.height * 0.42))
        glow.blendMode = .plusLighter
        for (lamp, paths) in lit { glow.fill(paths.whole, with: .color(lamp.color.light.opacity(lamp.isWeak ? 0.25 : 0.6))) }
        for (lamp, paths) in lit {
            context.fill(paths.whole, with: .color(lamp.color.light.opacity(lamp.isWeak ? 0.55 : 1)))
            // The chip shows through the matte plastic as a wide, soft spot.
            var core = context
            core.addFilter(.blur(radius: grid.pitch.height * 0.17))
            core.fill(paths.core, with: .color(lamp.color.core.opacity(lamp.isWeak ? 0.3 : 0.7)))
        }
    }
}

/// Where the diodes are, and their colours.
private struct LEDGrid {
    enum Hue { case green, yellow, red

        var light: Color {
            switch self {
            case .green: Color(red: 0.24, green: 0.93, blue: 0.24)
            case .yellow: Color(red: 1.0, green: 0.74, blue: 0.10)
            case .red: Color(red: 1.0, green: 0.16, blue: 0.10)
            }
        }
        var core: Color {
            switch self {
            case .green: Color(red: 0.80, green: 1.0, blue: 0.68)
            case .yellow: Color(red: 1.0, green: 0.95, blue: 0.66)
            case .red: Color(red: 1.0, green: 0.66, blue: 0.55)
            }
        }
    }

    struct Lamp: Hashable {
        let color: Hue
        let isWeak: Bool
    }

    static let labelHeight: CGFloat = 18
    let columns: Int
    let rows: Int
    let pitch: CGSize
    let corner = CGSize(width: 1.2, height: 1.2)
    /// The space around a diode.
    var gap: CGSize { CGSize(width: pitch.width * 0.09, height: pitch.height * 0.15) }
    /// The bands of the spectrum that share a column.
    let shared: Int

    init(_ size: CGSize, bands: Int) {
        // Narrow diodes would not look like diodes.
        shared = size.width / CGFloat(bands) < 20 ? 2 : 1
        columns = bands / shared
        let width = size.width / CGFloat(columns)
        let height = size.height - Self.labelHeight
        rows = min(max(Int(height / (width * 0.46)), 10), 32)
        pitch = CGSize(width: width, height: height / CGFloat(rows))
    }

    func place(_ column: Int, _ row: Int) -> CGRect {
        CGRect(x: CGFloat(column) * pitch.width, y: CGFloat(rows - 1 - row) * pitch.height, width: pitch.width, height: pitch.height)
            .insetBy(dx: gap.width, dy: gap.height)
    }

    func count(_ levels: [Float], _ column: Int) -> Int {
        let level = levels[column * shared..<(column + 1) * shared].max() ?? 0
        return Int((CGFloat(level) * CGFloat(rows)).rounded())
    }

    func color(_ row: Int) -> Hue {
        let part = Double(row) / Double(rows)
        return part >= 0.84 ? .red : part >= 0.64 ? .yellow : .green
    }

    /// A few have lost their strength over the years.
    func isWeak(_ column: Int, _ row: Int) -> Bool { (column * 37 + row * 101 + column * row * 13) % 47 == 5 }

    func label(_ column: Int) -> String {
        let edge = Double(column * shared) + Double(shared) / 2
        let frequency = Spectrum.frequency(ofEdge: edge)
        return frequency < 950 ? "\(Int((frequency / 10).rounded()) * 10)" : String(format: frequency < 9_500 ? "%.1fk" : "%.0fk", frequency / 1_000)
    }
}

/// The diodes without power, which stand still, so that they are drawn once.
private struct UnlitLEDs: View {
    let grid: LEDGrid

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.035, green: 0.035, blue: 0.04)))
            for column in 0..<grid.columns {
                for row in 0..<grid.rows {
                    let place = grid.place(column, row)
                    let body = Path(roundedRect: place, cornerSize: grid.corner)
                    context.fill(body, with: .color(Color(white: 0.09)))
                    context.fill(body, with: .color(grid.color(row).light.opacity(0.17)))
                }
            }
            let step = grid.pitch.width < 24 ? 3 : 2
            for column in stride(from: 0, to: grid.columns, by: step) {
                context.draw(Text(grid.label(column)).font(.system(size: 9, weight: .medium)).foregroundStyle(Color(white: 0.55)),
                             at: CGPoint(x: (CGFloat(column) + 0.5) * grid.pitch.width, y: size.height - LEDGrid.labelHeight / 2 + 1))
            }
        }
    }
}

/// Smoked acrylic with a reflection and fine scratches, also drawn once.
private struct LEDCover: View {
    var body: some View {
        Canvas { context, size in
            var wear = Wear("smoked")
            var shine = Path()
            shine.addLines([.zero, CGPoint(x: size.width * 0.52, y: 0), CGPoint(x: size.width * 0.26, y: size.height), CGPoint(x: 0, y: size.height)])
            context.fill(shine, with: .linearGradient(Gradient(colors: [.white.opacity(0.085), .white.opacity(0.01)]),
                                                      startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            for _ in 0..<18 {
                let place = wear.point(size)
                let length = size.width * wear.number(0.03...0.16)
                let angle = wear.number(-0.6...0.1)
                var scratch = Path()
                scratch.move(to: place)
                scratch.addLine(to: CGPoint(x: place.x + cos(angle) * length, y: place.y + sin(angle) * length))
                context.stroke(scratch, with: .color(.white.opacity(wear.number(0.05...0.17))), lineWidth: 0.5)
            }
        }
        .allowsHitTesting(false)
    }
}
