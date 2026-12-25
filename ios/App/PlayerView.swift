import SwiftUI
import UniformTypeIdentifiers

struct PlayerView: View {
    @Bindable var player: Player
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingFile = false
    @State private var fileToSave: SongFile?
    /// A song waiting for the user to give up unsaved changes.
    @State private var nextSong: URL?

    var body: some View {
        NavigationStack {
            Group {
                if let song = player.song {
                    nowPlaying(song)
                } else {
                    ContentUnavailableView {
                        Label("No song open", systemImage: "music.note")
                    } description: {
                        Text("Open an XM or MOD file to play it.")
                    } actions: {
                        Button("Open song") { choosingFile = true }.buttonStyle(.borderedProminent)
                    }
                }
            }
            .navigationTitle("RustyTracker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if player.song != nil {
                    Button("Open song", systemImage: "folder") { choosingFile = true }
                    Button("Save as XM", systemImage: "square.and.arrow.down") { save() }
                }
            }
        }
        // XM and MOD have no system file type, so any file can be picked and
        // the engine says whether it is a song.
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): open(url)
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { open($0) }
        .onChange(of: scenePhase) { if scenePhase != .active { player.keepDraft() } }
        .fileExporter(isPresented: isSaving, document: fileToSave, contentType: .xmSong, defaultFilename: player.fileName) { result in
            switch result {
            case .success: player.saved()
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: isAskingToDiscard, titleVisibility: .visible, presenting: nextSong) { url in
            Button("Discard and open", role: .destructive) { Task { await player.open(url) } }
        } message: { _ in
            Text("This song has changes that are not saved.")
        }
        .alert("Something went wrong", isPresented: showingError) {
            Button("OK") {}
        } message: {
            Text(player.errorMessage ?? "")
        }
        .task(id: player.isPlaying) {
            while player.isPlaying, !Task.isCancelled {
                player.refresh()
                try? await Task.sleep(for: .milliseconds(33))
            }
        }
    }

    private func open(_ url: URL) {
        if player.hasUnsavedChanges { nextSong = url } else { Task { await player.open(url) } }
    }

    private func save() {
        do {
            fileToSave = SongFile(data: try player.xm())
        } catch {
            player.errorMessage = error.localizedDescription
        }
    }

    private var isSaving: Binding<Bool> {
        Binding(get: { fileToSave != nil }, set: { if !$0 { fileToSave = nil } })
    }

    private var isAskingToDiscard: Binding<Bool> {
        Binding(get: { nextSong != nil }, set: { if !$0 { nextSong = nil } })
    }

    private var showingError: Binding<Bool> {
        Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })
    }

    private func nowPlaying(_ song: Song) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(song.title.isEmpty ? "Untitled" : song.title)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("title")
                Text("\(song.format) · \(song.channels) channels\(player.hasUnsavedChanges ? " · Edited" : "")")
                    .accessibilityIdentifier("details")
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)
            PatternView(page: player.pattern, channels: song.channels, cursor: player.cursor, isEditable: !player.isPlaying) {
                player.moveCursor(row: $0, channel: $1)
            }
            VStack(spacing: 8) {
                ProgressView(value: Double(player.cursor.order), total: Double(max(song.orders, 1)))
                HStack {
                    if !player.isPlaying {
                        Button("Previous position", systemImage: "chevron.left") { player.moveCursor(order: player.cursor.order - 1, row: 0) }
                            .disabled(player.cursor.order == 0)
                    }
                    Text("Position \(player.cursor.order + 1) of \(song.orders)")
                        .accessibilityIdentifier("position")
                    if !player.isPlaying {
                        Button("Next position", systemImage: "chevron.right") { player.moveCursor(order: player.cursor.order + 1, row: 0) }
                            .disabled(player.cursor.order + 1 >= song.orders)
                    }
                    Spacer()
                    Text("Row \(player.cursor.row)").accessibilityIdentifier("row")
                }
                .labelStyle(.iconOnly)
                .font(.body.monospacedDigit())
            }
            .frame(maxWidth: 560)
            .padding(.horizontal)
            if !player.isPlaying { EditPanel(player: player) }
            HStack(spacing: 40) {
                Button("Stop", systemImage: "stop.fill") { player.stop() }
                Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                    if player.isPlaying { player.pause() } else { player.play() }
                }
            }
            .labelStyle(.iconOnly)
            .font(.system(size: 36))
        }
        .padding(.vertical)
    }
}

extension UTType {
    static let xmSong = UTType(importedAs: "works.yemelianov.rustytracker.xm")
}

/// An XM file on its way to where the user wants it.
struct SongFile: FileDocument {
    static let readableContentTypes: [UTType] = [.xmSong]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
