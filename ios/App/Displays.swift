import SwiftUI

/// What a dot matrix display shows: a character and its look for every place.
struct DotCells: Equatable {
    /// The colours of `DotMatrix`, in order.
    enum Tint: UInt8, CaseIterable { case faint, note, instrument, volume, effect, bright }

    let columns: Int
    private(set) var bytes = Data()

    init(columns: Int) { self.columns = columns }

    var rows: Int { columns == 0 ? 0 : bytes.count / 2 / columns }

    mutating func add(_ character: UInt8, _ color: UInt8, strength: Double = 1) {
        bytes.append(character)
        bytes.append(color << 5 | UInt8(min(max(strength, 0), 1) * 31))
    }

    mutating func add(_ text: String, _ tint: Tint, strength: Double = 1) {
        for character in text.utf8 { add(character, tint.rawValue, strength: strength) }
    }

    /// A place without lamps, as between two parts of a cell.
    mutating func addGap(_ count: Int = 1) { for _ in 0..<count { add(0, 0, strength: 0) } }
}

/// Characters made of lamps. The lamps stay where they are, with their faults,
/// while the text moves through them.
struct DotMatrix: View, Equatable {
    let cells: DotCells
    let pitch: CGSize
    let rowHeight: CGFloat
    var left: CGFloat = 0
    var colors = Self.colors
    /// Makes displays next to each other differ.
    var number = 0
    var halo = 0.27

    static let colors = [Theme.light, Theme.note, Theme.instrument, Theme.volume, Theme.effect, .white]

    nonisolated static func == (one: DotMatrix, other: DotMatrix) -> Bool {
        one.cells == other.cells && one.pitch == other.pitch && one.rowHeight == other.rowHeight && one.left == other.left && one.number == other.number
            && one.colors == other.colors
    }

    /// The lamps of a text about as wide as one of `columnWidth`, on whole pixels so that all look alike.
    static func pitch(columnWidth: CGFloat, scale: CGFloat) -> CGSize {
        let across = max((columnWidth * scale / 6).rounded(), 2)
        return CGSize(width: across / scale, height: (across * 1.25).rounded() / scale)
    }

    var body: some View {
        GeometryReader { area in
            Rectangle().colorEffect(ShaderLibrary.default.dotMatrix(
                .float2(area.size), .float2(pitch), .float(rowHeight), .float(left), .float(CGFloat(cells.columns)), .float(CGFloat(cells.rows)),
                .float2(CGFloat(number % 97) * 131, CGFloat(number / 97) * 57), .float(halo), .data(cells.bytes), .colorArray(colors)))
        }
        .allowsHitTesting(false)
    }
}

/// One line of lamps as wide as its place, for text that changes. Text that is
/// longer runs around, a character at a time, because the places stay. Characters
/// the lamps cannot form are written with ones they can.
struct Lamps: View {
    let text: String
    let color: Color
    /// The distance between lamps.
    var dot: CGFloat = 4 / 3
    /// Whether the text ends at the right side.
    var isTrailing = false
    var number = 300
    @Environment(\.displayScale) private var scale
    @State private var start = Date.now

    private static let step = 0.26
    /// Steps to wait before the text sets off, and spaces between its end and its start.
    private static let rest = 8, gap = 4

    var body: some View {
        let pitch = DotMatrix.pitch(columnWidth: dot * 6, scale: scale)
        GeometryReader { area in
            let places = max(Int((area.size.width + pitch.width) / (pitch.width * 6)), 1)
            let characters = Self.characters(text)
            TimelineView(PeriodicSteps(start: start, step: characters.count > places ? Self.step : nil)) { time in
                DotMatrix(cells: cells(Self.window(characters, places, steps: Int(time.date.timeIntervalSince(start) / Self.step)), places),
                          pitch: pitch, rowHeight: area.size.height, colors: [color], number: number,
                          // Light would run together between small letters.
                          halo: dot > 1 ? 0.2 : 0.1).equatable()
            }
        }
        .onChange(of: text) { start = .now }
        .frame(height: pitch.height * 7 + 4)
        .accessibilityElement()
        .accessibilityLabel(text)
        .accessibilityAddTraits(.isStaticText)
    }

    /// The part of a text that is seen after some steps.
    static func window(_ characters: [UInt8], _ places: Int, steps: Int) -> [UInt8] {
        guard characters.count > places else { return characters }
        let round = characters + [UInt8](repeating: UInt8(ascii: " "), count: gap)
        let first = max(max(steps, 0) % (round.count + rest) - rest, 0)
        return (0..<places).map { round[(first + $0) % round.count] }
    }

    private func cells(_ characters: [UInt8], _ places: Int) -> DotCells {
        let empty = [UInt8](repeating: UInt8(ascii: " "), count: places - characters.count)
        var cells = DotCells(columns: places)
        for character in isTrailing ? empty + characters : characters + empty { cells.add(character, 0) }
        return cells
    }

    static func characters(_ text: String) -> [UInt8] {
        let plain = text.replacingOccurrences(of: "…", with: "...").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "−", with: "-")
        let latin = plain.applyingTransform(.toLatin, reverse: false)?.applyingTransform(.stripCombiningMarks, reverse: false) ?? plain
        return latin.uppercased().unicodeScalars.map { (32..<96).contains($0.value) ? UInt8($0.value) : UInt8(ascii: "?") }
    }
}

/// Every step of a text on its way, or only the start.
private struct PeriodicSteps: TimelineSchedule {
    let start: Date
    let step: Double?

    func entries(from date: Date, mode: Mode) -> AnyIterator<Date> {
        guard let step else { return AnyIterator([start].makeIterator()) }
        var next = max((date.timeIntervalSince(start) / step).rounded(.down), 0)
        return AnyIterator {
            defer { next += 1 }
            // A little late, so that rounding cannot fall before the step.
            return start + next * step + 0.001
        }
    }
}

/// How far a song is: the time, a bar and the length on one line of lamps.
struct ProgressLamps: View {
    let played: Double
    let seconds: Double
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pitch = DotMatrix.pitch(columnWidth: 10, scale: scale)
        GeometryReader { area in
            DotMatrix(cells: cells(max(Int((area.size.width + pitch.width) / (pitch.width * 6)), 1)), pitch: pitch, rowHeight: area.size.height,
                      colors: [Theme.volume, Theme.effect], number: 302, halo: 0.2).equatable()
        }
        .frame(height: pitch.height * 7 + 4)
        .accessibilityElement()
        .accessibilityLabel("\(Self.clock(played)) of \(Self.clock(seconds))")
        .accessibilityAddTraits(.isStaticText)
        .accessibilityIdentifier("progress")
    }

    private func cells(_ places: Int) -> DotCells {
        let (start, end) = (Self.clock(played), Self.clock(seconds))
        // As wide as the length, so that the bar stays where it is.
        let first = [UInt8]((String(repeating: " ", count: max(end.count - start.count, 0)) + start + " ").utf8)
        let last = [UInt8]((" " + end).utf8)
        let bars = max(places - first.count - last.count, 0)
        let lit = seconds > 0 ? Int((min(played / seconds, 1) * Double(bars * 5)).rounded()) : 0
        var cells = DotCells(columns: first.count + bars + last.count)
        for character in first { cells.add(character, 0) }
        for bar in 0..<bars { cells.add(UInt8(128 + min(max(lit - bar * 5, 0), 5)), 1) }
        for character in last { cells.add(character, 0) }
        return cells
    }

    static func clock(_ seconds: Double) -> String { Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond)) }
}

/// A short line of lamps, as large as its text.
struct DotText: View {
    let cells: DotCells
    let dot: CGFloat
    var number = 0
    @Environment(\.displayScale) private var scale

    var body: some View {
        let pitch = DotMatrix.pitch(columnWidth: dot * 6, scale: scale)
        DotMatrix(cells: cells, pitch: pitch, rowHeight: pitch.height * 9, number: number)
            .equatable()
            .frame(width: (CGFloat(cells.columns) * 6 - 1) * pitch.width, height: pitch.height * 9)
    }
}

/// A number that changes, in a small window of its own.
struct Readout: View {
    let text: String
    var color = Theme.effect
    var height: CGFloat = 14

    var body: some View {
        Segments(text: text, color: color, height: height).equatable().padding(.horizontal, 5).modifier(Display()).fixedSize()
    }
}

extension View {
    /// A sentence that changes, on a display.
    func displayed() -> some View {
        foregroundStyle(Theme.effect).shadow(color: Theme.effect.opacity(0.5), radius: 3)
            .padding(8).frame(maxWidth: .infinity, alignment: .leading).modifier(Display())
    }
}

/// Numbers of seven glowing segments, with those that are off just visible.
struct Segments: View, Equatable {
    /// Hex digits, spaces, signs, ":" and "/".
    let text: String
    let color: Color
    var height: CGFloat = 15

    /// Top, upper right, lower right, bottom, lower left, upper left, middle.
    private static let digits: [Character: [Bool]] = [
        "0": 0b1111110, "1": 0b0110000, "2": 0b1101101, "3": 0b1111001, "4": 0b0110011, "5": 0b1011011, "6": 0b1011111, "7": 0b1110000,
        "8": 0b1111111, "9": 0b1111011, "A": 0b1110111, "B": 0b0011111, "C": 0b1001110, "D": 0b0111101, "E": 0b1001111, "F": 0b1000111, "-": 0b0000001, "+": 0b0000001, " ": 0,
    ].mapValues { (bits: Int) in (0..<7).map { bits >> (6 - $0) & 1 == 1 } }

    private var advance: CGFloat { height * 0.68 }

    var body: some View {
        Canvas { context, size in
            var lit = Path(), weak = Path(), dark = Path()
            // The digits lean a little.
            context.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.09, d: 1, tx: height * 0.11, ty: (size.height - height) / 2))
            for (place, character) in text.enumerated() {
                let x = CGFloat(place) * advance
                if character == ":" {
                    for y in [0.3, 0.7] { lit.addEllipse(in: CGRect(x: x + advance * 0.3, y: height * y - height * 0.07, width: height * 0.14, height: height * 0.14)) }
                    continue
                }
                if character == "+" { lit.addRect(CGRect(x: x + height * 0.2, y: height * 0.3, width: height * 0.1, height: height * 0.4)) }
                guard let isOn = Self.digits[character] else {
                    var stroke = Path()
                    stroke.move(to: CGPoint(x: x + advance * 0.55, y: height * 0.15))
                    stroke.addLine(to: CGPoint(x: x + advance * 0.2, y: height * 0.85))
                    context.stroke(stroke, with: .color(Theme.light), lineWidth: 1)
                    continue
                }
                for segment in 0..<7 {
                    let shape = Self.shape(segment, x, height)
                    if !isOn[segment] {
                        dark.addPath(shape)
                    } else if (place * 7 + segment) % 19 == 5 {
                        // Always the same ones have aged.
                        weak.addPath(shape)
                    } else {
                        lit.addPath(shape)
                    }
                }
            }
            context.fill(dark, with: .color(color.opacity(0.09)))
            context.drawLayer { halo in
                halo.addFilter(.blur(radius: height * 0.16))
                halo.fill(lit, with: .color(color.opacity(0.85)))
                halo.fill(weak, with: .color(color.opacity(0.4)))
            }
            context.fill(weak, with: .color(color.opacity(0.55)))
            context.fill(lit, with: .color(color))
            context.stroke(lit, with: .color(.white.opacity(0.18)), lineWidth: 0.4)
        }
        .frame(width: CGFloat(text.count) * advance + height * 0.06, height: height * 1.4)
        .accessibilityHidden(true)
    }

    private static func shape(_ segment: Int, _ x: CGFloat, _ height: CGFloat) -> Path {
        let thick = height * 0.115, width = height * 0.5, half = height / 2, gap = height * 0.02
        func across(_ y: CGFloat) -> [CGPoint] {
            let from = x + thick / 2 + gap, to = x + width - thick / 2 - gap
            return [.init(x: from, y: y), .init(x: from + thick / 2, y: y - thick / 2), .init(x: to - thick / 2, y: y - thick / 2),
                    .init(x: to, y: y), .init(x: to - thick / 2, y: y + thick / 2), .init(x: from + thick / 2, y: y + thick / 2)]
        }
        func down(_ x: CGFloat, _ top: CGFloat) -> [CGPoint] {
            let from = top + thick / 2 + gap, to = top + half - thick / 2 - gap
            return [.init(x: x, y: from), .init(x: x + thick / 2, y: from + thick / 2), .init(x: x + thick / 2, y: to - thick / 2),
                    .init(x: x, y: to), .init(x: x - thick / 2, y: to - thick / 2), .init(x: x - thick / 2, y: from + thick / 2)]
        }
        let left = x + thick / 2, right = x + width - thick / 2
        let points = switch segment {
        case 0: across(thick / 2)
        case 1: down(right, 0)
        case 2: down(right, half)
        case 3: across(height - thick / 2)
        case 4: down(left, half)
        case 5: down(left, 0)
        default: across(half)
        }
        return Path { $0.addLines(points); $0.closeSubpath() }
    }
}
