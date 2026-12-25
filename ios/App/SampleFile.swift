import AVFAudio

/// A sound from a file, mixed down to one channel, because samples have only one.
struct SampleFile: Sendable {
    static let longest = 60

    let name: String
    let frames: [Int16]
    let sampleRate: UInt32

    init(name: String, frames: [Int16], sampleRate: UInt32) {
        self.name = name
        self.frames = frames
        self.sampleRate = sampleRate
    }

    /// Reads WAV, AIFF, M4A, MP3 and whatever else the system can.
    init(url: URL, name: String? = nil) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard file.length > 0, format.sampleRate >= 1 else { throw SongError(reason: "There is no sound in this file.") }
        // A recording that ran to the end can be a little longer.
        guard file.length <= Int64(format.sampleRate) * Int64(Self.longest + 1) else {
            throw SongError(reason: "This sound is longer than \(Self.longest) seconds.")
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else { throw SongError(reason: "This sound cannot be read.") }
        var frames: [Int16] = []
        frames.reserveCapacity(Int(file.length))
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let count = Int(format.channelCount)
            for frame in 0..<Int(buffer.frameLength) {
                // The processing format keeps channels apart, one buffer each.
                let sum = (0..<count).reduce(Float(0)) { $0 + channels[$1][frame] }
                frames.append(Int16(max(-1, min(1, sum / Float(count))) * Float(Int16.max)))
            }
        }
        guard !frames.isEmpty else { throw SongError(reason: "There is no sound in this file.") }
        self.init(name: name ?? url.deletingPathExtension().lastPathComponent, frames: frames, sampleRate: UInt32(format.sampleRate))
    }
}
