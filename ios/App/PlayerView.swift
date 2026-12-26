import SwiftUI
import UniformTypeIdentifiers

struct PlayerView: View {
    @Bindable var player: Player
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingFile = false
    @State private var choosingSong = false
    @State private var choice: LibraryView.Choice?
    @State private var changingSettings = false
    @State private var editingInstrument = false
    @State private var fileToSave: SongFile?
    /// A song waiting for the user to give up unsaved changes.
    @State private var nextSong: NextSong?

    var body: some View {
        Group {
            if let song = player.song {
                TrackerView(player: player, song: song, openSongs: { choosingSong = true },
                            openSettings: { player.pause(); changingSettings = true },
                            openInstrument: { editingInstrument = true }, save: save)
            } else {
                ContentUnavailableView {
                    Label("No song open", systemImage: "music.note")
                } description: {
                    Text("Start a new one, or play one from the app, Files or the online library.")
                } actions: {
                    Button("New song") { open(.new) }.buttonStyle(.borderedProminent)
                    Button("Songs") { choosingSong = true }
                }
            }
        }
        .preferredColorScheme(.dark)
        .tint(Theme.instrument)
        // Another dialog may only follow once the sheet is gone.
        .sheet(isPresented: $choosingSong, onDismiss: {
            switch choice {
            case .song(let song): open(song)
            case .files: choosingFile = true
            case nil: break
            }
            choice = nil
        }) {
            LibraryView(choice: $choice)
        }
        .sheet(isPresented: $changingSettings) {
            SongSettings(player: player, title: player.song?.title ?? "", tempo: player.tempo, restart: player.restart)
        }
        .fullScreenCover(isPresented: $editingInstrument) { InstrumentView(player: player) }
        // XM and MOD have no system file type, so any file can be picked and
        // the engine says whether it is a song.
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): open(.file(url))
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { open(.file($0)) }
        .onChange(of: scenePhase) { if scenePhase != .active { player.keepDraft() } }
        .fileExporter(isPresented: isSaving, document: fileToSave, contentType: .xmSong, defaultFilename: player.fileName) { result in
            switch result {
            case .success: player.saved()
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .confirmationDialog("Discard your changes?", isPresented: isAskingToDiscard, titleVisibility: .visible, presenting: nextSong) { song in
            Button("Discard and open", role: .destructive) { show(song) }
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

    private func open(_ song: NextSong) {
        if player.hasUnsavedChanges { nextSong = song } else { show(song) }
    }

    private func show(_ song: NextSong) {
        switch song {
        case .new: player.startNewSong()
        case .file(let url): Task { await player.open(url) }
        }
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
