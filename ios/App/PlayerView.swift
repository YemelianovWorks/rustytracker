import SwiftUI
import UniformTypeIdentifiers

struct PlayerView: View {
    @Bindable var player: Player
    let radio: Radio
    @Environment(\.scenePhase) private var scenePhase
    @State private var choosingFile = false
    @State private var choosingSong = false
    @State private var choice: LibraryView.Choice?
    @State private var changingSettings = false
    @State private var editingInstrument = false
    @State private var fileToSave: SongFile?
    /// A MOD file waiting for the user to accept what it loses.
    @State private var lossyFile: SongFile?
    @State private var keepsChanges = false
    @State private var songToExport: Song?
    /// A song waiting for the user to give up unsaved changes.
    @State private var nextSong: NextSong?

    var body: some View {
        Group {
            if radio.source != nil {
                RadioScreen(radio: radio, player: player, openSongs: { choosingSong = true })
            } else if let song = player.song {
                TrackerView(player: player, song: song, openSongs: { choosingSong = true },
                            openSettings: { player.pause(); changingSettings = true },
                            openInstrument: { editingInstrument = true }, save: save)
            } else {
                VStack(spacing: 16) {
                    Text("No song open").font(.panel(24, relativeTo: .title2))
                    Text("Start a new one, or play one from the app, Files or the online library.").font(.panel(16)).multilineTextAlignment(.center)
                    HStack(spacing: 0) {
                        BarKey(title: "New song") { open(.new) }
                        BarKey(title: "Songs") { choosingSong = true }
                    }
                    .buttonStyle(KeyStyle(fills: true))
                    .foregroundStyle(Theme.note)
                    .frame(maxWidth: 300)
                    .frame(height: 48)
                }
                .engraved()
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Chassis() }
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
            SongSettings(player: player, title: player.song?.title ?? "", tempo: player.tempo, restart: player.restart, isLinear: player.isLinear)
        }
        .sheet(item: $songToExport) { song in
            ExportView(song: song, name: player.fileName, leavesOutChannels: player.muted != 0)
        }
        .asks("The file will hold less than the song",
              "This will be lost:\n\(lossyFile?.losses ?? "")\n\n\(lossyFile?.type == .modSong ? "An XM holds more." : "Keep the file you opened, it still has everything.")",
              when: isAskingToLose,
              answers: [.cancel, .init(title: "Save anyway") { [lossyFile] in if let lossyFile { save(lossyFile) } }])
        .fullScreenCover(isPresented: $editingInstrument) { InstrumentView(player: player) }
        // XM, MOD, S3M and IT have no system file type, so any file can be picked and
        // the engine says whether it is a song.
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.data]) { result in
            switch result {
            case .success(let url): open(.file(url))
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .onOpenURL { open(.file($0)) }
        .onChange(of: scenePhase) {
            if scenePhase == .active { radio.returned() } else { player.keepDraft() }
            // Only the radio can be controlled from outside.
            if scenePhase == .background, radio.source == nil { player.pause() }
        }
        .fileExporter(isPresented: isSaving, document: fileToSave, contentType: fileToSave?.type ?? .xmSong, defaultFilename: player.fileName) { result in
            switch result {
            // A MOD that lost something does not replace the song.
            case .success: if !keepsChanges { player.saved() }
            case .failure(let error): player.errorMessage = error.localizedDescription
            }
        }
        .asks("Discard your changes?", "This song has changes that are not saved.", when: isAskingToDiscard,
              answers: [.cancel, .init(title: "Discard and open", role: .destructive) { [nextSong] in if let nextSong { show(nextSong) } }])
        .asks("Something went wrong", player.errorMessage ?? "", when: showingError)
        .modifier(MenuHost())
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
        case .radio(let source): radio.start(source)
        case .file(let url): Task { await player.open(url) }
        }
    }

    private func save(_ format: SaveFormat) {
        do {
            switch format {
            case .xm: offer(try player.xm(), as: .xmSong)
            case .mod: offer(try player.mod(), as: .modSong)
            case .wav:
                player.pause()
                songToExport = try player.songToExport()
            }
        } catch {
            player.errorMessage = error.localizedDescription
        }
    }

    /// Asks first if the file would hold less than the song.
    private func offer(_ made: (data: Data, losses: String), as type: UTType) {
        let file = SongFile(data: made.data, type: type, losses: made.losses)
        if file.losses.isEmpty { save(file) } else { lossyFile = file }
    }

    private func save(_ file: SongFile) {
        // An XM is the most that can be saved, so nothing is left to do after it.
        keepsChanges = file.type == .modSong && !file.losses.isEmpty
        fileToSave = file
    }

    private var isSaving: Binding<Bool> {
        Binding(get: { fileToSave != nil }, set: { if !$0 { fileToSave = nil } })
    }

    private var isAskingToLose: Binding<Bool> {
        Binding(get: { lossyFile != nil }, set: { if !$0 { lossyFile = nil } })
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
    static let modSong = UTType(importedAs: "works.yemelianov.rustytracker.mod")
}

/// A song file on its way to where the user wants it.
struct SongFile: FileDocument {
    static let readableContentTypes: [UTType] = [.xmSong, .modSong]
    let data: Data
    var type = UTType.xmSong
    /// What the file cannot hold, a line for each.
    var losses = ""

    init(data: Data, type: UTType = .xmSong, losses: String = "") {
        self.data = data
        self.type = type
        self.losses = losses
    }

    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
