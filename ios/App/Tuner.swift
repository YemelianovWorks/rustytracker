import SwiftUI

/// The dial of an old receiver: names printed on black glass in rows, with bulbs
/// at its ends and a needle behind it. Letting go of the needle changes the station.
struct Tuner: View {
    let radio: Radio
    /// Where the finger has the needle, from 0 to 1.
    @State private var held: Double?

    static let stations = Station.allCases
    static let height: CGFloat = 86
    private static let margin: CGFloat = 20
    /// The rows are not taken in order, so that the names do not form a staircase.
    private static let rows = [0, 2, 1, 3]

    /// `nil` for what is not on the dial, such as the songs of one artist.
    private var tuned: Station? {
        if case .station(let station) = radio.source { station } else { nil }
    }

    /// The station under the needle.
    private var shown: Station? { held.map(Self.station) ?? tuned }

    static func place(of station: Station) -> Double {
        Double(stations.firstIndex(of: station) ?? 0) / Double(stations.count - 1)
    }

    static func station(at place: Double) -> Station {
        stations[Int((min(max(place, 0), 1) * Double(stations.count - 1)).rounded())]
    }

    var body: some View {
        GeometryReader { area in
            let reach = area.size.width - Self.margin * 2
            ZStack(alignment: .leading) {
                Surface(kind: .display, radius: 3).equatable()
                Canvas { context, size in Self.drawLight(size, context) }
                // Between stations and off the dial it waits at the left end.
                needle
                    .offset(x: Self.margin + reach * (held ?? tuned.map(Self.place) ?? -0.035) - 8)
                    .sunken(Recess.tube)
                    .animation(held == nil ? .spring(duration: 0.45, bounce: 0.25) : nil, value: held ?? tuned.map(Self.place))
                Canvas { context, size in Self.drawNames(size, lit: shown, context) }
                Recess(depth: Recess.tube)
                Surface(kind: .glass).equatable()
            }
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { held = min(max((($0.location.x - Self.margin) / reach), 0), 1) }
                .onEnded { _ in
                    if let shown { tune(to: shown) }
                    held = nil
                })
        }
        .clipShape(.rect(cornerRadius: 3))
        .padding(1)
        .sensoryFeedback(.selection, trigger: shown)
        .accessibilityElement()
        .accessibilityLabel("Tuner")
        .accessibilityValue(shown?.rawValue ?? radio.source?.name ?? "")
        .accessibilityAdjustableAction { direction in
            let next = tuned.flatMap(Self.stations.firstIndex).map { $0 + (direction == .increment ? 1 : -1) } ?? 0
            if Self.stations.indices.contains(next) { tune(to: Self.stations[next]) }
        }
    }

    private func tune(to station: Station) {
        if station != tuned { radio.start(.station(station)) }
    }

    /// A painted wire, lit by the bulbs.
    private var needle: some View {
        ZStack {
            Rectangle().fill(Theme.cursor.opacity(0.35)).frame(width: 7).blur(radius: 3)
            Rectangle().fill(Theme.cursor).frame(width: 2)
            Rectangle().fill(.white.opacity(0.35)).frame(width: 0.6).offset(x: -0.4)
        }
        .frame(width: 16)
        .padding(.vertical, 4)
    }

    /// How much of the light of the bulbs gets to a place, from 0 to 1. The right one is weaker by now.
    private static func light(_ x: CGFloat, _ width: CGFloat) -> Double {
        let left = exp(-pow(x / width / 0.55, 2)), right = exp(-pow((1 - x / width) / 0.45, 2))
        return min(0.55 + 0.45 * left + 0.32 * right, 1)
    }

    private static func drawLight(_ size: CGSize, _ context: GraphicsContext) {
        for (x, power) in [(0.0, 0.42), (size.width, 0.30)] {
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                Gradient(colors: [Color(red: 1, green: 0.62, blue: 0.24).opacity(power), Color(red: 0.8, green: 0.35, blue: 0.08).opacity(power * 0.3), .clear]),
                center: CGPoint(x: x, y: size.height * 0.5), startRadius: 0, endRadius: max(size.width * 0.36, size.height)))
        }
    }

    private static func drawNames(_ size: CGSize, lit: Station?, _ context: GraphicsContext) {
        let reach = size.width - margin * 2
        let scale: CGFloat = 13
        let row = (size.height - scale - 6) / CGFloat(rows.count)
        let font = Font.custom("DINAlternate-Bold", fixedSize: min(max(size.width / 34, 10.5), 15))
        let paint = Color(red: 0.98, green: 0.88, blue: 0.68)
        func x(_ index: Double) -> CGFloat { margin + reach * index / Double(stations.count - 1) }

        // A line through each row, interrupted by its names.
        var gaps = rows.map { _ in [CGRect]() }
        for (index, station) in stations.enumerated() {
            let line = rows[index % rows.count]
            let isLit = station == lit
            let place = x(Double(index))
            let text = context.resolve(Text(station.label).font(font).foregroundStyle(isLit ? Color(red: 1, green: 0.97, blue: 0.88) : paint.opacity(0.78 * light(place, size.width))))
            let width = text.measure(in: size).width
            let middle = CGPoint(x: min(max(place, width / 2 + 5), size.width - width / 2 - 5), y: 4 + row * (CGFloat(line) + 0.5))
            gaps[line].append(CGRect(x: middle.x - width / 2 - 4, y: 0, width: width + 8, height: 1))
            if isLit {
                var glow = context
                glow.addFilter(.shadow(color: Theme.effect, radius: 5))
                glow.draw(text, at: middle)
            }
            context.draw(text, at: middle)
        }
        for (line, gaps) in gaps.enumerated() {
            let y = 4 + row * (CGFloat(line) + 0.5)
            var start: CGFloat = 8
            for gap in gaps.sorted(by: { $0.minX < $1.minX }) + [CGRect(x: size.width - 8, y: 0, width: 0, height: 0)] {
                if gap.minX > start { context.fill(Path(CGRect(x: start, y: y - 0.3, width: gap.minX - start, height: 0.6)), with: .color(paint.opacity(0.26))) }
                start = max(start, gap.maxX)
            }
        }
        // The scale, with a longer mark for each station.
        let steps = (stations.count - 1) * 5
        for step in 0...steps {
            let place = x(Double(step) / 5)
            let isStation = step % 5 == 0
            let isLit = isStation && stations[step / 5] == lit
            let height: CGFloat = isStation ? 9 : 4
            context.fill(Path(CGRect(x: place - 0.5, y: size.height - 3 - height, width: 1, height: height)),
                         with: .color(isLit ? Theme.effect : paint.opacity((isStation ? 0.8 : 0.4) * light(place, size.width))))
        }
    }
}
