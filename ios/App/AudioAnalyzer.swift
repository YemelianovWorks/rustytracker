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
        private static let pull = 13.5
        private static let damping = 0.81
        private static let step = 0.002
        static let end = 1.48

        mutating func move(to target: Double, for time: Double) {
            var left = time
            while left > 0 {
                let step = min(left, Self.step)
                speed += (Self.pull * Self.pull * (target - place) - 2 * Self.damping * Self.pull * speed) * step
                place += speed * step
                if place < 0 || place > Self.end { (place, speed) = (min(max(place, 0), Self.end), 0) }
                left -= step
            }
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

    private(set) var needles = [Needle(), Needle()]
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
        for (side, part) in parts.enumerated() {
            needles[side].move(to: loudness[side] / reference.level, for: elapsed)
            peakTimes[side] = vDSP.maximumMagnitude(part) >= 0.98 ? Self.peakHold : peakTimes[side] - elapsed
        }
        let heard = frames == 0 ? [Float](repeating: 0, count: Self.bands)
            : spectrum.levels(of: vDSP.multiply(0.5, vDSP.add(left, right)), sampleRate: sampleRate)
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

    static func frequency(ofEdge edge: Int) -> Double {
        lowest * pow(highest / lowest, Double(edge) / Double(AudioAnalyzer.bands))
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
            let first = min(max(Int(Self.frequency(ofEdge: band) / perBin), 1), half - 1)
            let end = min(max(Int(Self.frequency(ofEdge: band + 1) / perBin), first + 1), half)
            let power = vDSP.maximum(powers[first..<end]) / full
            let octaves = Float(log2(Self.frequency(ofEdge: band) / 1_000))
            let loudness = 10 * log10(max(power, 1e-12)) + Self.tilt * octaves
            return min(max((loudness + Self.range) / Self.range, 0), 1)
        }
    }
}
