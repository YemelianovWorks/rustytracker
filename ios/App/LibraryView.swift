import SwiftUI

/// Where a song comes from: new, in the app, in Files or online.
struct LibraryView: View {
    enum Choice { case song(NextSong), files }
    /// Where to begin. Going back from another page than the songs closes the view.
    enum Page: Identifiable {
        case songs, online, radio
        var id: Self { self }
    }

    /// What was picked, for when this view has closed.
    @Binding var choice: Choice?
    var page = Page.songs
    @Environment(\.dismiss) private var dismiss

    /// See ios/SONGS.md for where they come from.
    static let included = (Bundle.main.urls(forResourcesWithExtension: "xm", subdirectory: nil) ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var body: some View {
        PanelPages {
            switch page {
            case .songs: songs
            case .online: OnlineView(open: choose)
            case .radio: RadioView(open: choose)
            }
        }
    }

    private var songs: some View {
        PanelList {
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
        .panelBar("Songs", trailing: { BarKey(title: "Done") { dismiss() } })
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
        PanelList {
            if let problem {
                Section {
                    Text(problem)
                    if songs == nil { Button("Try again") { attempt += 1 } }
                }
            }
            if text.isEmpty {
                Section { OnlineSongRows(songs: Modland.classics, downloading: $downloading, open: open) } header: { Text("Classics") } footer: {
                    Text("From Modland, a public archive of tracker music. The songs belong to their authors.")
                }
            } else if songs == nil, problem == nil {
                HStack(spacing: 12) { ProgressView(); Text("Getting the list of songs…") }
            } else if found.isEmpty, problem == nil {
                Text("Nothing found").foregroundStyle(.secondary)
            } else {
                Section {
                    Button("Play these on the radio", systemImage: "radio") { open(.radio(.search(text))) }
                }
                OnlineSongRows(songs: found, downloading: $downloading, open: open)
            }
        }
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { SearchField(prompt: "Artist or song", text: $text) }
        .panelBarWithBack("Online library")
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
        .modifier(OnlineSongOpener(downloading: $downloading, problem: $problem, open: open))
    }

    private struct Search: Equatable { let text: String; let isReady: Bool }
}

/// Online songs to open, keep as favorites, or start the radio with.
struct OnlineSongRows: View {
    let songs: [OnlineSong]
    @Binding var downloading: OnlineSong?
    let open: (NextSong) -> Void
    @Environment(Favorites.self) private var favorites

    var body: some View {
        ForEach(songs) { song in
            Group {
                HStack {
                    VStack(alignment: .leading) {
                        Text(song.title)
                        Text(song.artist).font(.panel(12, relativeTo: .caption)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if favorites.contains(song) { Image(systemName: "heart.fill").foregroundStyle(Theme.cursor).accessibilityLabel("Favorite") }
                    if downloading == song {
                        ProgressView()
                    } else if song.size > 0 {
                        Text(song.size.formatted(.byteCount(style: .file))).font(.panel(12, relativeTo: .caption)).foregroundStyle(.secondary)
                    }
                }
            }
            .modifier(HeldMenu(name: "Song menu", tapped: { downloading = song }) {
                FavoriteButton(song: song)
                if let author = song.author {
                    Button("Radio with \(author)", systemImage: "radio") { open(.radio(.artist(author))) }
                }
            })
            .swipeActions { FavoriteButton(song: song).tint(Theme.cursor) }
        }
    }
}

struct FavoriteButton: View {
    let song: OnlineSong
    @Environment(Favorites.self) private var favorites

    var body: some View {
        let isFavorite = favorites.contains(song)
        Button(isFavorite ? "Remove from favorites" : "Add to favorites", systemImage: isFavorite ? "heart.slash" : "heart") { favorites.toggle(song) }
    }
}

/// Downloads the picked song and opens it.
struct OnlineSongOpener: ViewModifier {
    @Binding var downloading: OnlineSong?
    @Binding var problem: String?
    let open: (NextSong) -> Void

    func body(content: Content) -> some View {
        content
            .disabled(downloading != nil)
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
}

/// A song on its way to the player.
enum NextSong: Equatable {
    case new
    case file(URL)
    case radio(RadioSource)
}
