import AVFAudio
import Observation

/// Records a sample with the microphone.
@MainActor
@Observable
final class SampleRecorder {
    private(set) var isRecording = false
    @ObservationIgnored private var recorder: AVAudioRecorder?

    /// Asks for the microphone the first time.
    func start() async throws {
        guard await AVAudioApplication.requestRecordPermission() else {
            throw SongError(reason: "RustyTracker may not use the microphone. You can allow it in Settings, under Privacy & Security.")
        }
        guard !isRecording else { return }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record)
        try session.setActive(true)
        let url = FileManager.default.temporaryDirectory.appending(path: "recording-\(UUID().uuidString).wav")
        let recorder = try AVAudioRecorder(url: url, settings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
        ])
        guard recorder.record(forDuration: TimeInterval(SampleFile.longest)) else { throw SongError(reason: "The recording could not start.") }
        self.recorder = recorder
        isRecording = true
    }

    /// Ends the recording and reads it. The recorder may have stopped by itself
    /// at the longest time or for a call; what it has is kept.
    func finish() throws -> SampleFile? {
        guard let recorder else { return nil }
        recorder.stop()
        self.recorder = nil
        isRecording = false
        defer { recorder.deleteRecording() }
        return try SampleFile(url: recorder.url, name: "Recording")
    }

    func cancel() {
        recorder?.stop()
        recorder?.deleteRecording()
        recorder = nil
        isRecording = false
    }
}
