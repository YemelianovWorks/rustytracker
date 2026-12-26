import SwiftUI

/// Where a song comes from: new, in the app, in Files or online.
struct LibraryView: View {
    enum Choice { case song(NextSong), files }

    /// What was picked, for when this view has closed.
    @Binding var choice: Choice?
    @Environment(\.dismiss) private var dismiss

    /// See ios/SONGS.md for where they come from.
    static let included = (Bundle.main.urls(forResourcesWithExtension: "xm", subdirectory: nil) ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button("New song", systemImage: "plus") { choose(.new) }
                    Button("Open from Files", systemImage: "folder") { choice = .files; dismiss() }
                    NavigationLink { OnlineView(open: choose) } label: { Label("Online library", systemImage: "globe") }
                    NavigationLink { RadioView(open: choose) } label: { Label("Radio", systemImage: "radio") }
                }
                Section {
                    ForEach(Self.included, id: \.self) { url in
                        Button(url.deletingPathExtension().lastPathComponent) { choose(.file(url)) }
                    }
                } header: {
                    Text("In the app")
                } footer: {
                    Text("By Drozerix, in the public domain.")
                }
            }
            .navigationTitle("Songs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }

    private func choose(_ song: NextSong) {
        choice = .song(song)
        dismiss()
    }
}

/// Searches Modland and opens what is picked.
private struct OnlineView: View {
    let open: (NextSong) -> Void
    @State private var songs: [OnlineSong]?
    @State private var text = ""
    @State private var found: [OnlineSong] = []
    @State private var downloading: OnlineSong?
    @State private var problem: String?
    @State private var attempt = 0

    var body: some View {
        List {
            if let problem {
                Section {
                    Text(problem)
                    if songs == nil { Button("Try again") { attempt += 1 } }
                }
            }
            if text.isEmpty {
                Section { rows(Modland.classics) } header: { Text("Classics") } footer: {
                    Text("From Modland, a public archive of tracker music. The songs belong to their authors.")
                }
            } else if songs == nil, problem == nil {
                HStack(spacing: 12) { ProgressView(); Text("Getting the list of songs…") }
            } else if found.isEmpty, problem == nil {
                Text("Nothing found").foregroundStyle(.secondary)
            } else {
                rows(found)
            }
        }
        .navigationTitle("Online library")
        .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Artist or song")
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .disabled(downloading != nil)
        .task(id: attempt) {
            do {
                problem = nil
                songs = try await Task.detached { try await Modland.standard.songs() }.value
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
            }
        }
        .task(id: Search(text: text, isReady: songs != nil)) {
            // Waits for a pause in typing.
            guard let songs, (try? await Task.sleep(for: .milliseconds(200))) != nil else { return }
            let search = Task.detached { [text] in Modland.search(songs, for: text) }
            let result = await withTaskCancellationHandler { await search.value } onCancel: { search.cancel() }
            if !Task.isCancelled { found = result }
        }
        .task(id: downloading) {
            guard let song = downloading else { return }
            do {
                let file = try await Modland.standard.file(for: song)
                if !Task.isCancelled { open(.file(file)) }
            } catch {
                if !Task.isCancelled { problem = "\(song.title): \(error.localizedDescription)" }
            }
            downloading = nil
        }
    }

    private struct Search: Equatable { let text: String; let isReady: Bool }

    private func rows(_ songs: [OnlineSong]) -> some View {
        ForEach(songs) { song in
            Button { downloading = song } label: {
                HStack {
                    VStack(alignment: .leading) {
                        Text(song.title)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if downloading == song {
                        ProgressView()
                    } else if song.size > 0 {
                        Text(song.size.formatted(.byteCount(style: .file))).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(.primary)
        }
    }
}

/// A song on its way to the player.
enum NextSong: Equatable {
    case new
    case file(URL)
    case radio(Station)
}
