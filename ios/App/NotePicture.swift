import SwiftUI

/// What is heard in every row of a song: how loud and how high every channel is.
struct SongPicture: Equatable, Sendable {
    /// Bytes for a channel in a row, as in `RtHeard`.
    static let cellBytes = 8

    let channels: Int
    let marks: [Song.Mark]
    private let cells: [UInt8]
    /// Where the rows of a position are among the marks.
    private let places: [Int: [Int: Int]]
    /// The lowest and the highest pitch of every channel.
    private let ranges: [Float]
    /// The channels in which something is heard, those with the most first.
    let busiest: [Int]
    /// The same from left to right.
    let playing: [Int]
    /// The whole song, a ring of the disc below the other and once around from left to right.
    let disc: Image?

    static func == (one: SongPicture, other: SongPicture) -> Bool { one.marks == other.marks && one.cells == other.cells }

    init(channels: Int, marks: [Song.Mark], cells: [UInt8]) {
        self.channels = channels
        self.marks = marks
        self.cells = cells
        var places: [Int: [Int: Int]] = [:]
        for (index, mark) in marks.enumerated() { places[mark.order, default: [:]][mark.row] = index }
        self.places = places
        ranges = (0..<channels).flatMap { channel in
            var low: UInt8 = 255, high: UInt8 = 0
            for row in marks.indices {
                let cell = (row * channels + channel) * Self.cellBytes
                guard cells[cell] != 0 else { continue }
                low = min(low, cells[cell + 3], cells[cell + 4])
                high = max(high, cells[cell + 3], cells[cell + 4])
            }
            return low <= high ? [Float(low), Float(high)] : [0, 0]
        }
        let heard = (0..<channels).map { channel in marks.indices.count { cells[($0 * channels + channel) * Self.cellBytes + 1] > 0 } }
        busiest = heard.indices.filter { heard[$0] > 0 }.sorted { (heard[$0], -$0) > (heard[$1], -$1) }
        playing = busiest.sorted()
        // Made once: a new one for every frame would flicker.
        disc = Self.disc(channels, marks.count, cells).map { Image(decorative: $0, scale: 1) }
    }

    /// The rows of a position for `NoteLanes`. Rows that are not played are empty.
    func rows(_ rows: Range<Int>, at order: Int, in channels: [Int]) -> Data {
        var data = Data(capacity: rows.count * channels.count * Self.cellBytes)
        let played = places[order] ?? [:]
        for row in rows {
            for channel in channels {
                if let index = played[row] {
                    let start = (index * self.channels + channel) * Self.cellBytes
                    data.append(contentsOf: cells[start..<start + Self.cellBytes])
                } else {
                    data.append(contentsOf: repeatElement(0, count: Self.cellBytes))
                }
            }
        }
        return data
    }

    func ranges(of channels: [Int]) -> [Float] { channels.flatMap { [ranges[$0 * 2], ranges[$0 * 2 + 1]] } }

    /// How far through the disc a row is, from 0 to 1.
    func turn(order: Int, row: Int) -> Double {
        guard let index = index(order: order, row: row) else { return 0 }
        return (Double(index) + 0.5) / Double(marks.count)
    }

    func index(order: Int, row: Int) -> Int? { places[order]?[row] }

    /// How long a row plays, in seconds.
    func length(of index: Int) -> Double {
        let next = min(index + 1, marks.count - 1)
        return next > 0 ? max(marks[next].seconds - marks[next - 1].seconds, 0.01) : 0.1
    }

    /// The row at a place on the disc.
    func mark(at turn: Double) -> Song.Mark? {
        marks.isEmpty ? nil : marks[min(max(Int((turn - turn.rounded(.down)) * Double(marks.count)), 0), marks.count - 1)]
    }

    // MARK: The disc

    /// Enough for a disc as wide as a phone on its side.
    private static let steps = 4096

    private static func disc(_ channels: Int, _ rows: Int, _ cells: [UInt8]) -> CGImage? {
        guard rows > 0, channels > 0 else { return nil }
        var pixels = [UInt8](repeating: 255, count: steps * channels * 4)
        for channel in 0..<channels {
            // A note has one light from its start until it is no longer heard, which
            // is brighter for louder ones.
            var lights = [Double](repeating: 0, count: rows)
            var starts = [Bool](repeating: false, count: rows)
            var first = 0
            for row in 0...rows {
                let cell = (row * channels + channel) * cellBytes
                if row < rows {
                    starts[row] = cells[cell + 5] & 1 != 0 || row > 0 && cells[cell] != cells[cell - channels * cellBytes]
                    lights[row] = Double(max(cells[cell + 1], cells[cell + 2])) / 255
                }
                guard row == rows || starts[row] else { continue }
                let loudest = lights[first..<row].max() ?? 0
                for part in first..<row { lights[part] = lights[part] > max(loudest * 0.06, 0.01) ? 0.55 + 0.45 * loudest.squareRoot() : 0 }
                first = row
            }
            for step in 0..<steps {
                // Long songs have more rows than steps, short ones the other way around.
                let from = step * rows / steps, to = min(max((step + 1) * rows / steps, from + 1), rows)
                guard let row = (from..<to).max(by: { lights[$0] < lights[$1] }) else { continue }
                // Some metal is left between two notes.
                let part = (Double(step) + 0.5) * Double(rows) / Double(steps) - Double(row)
                let isGap = rows * 3 < steps && starts[row] && part < 0.2
                let color = tint(Int(cells[(row * channels + channel) * cellBytes]))
                let light = isGap ? 0 : lights[row]
                let pixel = (channel * steps + step) * 4
                pixels[pixel] = UInt8(color.red * light * 255)
                pixels[pixel + 1] = UInt8(color.green * light * 255)
                pixels[pixel + 2] = UInt8(color.blue * light * 255)
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: steps, height: channels, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: steps * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)
    }

    /// The colour of the glass, as in the shader.
    static func tint(_ instrument: Int) -> (red: Double, green: Double, blue: Double) {
        let hue = 0.58 + Double(instrument) * 0.382
        func part(_ shift: Double) -> Double {
            let place = (hue + shift).truncatingRemainder(dividingBy: 1) * 6
            return 1 + (min(max(abs(place - 3) - 1, 0), 1) - 1) * 0.72
        }
        return (part(0), part(2 / 3), part(1 / 3))
    }
}

/// What notes are drawn as.
enum NoteLook: String, CaseIterable {
    case segments = "Segments", tubes = "Glass"
    static let key = "noteLook"
}

/// Rows of a song as segments of a display or glass tubes, a lane for each channel.
struct NoteLanes: View, Equatable {
    let look: NoteLook
    let cells: Data
    let ranges: [Float]
    let rows: Int
    let rowHeight: CGFloat
    /// The row that plays, or nil if none does.
    let now: Int?
    /// Rows of a few points show less.
    var isFine = true

    var body: some View {
        GeometryReader { area in
            let shader = look == .segments ? ShaderLibrary.default.noteSegments : ShaderLibrary.default.noteTubes
            Rectangle().colorEffect(shader(
                .float2(area.size), .float(rowHeight), .float(CGFloat(rows)), .float(CGFloat(ranges.count / 2)), .float(CGFloat(now ?? -1)), .float(isFine ? 1 : 0),
                .data(cells), .floatArray(ranges)))
        }
        .allowsHitTesting(false)
    }
}

/// A whole pattern as a narrow ribbon, with a line at the current row.
struct PatternRibbon: View {
    let picture: SongPicture
    let order: Int
    let row: Int
    let rows: Int
    let isPlaying: Bool
    @AppStorage(NoteLook.key) private var look = NoteLook.segments

    var body: some View {
        GeometryReader { area in
            let rowHeight = area.size.height / CGFloat(max(rows, 1))
            NoteLanes(look: look, cells: picture.rows(0..<rows, at: order, in: picture.playing), ranges: picture.ranges(of: picture.playing), rows: rows,
                      rowHeight: rowHeight, now: isPlaying ? row : nil, isFine: false)
                .equatable()
            Theme.cursor.frame(height: 1).offset(y: (CGFloat(row) + 0.5) * rowHeight)
        }
        .padding(.horizontal, 3)
        .background(Theme.ink)
        .accessibilityHidden(true)
    }
}

/// Lines across all channels where the song leaves its way: red after a row
/// that jumps or loops, amber at a change of tempo.
struct FlowLines: View {
    let page: PatternPage
    let shown: Range<Int>
    let rowHeight: CGFloat

    var body: some View {
        Canvas { context, size in
            for row in shown.clamped(to: page.rows.indices) {
                guard let flow = page.flow[row] else { continue }
                let top = size.height / 2 + (CGFloat(row - shown.lowerBound) - CGFloat(shown.count) / 2) * rowHeight
                let line = CGRect(x: 0, y: flow == .leaves ? top + rowHeight - 1 : top, width: size.width, height: 1)
                context.fill(Path(line.insetBy(dx: 0, dy: -2)), with: .color(flow.color.opacity(0.22)))
                context.fill(Path(line), with: .color(flow.color.opacity(0.9)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// The song as the disc of a musical box. The part that plays is at the top.
struct SongDisc: View {
    let picture: SongPicture?
    let turn: Double
    private static let blank = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                         bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)?.makeImage().map { Image(decorative: $0, scale: 1) }
    /// Only the upper part, as wide as there is room.
    var showsTop = false

    nonisolated static func place(in size: CGSize, showsTop: Bool = false) -> (middle: CGPoint, radius: CGFloat) {
        if showsTop {
            let radius = size.width * 0.47
            return (CGPoint(x: size.width / 2, y: size.height * 0.05 + radius), radius)
        }
        return (CGPoint(x: size.width / 2, y: size.height / 2), min(size.width, size.height) * 0.47)
    }

    /// How far around the disc a point is, clockwise from the top, from -0.5 to 0.5.
    nonisolated static func angle(of point: CGPoint, in size: CGSize, showsTop: Bool = false) -> Double {
        let middle = place(in: size, showsTop: showsTop).middle
        return atan2(point.x - middle.x, middle.y - point.y) / (2 * .pi)
    }

    var body: some View {
        GeometryReader { area in
            let (middle, radius) = Self.place(in: area.size, showsTop: showsTop)
            // Before the first song it has no slots.
            if let disc = picture?.disc ?? Self.blank {
                Rectangle().colorEffect(ShaderLibrary.default.songDisc(
                    .float2(area.size), .float2(middle), .float(radius), .float(turn), .float(CGFloat(picture?.channels ?? 1)),
                    .image(disc)))
            }
        }
    }
}

/// Turns the disc evenly while the song goes from row to row.
@MainActor
final class DiscMotion {
    /// In rows since the start of the song.
    private var shown: Double?
    private var index = 0
    /// How long the row has been playing.
    private var elapsed = 0.0
    private var last: Date?

    /// How far the disc has turned, from 0 to 1.
    func turn(_ picture: SongPicture?, order: Int, row: Int, isPlaying: Bool, at date: Date) -> Double {
        guard let picture, !picture.marks.isEmpty else { shown = nil; return 0 }
        let passed = min(max(date.timeIntervalSince(last ?? date), 0), 0.1)
        last = date
        elapsed += isPlaying ? passed : 0
        // Rows that the song only repeats are not on the disc.
        if let new = picture.index(order: order, row: row), new != index { (index, elapsed) = (new, 0) }
        index = min(index, picture.marks.count - 1)
        let count = Double(picture.marks.count), length = picture.length(of: index)
        let target = Double(index) + (isPlaying || elapsed > 0 ? min(elapsed / length, 1) : 0.5)
        guard var shown else { self.shown = target; return target / count }
        if isPlaying, elapsed < length * 1.5 { shown += passed / length }
        // Rows are noticed a little early or late, so it only leans towards them.
        // From the end to the start is not far.
        var away = (target - shown) / count
        away -= away.rounded()
        shown += away * count * (1 - exp(-passed * 5))
        shown -= (shown / count).rounded(.down) * count
        self.shown = shown
        return shown / count
    }

    /// Goes on from where a finger left the disc.
    func leave(at turn: Double, of picture: SongPicture?) {
        if let picture { shown = turn * Double(picture.marks.count) }
    }
}

/// A disc held by a finger.
struct DiscGrip {
    private(set) var turn: Double
    private var angle: Double
    private let showsTop: Bool

    init(turn: Double, at point: CGPoint, in size: CGSize, showsTop: Bool = false) {
        self.turn = turn
        self.showsTop = showsTop
        angle = SongDisc.angle(of: point, in: size, showsTop: showsTop)
    }

    mutating func move(to point: CGPoint, in size: CGSize) {
        let new = SongDisc.angle(of: point, in: size, showsTop: showsTop)
        var moved = new - angle
        moved -= moved.rounded()
        // The ends of the song do not meet.
        turn = min(max(turn - moved, 0), 0.9999)
        angle = new
    }
}
