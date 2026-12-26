import SwiftUI

/// Makes a WAV file of the song and hands it to the share sheet.
struct ExportView: View {
    let song: Song
    let name: String
    let leavesOutChannels: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var progress = 0.0
    @State private var result: Result<Export, Error>?

    private struct Export {
        let url: URL
        let seconds: Double
        let bytes: Int
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                switch result {
                case nil:
                    ProgressView(value: progress) { Text("Making the file") }
                case .success(let export):
                    Label(export.url.lastPathComponent, systemImage: "waveform").font(.headline)
                    Text("\(Duration.seconds(export.seconds).formatted(.time(pattern: .minuteSecond))), \(export.bytes.formatted(.byteCount(style: .file)))")
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("export details")
                    ShareLink("Share or save", item: export.url).buttonStyle(.borderedProminent)
                case .failure(let error):
                    Text("The file could not be made: \(error.localizedDescription)")
                }
                if leavesOutChannels {
                    Text("Muted channels are left out.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Export as WAV")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(result == nil ? "Cancel" : "Close") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
        .task { await export() }
        .onDisappear {
            if case .success(let export) = result { try? FileManager.default.removeItem(at: export.url) }
        }
    }

    private func export() async {
        let url = URL.temporaryDirectory.appending(path: name.replacing("/", with: "-") + ".wav")
        let (steps, reached) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let work = Task.detached { [song] in
            defer { reached.finish() }
            let seconds = try WAVFile.write(song, to: url) { reached.yield($0) }
            let bytes = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            return Export(url: url, seconds: seconds, bytes: bytes)
        }
        // Closing the sheet cancels this task, and with it the work.
        await withTaskCancellationHandler {
            for await step in steps { progress = step }
            let finished = await work.result
            if Task.isCancelled {
                try? FileManager.default.removeItem(at: url)
            } else {
                result = finished
            }
        } onCancel: {
            work.cancel()
        }
    }
}
