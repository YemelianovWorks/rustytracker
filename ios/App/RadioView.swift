import SwiftUI

/// The stations.
struct RadioView: View {
    let open: (NextSong) -> Void
    @Environment(RadioDownloads.self) private var downloads
    @AppStorage(Radio.onlyKeptKey) private var playsOnlyKept = false
    @State private var downloading: Station?
    @Environment(Favorites.self) private var favorites

    var body: some View {
        List {
            if let progress = downloads.progress {
                Section { DownloadProgress(progress: progress, cancel: downloads.cancel) }
            }
            if !favorites.songs.isEmpty {
                Section {
                    Button { open(.radio(.favorites(favorites.songs))) } label: { Label("Favorites", systemImage: "heart.fill") }
                    NavigationLink("^[\(favorites.songs.count) favorite song](inflect: true)") { FavoritesView(open: open) }
                }
            }
            Section {
                ForEach(Station.allCases) { station in
                    HStack {
                        Button { open(.radio(.station(station))) } label: {
                            Label(station.rawValue, systemImage: station.symbol).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        Button("Download \(station.rawValue)", systemImage: "arrow.down.circle") { downloading = station }
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44)
                    }
                    .buttonStyle(.borderless)
                }
            } footer: {
                Text("Plays random songs from Modland without a break. It has no genres, so most stations go by the names of songs.")
            }
            Section { Toggle("Play only downloaded songs", isOn: $playsOnlyKept) }
        }
        .navigationTitle("Radio")
        .navigationDestination(item: $downloading) { StationDownloadView(station: $0) }
    }
}

private struct FavoritesView: View {
    let open: (NextSong) -> Void
    @Environment(Favorites.self) private var favorites
    @State private var downloading: OnlineSong?
    @State private var problem: String?

    var body: some View {
        List {
            if let problem { Section { Text(problem) } }
            OnlineSongRows(songs: favorites.songs, downloading: $downloading, open: open)
        }
        .navigationTitle("Favorites")
        .modifier(OnlineSongOpener(downloading: $downloading, problem: $problem, open: open))
    }
}

private struct DownloadProgress: View {
    let progress: RadioDownloads.Progress
    let cancel: () -> Void

    var body: some View {
        ProgressView(value: Double(progress.done), total: Double(progress.wanted)) {
            Text("Downloading \(progress.station.rawValue): \(progress.done) of \(progress.wanted)")
        }
        Button("Stop downloading", role: .cancel, action: cancel)
    }
}

/// Downloads a station to listen to without a connection.
private struct StationDownloadView: View {
    let station: Station
    @Environment(RadioDownloads.self) private var downloads
    @State private var amount: RadioDownloads.Amount?
    @State private var problem: String?
    @State private var isRemoving = false

    var body: some View {
        List {
            if let problem = downloads.problem ?? problem { Section { Text(problem) } }
            if let progress = downloads.progress {
                Section { DownloadProgress(progress: progress, cancel: downloads.cancel) } footer: {
                    Text("Keep the app open until it is done, or play the radio meanwhile.")
                }
            } else if let amount {
                Section {
                    ForEach(RadioDownloads.choices.filter { $0 <= amount.available - amount.kept }, id: \.self) { count in
                        Button { downloads.start(station, count: count) } label: {
                            LabeledContent("Download \(count) songs", value: "about \(size(count * amount.size))")
                        }
                    }
                } footer: {
                    Text("Picked at random from \(amount.available). Without a connection, the radio plays the downloaded ones.")
                }
                if amount.kept > 0 {
                    Section {
                        LabeledContent("Downloaded", value: "\(amount.kept) songs, \(size(amount.keptSize))")
                        Button("Remove downloads", role: .destructive) { isRemoving = true }
                    }
                }
            } else if problem == nil {
                HStack(spacing: 12) { ProgressView(); Text("Getting the list of songs…") }
            }
        }
        .navigationTitle(station.rawValue)
        .task(id: downloads.progress == nil) { await count() }
        .confirmationDialog("Remove the downloaded songs?", isPresented: $isRemoving, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                downloads.remove(station)
                Task { await count() }
            }
        } message: {
            Text("Other stations may play some of them too.")
        }
    }

    private func count() async {
        do {
            problem = nil
            amount = try await downloads.amount(of: station)
        } catch {
            problem = error.localizedDescription
        }
    }

    private func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }
}

/// What the radio plays, above everything else while it is on.
struct RadioBar: View {
    let radio: Radio
    let player: Player
    @Environment(Favorites.self) private var favorites

    var body: some View {
        if let source = radio.source {
            HStack(spacing: 0) {
                HStack(spacing: 8) {
                    if radio.isChanging { ProgressView().controlSize(.small) } else { Image(systemName: source.symbol).foregroundStyle(Theme.effect) }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(radio.pick?.name ?? "Finding a song…").font(.footnote.bold()).foregroundStyle(Theme.note)
                        Text([source.name, radio.pick?.info.artist].compactMap(\.self).joined(separator: ": "))
                            .font(.caption2).foregroundStyle(Theme.instrument)
                    }
                    .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .modifier(Bevel())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("radio")
                if let song = radio.pick?.info {
                    let isFavorite = favorites.contains(song)
                    Button(isFavorite ? "Remove from favorites" : "Add to favorites", systemImage: isFavorite ? "heart.fill" : "heart") { favorites.toggle(song) }
                }
                Button("Previous song", systemImage: "backward.fill") { radio.previous() }.disabled(radio.isChanging || !radio.canGoBack)
                Button("Next song", systemImage: "forward.fill") { radio.next() }.disabled(radio.isChanging)
                Menu {
                    if let author = radio.pick?.info.author, source != .artist(author) {
                        Button("Radio with \(author)", systemImage: "person") { radio.start(.artist(author)) }
                    }
                    if let time = radio.sleepsAt {
                        Button("Do not stop at \(time.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz") { radio.sleep(after: nil) }
                    }
                    Menu("Stop after", systemImage: "moon.zzz") {
                        ForEach(Radio.sleepMinutes, id: \.self) { minutes in
                            Button("\(minutes) minutes") { radio.sleep(after: minutes) }
                        }
                    }
                } label: {
                    Image(systemName: radio.sleepsAt == nil ? "ellipsis" : "moon.zzz.fill")
                        .foregroundStyle(radio.sleepsAt == nil ? Theme.note : Theme.volume)
                        .frame(width: 38).frame(maxHeight: .infinity).modifier(Bevel())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("More for the radio")
                Button("Turn off the radio", systemImage: "xmark") { radio.turnOff(); player.pause() }
            }
            .buttonStyle(BevelButtonStyle(minWidth: 38))
            .frame(height: 38)
            .background(Theme.shade)
        }
    }
}
