import Foundation

/// Plays a song into a WAV file: 16-bit stereo at 48 kHz.
enum WAVFile {
    static let sampleRate = 48_000
    private static let frameBytes = 4
    private static let headerBytes = 44
    private static let chunk = 8_192

    /// Writes `song` from where it is until it ends or starts over, and returns
    /// its length in seconds. A cancelled or failed export leaves no file.
    static func write(_ song: Song, to url: URL, progress: @Sendable (Double) -> Void) throws -> Double {
        let seconds = song.seconds
        let frames = Int((seconds * Double(sampleRate)).rounded())
        guard frames > 0 else { throw SongError(reason: "This song cannot be played.") }
        do {
            try Data().write(to: url)
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.write(contentsOf: header(frames: frames))

            var left = [Float](repeating: 0, count: chunk), right = left
            var written = 0
            while written < frames {
                try Task.checkCancellation()
                let count = min(chunk, frames - written)
                song.render(sampleRate: UInt32(sampleRate), left: &left, right: &right, frames: count)
                guard song.position.state != .failed else {
                    throw SongError(reason: "The song has something the engine cannot play.")
                }
                var samples: [Int16] = []
                samples.reserveCapacity(count * 2)
                for frame in 0..<count {
                    samples.append(pcm(left[frame]))
                    samples.append(pcm(right[frame]))
                }
                try file.write(contentsOf: samples.withUnsafeBytes { Data($0) })
                written += count
                progress(Double(written) / Double(frames))
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        return seconds
    }

    private static func pcm(_ value: Float) -> Int16 { Int16(clamping: Int((value * 32_768).rounded())).littleEndian }

    private static func header(frames: Int) -> Data {
        let sound = frames * frameBytes
        var data = Data("RIFF".utf8)
        func append(_ value: some FixedWidthInteger) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        append(UInt32(headerBytes - 8 + sound))
        data.append(Data("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1)) // PCM
        append(UInt16(2)) // channels
        append(UInt32(sampleRate))
        append(UInt32(sampleRate * frameBytes))
        append(UInt16(frameBytes))
        append(UInt16(16)) // bits
        data.append(Data("data".utf8))
        append(UInt32(sound))
        return data
    }
}
