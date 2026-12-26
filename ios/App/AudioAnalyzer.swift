import Accelerate
import Foundation

/// Turns the sound of the last moments into what meters and pictures show. One
/// is shared by all of them, and moves on once for each frame drawn.
@MainActor
final class AudioAnalyzer {
    /// A needle with the weight of a real VU meter's.
    struct Needle {
        /// 1 is 0 VU; the end of the scale, +3 VU, is 1.41.
        private(set) var place = 0.0
        private var speed = 0.0

        /// Gets to 99 % in 0.3 s and goes a little past it, as the standard for VU meters asks.
        var pull = 13.5
        var damping = 0.81
        /// How much of the speed is left after hitting a stop.
        private static let bounce = 0.28
        private static let step = 0.002
        static let end = 1.48

        mutating func move(to target: Double, for time: Double) {
            var left = time
            while left > 0 {
                let step = min(left, Self.step)
                speed += (pull * pull * (target - place) - 2 * damping * pull * speed) * step
                place += speed * step
                if place < 0 || place > Self.end { (place, speed) = (min(max(place, 0), Self.end), -speed * Self.bounce) }
                left -= step
            }
        }
    }

    /// An old bulb with a bad contact: now and then it dips for a moment.
    struct Bulb {
        private(set) var brightness = 1.0
        private var wait = Double.random(in: 3...12)
        /// When each dip of this time starts, and how deep it is.
        private var dips: [(start: Double, depth: Double)] = []
        private var time = 0.0

        static let waits = 6.0...24.0
        static let deepest = 0.5
        /// Between the starts of dips, so that there are never more than three in
        /// a second, which can be harmful to some people.
        static let apart = 0.36
        private static let length = 0.13

        mutating func move(for elapsed: Double) {
            time += elapsed
            if dips.isEmpty, time >= wait {
                time = 0
                dips = (0..<Int.random(in: 1...3)).map { (Double($0) * Self.apart + .random(in: 0...0.04), .random(in: 0.2...Self.deepest)) }
            }
            guard let last = dips.last else { return }
            if time > last.start + 1 { (dips, wait, time) = ([], .random(in: Self.waits), 0) }
            let depth = dips.last { $0.start <= time && time < $0.start + Self.length }?.depth ?? 0
            // Off at once, but the wire takes a moment to glow again.
            brightness = depth > 0 ? 1 - depth : min(brightness + elapsed * 3, 1)
        }
    }

    /// The loudness that is 0 VU. Some songs are five times as loud as others, so
    /// it slowly follows the music, as if someone set the meters for each song.
    struct Reference {
        private(set) var level = 0.3
        /// Most of the time the needle is near -4 VU.
        private static let usual = 0.63
        private static let seconds = 5.0
        private static let quietest = 0.08

        mutating func hear(_ loudness: Double, for time: Double) {
            // Pauses in the music say nothing about how loud it is.
            guard loudness > 0.01 else { return }
            let wanted = max(loudness / Self.usual, Self.quietest)
            level += (wanted - level) * (1 - exp(-time / Self.seconds))
        }
    }

    nonisolated static let bands = 24
    nonisolated static let size = 2048

    /// No two meters are quite alike.
    private(set) var needles = [Needle(), Needle(pull: 13.0, damping: 0.76)]
    /// How bright the bulbs of each meter are. Loud music leaves them less power.
    var lights: [Double] { bulbs.map { $0.brightness * power } }
    /// Off for people who asked for less motion.
    var flickers = true
    private var bulbs = [Bulb(), Bulb()]
    private var power = 1.0
    /// How much stronger everything is shown than it is, in decibels.
    var sensitivity = 0.0
    nonisolated static let sensitivities = -12.0...12.0
    /// Whether a side reached full scale a moment ago.
    var peaks: [Bool] { peakTimes.map { $0 > 0 } }
    /// From 0 to 1, from low to high notes.
    private(set) var levels = [Float](repeating: 0, count: bands)
    /// The highest levels, which wait a little and then fall.
    private(set) var caps = [Float](repeating: 0, count: bands)
    private(set) var left = [Float](repeating: 0, count: size)
    private(set) var right = [Float](repeating: 0, count: size)
    /// Seconds of music, so that pictures stand still while it does.
    private(set) var time = 0.0

    var bass: Float { average(0..<5) }
    var middle: Float { average(5..<14) }
    var treble: Float { average(14..<Self.bands) }

    private static let peakHold = 0.6
    private static let capHold: Float = 0.35
    private static let capFall: Float = 0.7
    private static let levelFall: Float = 1.9

    private var reference = Reference()
    private var peakTimes = [0.0, 0.0]
    private var capTimes = [Float](repeating: 0, count: bands)
    private var last: Date?
    private var written: UInt64 = 0
    private let spectrum = Spectrum()

    /// Moves everything on to `date`. A song that is not playing is silent.
    func update(_ song: Song?, isPlaying: Bool, sampleRate: Double, at date: Date) {
        // Several views may draw the same frame.
        guard last != date else { return }
        let elapsed = min(max(date.timeIntervalSince(last ?? date), 0), 0.1)
        last = date
        guard isPlaying, let song else {
            return move(for: elapsed, sampleRate: sampleRate, hearing: 0)
        }
        time += elapsed
        let written = song.heard(left: &left, right: &right)
        // Sound arrives in blocks, so a frame may bring none or several.
        let new = written >= self.written ? Int(min(written - self.written, UInt64(Self.size))) : Self.size
        self.written = written
        move(for: elapsed, sampleRate: sampleRate, hearing: max(new, Int(sampleRate / 60)))
    }

    private func move(for elapsed: Double, sampleRate: Double, hearing frames: Int) {
        if frames == 0 {
            left = [Float](repeating: 0, count: Self.size)
            right = left
        }
        let count = min(max(frames, 1), Self.size)
        let parts = [left, right].map { $0.suffix(count) }
        // The mean, scaled so that a sine shows its effective value.
        let loudness = parts.map { Double(vDSP.meanMagnitude($0)) * 1.11 }
        reference.hear(loudness.max()!, for: elapsed)
        let gain = pow(10, sensitivity / 20)
        for (side, part) in parts.enumerated() {
            needles[side].move(to: loudness[side] / reference.level * gain, for: elapsed)
            peakTimes[side] = vDSP.maximumMagnitude(part) >= 0.98 ? Self.peakHold : peakTimes[side] - elapsed
        }
        let heard = frames == 0 ? [Float](repeating: 0, count: Self.bands)
            : spectrum.levels(of: vDSP.multiply(Float(gain) * 0.5, vDSP.add(left, right)), sampleRate: sampleRate)
        let load = min((needles[0].place + needles[1].place) / 2, 1.2)
        // Slow, and never enough to flash.
        let wanted = 1 - 0.13 * load - 0.012 * (sin(time * 2.3) + sin(time * 3.7 + 1))
        power += (wanted - power) * min(elapsed * 6, 1)
        for side in bulbs.indices { if flickers { bulbs[side].move(for: elapsed) } else { bulbs[side] = Bulb() } }
        let elapsed = Float(elapsed)
        for band in 0..<Self.bands {
            levels[band] = max(heard[band], levels[band] - Self.levelFall * elapsed)
            capTimes[band] -= elapsed
            if levels[band] >= caps[band] {
                (caps[band], capTimes[band]) = (levels[band], Self.capHold)
            } else if capTimes[band] <= 0 {
                caps[band] = max(caps[band] - Self.capFall * elapsed, levels[band])
            }
        }
    }

    private func average(_ bands: Range<Int>) -> Float { vDSP.mean(levels[bands]) }
}

/// How strong the notes of each band are.
final class Spectrum {
    private static let size = AudioAnalyzer.size
    private static let lowest = 45.0
    private static let highest = 16_000.0
    /// What is this much below full scale is not shown.
    private static let range: Float = 54
    /// High notes are weaker in most music.
    private static let tilt: Float = 2.5

    private let transform = vDSP.FFT(log2n: vDSP_Length(size.trailingZeroBitCount), radix: .radix2, ofType: DSPSplitComplex.self)!
    private let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)

    static func frequency(ofEdge edge: Double) -> Double {
        lowest * pow(highest / lowest, edge / Double(AudioAnalyzer.bands))
    }

    func levels(of sound: [Float], sampleRate: Double) -> [Float] {
        let half = Self.size / 2
        let windowed = vDSP.multiply(sound, window)
        var real = [Float](repeating: 0, count: half)
        var imaginary = real
        var powers = real
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes { bytes in
                    vDSP_ctoz(bytes.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(half))
                }
                transform.forward(input: split, output: &split)
                // The first holds two numbers that are not wanted.
                (split.realp[0], split.imagp[0]) = (0, 0)
                vDSP.squareMagnitudes(split, result: &powers)
            }
        }
        // A full-scale sine comes out as half the size after the window.
        let full = Float(half * half)
        let perBin = sampleRate / Double(Self.size)
        return (0..<AudioAnalyzer.bands).map { band in
            let first = min(max(Int(Self.frequency(ofEdge: Double(band)) / perBin), 1), half - 1)
            let end = min(max(Int(Self.frequency(ofEdge: Double(band + 1)) / perBin), first + 1), half)
            let power = vDSP.maximum(powers[first..<end]) / full
            let octaves = Float(log2(Self.frequency(ofEdge: Double(band)) / 1_000))
            let loudness = 10 * log10(max(power, 1e-12)) + Self.tilt * octaves
            return min(max((loudness + Self.range) / Self.range, 0), 1)
        }
    }
}
