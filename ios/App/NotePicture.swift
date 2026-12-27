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
    let disc: CGImage?

    static func == (one: SongPicture, other: SongPicture) -> Bool { one.disc === other.disc && one.marks.count == other.marks.count }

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
        disc = Self.disc(channels, marks.count, cells)
    }

    /// The rows of a position for `noteTubes`. Rows that are not played are empty.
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
        guard let index = places[order]?[row], !marks.isEmpty else { return 0 }
        return (Double(index) + 0.5) / Double(marks.count)
    }

    /// The row at a place on the disc.
    func mark(at turn: Double) -> Song.Mark? {
        marks.isEmpty ? nil : marks[min(max(Int((turn - turn.rounded(.down)) * Double(marks.count)), 0), marks.count - 1)]
    }

    // MARK: The disc

    private static let steps = 2048

    private static func disc(_ channels: Int, _ rows: Int, _ cells: [UInt8]) -> CGImage? {
        guard rows > 0, channels > 0 else { return nil }
        var pixels = [UInt8](repeating: 255, count: steps * channels * 4)
        for channel in 0..<channels {
            for step in 0..<steps {
                // As loud as the loudest row that is there.
                let first = step * rows / steps, last = max((step + 1) * rows / steps, first + 1)
                var level = 0.0, instrument: UInt8 = 0
                for row in first..<min(last, rows) {
                    let cell = (row * channels + channel) * cellBytes
                    // Long songs have more rows than steps, short ones the other way around.
                    let part = rows < steps ? min(max((Double(step) + 0.5) * Double(rows) / Double(steps) - Double(row), 0), 1) : 0
                    let here = (Double(cells[cell + 1]) * (1 - part) + Double(cells[cell + 2]) * part) / 255
                    if here > level { (level, instrument) = (here, cells[cell]) }
                }
                let color = tint(Int(instrument))
                let light = level > 0 ? 0.15 + 0.85 * level.squareRoot() : 0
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

/// Rows of a song as glass tubes, a lane for each channel.
struct NoteTubes: View, Equatable {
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
            Rectangle().colorEffect(ShaderLibrary.default.noteTubes(
                .float2(area.size), .float(rowHeight), .float(CGFloat(rows)), .float(CGFloat(ranges.count / 2)), .float(CGFloat(now ?? -1)), .float(isFine ? 1 : 0),
                .data(cells), .floatArray(ranges)))
        }
        .allowsHitTesting(false)
    }
}

/// A whole pattern as a narrow ribbon of tubes, with a line at the current row.
struct PatternRibbon: View {
    let picture: SongPicture
    let order: Int
    let row: Int
    let rows: Int
    let isPlaying: Bool

    var body: some View {
        GeometryReader { area in
            let rowHeight = area.size.height / CGFloat(max(rows, 1))
            NoteTubes(cells: picture.rows(0..<rows, at: order, in: picture.playing), ranges: picture.ranges(of: picture.playing), rows: rows,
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
    /// How strong the bass, the middle and the treble are.
    var beat: (Float, Float, Float) = (0, 0, 0)

    /// Where the disc lies. A flat place shows the upper part of a large one.
    static func place(in size: CGSize) -> (middle: CGPoint, radius: CGFloat) {
        guard size.width > size.height * 1.25 else { return (CGPoint(x: size.width / 2, y: size.height / 2), min(size.width, size.height) * 0.47) }
        let radius = min(size.width * 0.56, size.height * 1.5)
        return (CGPoint(x: size.width / 2, y: size.height * 0.06 + radius), radius)
    }

    var body: some View {
        GeometryReader { area in
            let (middle, radius) = Self.place(in: area.size)
            if let picture, let disc = picture.disc {
                Rectangle().colorEffect(ShaderLibrary.default.songDisc(
                    .float2(area.size), .float2(middle), .float(radius), .float(turn), .float(CGFloat(picture.channels)),
                    .float3(beat.0, beat.1, beat.2), .image(Image(decorative: disc, scale: 1))))
            }
        }
    }
}
