import SwiftUI

/// The radio while it is on: something to listen to and watch, with nothing to
/// edit.
struct RadioScreen: View {
    let radio: Radio
    let player: Player
    let openSongs: () -> Void
    let openSettings: () -> Void
    @Environment(Favorites.self) private var favorites
    /// Only the picture, until the next tap.
    @State private var isFull = false
    /// On a wide screen the picture is always full, and a tap shows the controls over it.
    @State private var showsControls = false
    @State private var analyzer = AudioAnalyzer()
    @AppStorage(VisualizerView.chosenKey) private var visualizer = Visualizer.meters

    /// Where the wheel is being turned to.
    @State private var cue: Double?

    var body: some View {
        GeometryReader { area in
            let isWide = area.size.width > area.size.height
            let isCovered = isWide || isFull
            ZStack {
                VStack(spacing: 0) {
                    if !isCovered { header.frame(height: 46) }
                    VisualizerView(player: player, analyzer: analyzer, song: radio.pick?.picture, seek: { radio.seek(to: $0.seconds) },
                                   insets: isCovered ? area.safeAreaInsets : EdgeInsets(), isWide: isWide) {
                        withAnimation(.easeInOut(duration: 0.2)) { if isWide { showsControls.toggle() } else { isFull.toggle() } }
                    }
                    // Two meters side by side, or a whole disc; the notes get the rest.
                    .frame(height: isCovered ? nil : visualizer == .disc ? min(area.size.width * 0.9, area.size.height * 0.48)
                        : min(area.size.width * 0.42, area.size.height * 0.4))
                    .animation(.snappy(duration: 0.3), value: visualizer)
                    if !isCovered {
                        VStack(spacing: 0) {
                            SensitivitySlider().frame(height: 40)
                            Tuner(radio: radio).frame(height: Tuner.height)
                            notes
                            deck(isWide: false)
                        }
                        .frame(maxHeight: .infinity)
                    }
                }
                .ignoresSafeArea(edges: isCovered ? .all : [])
                if isWide, showsControls {
                    VStack(spacing: 0) {
                        header.frame(height: 46).background { Surface(kind: .aluminium).equatable() }
                        Spacer()
                        VStack(spacing: 0) {
                            Tuner(radio: radio).frame(height: Tuner.height)
                            deck(isWide: true)
                        }
                        .background { Surface(kind: .aluminium).equatable() }
                    }
                    .transition(.opacity)
                }
            }
            .statusBarHidden(isCovered)
            .persistentSystemOverlays(isCovered ? .hidden : .automatic)
        }
        .background { Chassis() }
        .modifier(MenuHost())
    }

    private var header: some View {
        HStack(spacing: 0) {
            Button("Songs", systemImage: "music.note.list", action: openSongs)
            VStack(alignment: .leading, spacing: 1) {
                Lamps(text: radio.pick?.name ?? "Finding a song…", color: Theme.effect, dot: 5 / 3)
                    .accessibilityIdentifier("title")
                if let source = radio.source {
                    Lamps(text: [source.name, radio.pick?.info.artist].compactMap(\.self).joined(separator: ": "), color: Theme.volume, dot: 1, number: 301)
                        .accessibilityIdentifier("radio")
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .modifier(Display())
            if radio.isChanging { ProgressView().controlSize(.small).tint(Theme.effect).frame(width: 38).frame(maxHeight: .infinity).modifier(Key()) }
            Button("Turn off the radio", systemImage: "xmark") { radio.turnOff(); player.pause() }
        }
        .buttonStyle(KeyStyle(minWidth: 46))
    }

    @ViewBuilder private var notes: some View {
        if radio.pick != nil, let song = player.song {
            NotesView(player: player, song: song, picture: radio.pick?.picture).modifier(Display())
        } else {
            Color.clear.modifier(Display())
        }
    }

    /// Everything to play with: how far the song is, the keys, and the wheel.
    private func deck(isWide: Bool) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        let (played, seconds) = radio.progress
                        ProgressLamps(played: cue ?? played, seconds: seconds)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxHeight: .infinity)
                    .modifier(Display())
                    if isWide { SensitivitySlider() }
                }
                .frame(height: 40)
                controls.frame(height: 56)
            }
            TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                let (played, seconds) = radio.progress
                CueWheel(played: played, seconds: seconds, cue: $cue, seek: radio.seek)
            }
            .frame(width: 96, height: 96)
        }
    }

    private var controls: some View {
        HStack(spacing: 0) {
            let isFavorite = radio.pick.map { favorites.contains($0.info) } ?? false
            Button(isFavorite ? "Remove from favorites" : "Add to favorites", systemImage: isFavorite ? "heart.fill" : "heart") {
                if let song = radio.pick?.info { favorites.toggle(song) }
            }
            .disabled(radio.pick == nil)
            Button("Previous song", systemImage: "backward.fill") { radio.previous() }.disabled(radio.isChanging || !radio.canGoBack)
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill") {
                if player.isPlaying { player.pause() } else { player.play() }
            }
            .disabled(radio.pick == nil)
            Button("Next song", systemImage: "forward.fill") { radio.next() }.disabled(radio.isChanging)
            more
        }
        .font(.title3)
        .buttonStyle(KeyStyle(fills: true))
    }

    private var more: some View {
        PanelMenu {
            if let author = radio.pick?.info.author, radio.source != .artist(author) {
                Button("Radio with \(author)", systemImage: "person") { radio.start(.artist(author)) }
            }
            if radio.pick != nil {
                Button("Open in the editor", systemImage: "pianokeys") { radio.turnOff() }
            }
            if let time = radio.sleepsAt {
                Button("Do not stop at \(time.formatted(date: .omitted, time: .shortened))", systemImage: "moon.zzz") { radio.sleep(after: nil) }
            }
            MenuFold(title: "Stop after", image: "moon.zzz") {
                ForEach(Radio.sleepMinutes, id: \.self) { minutes in
                    Button("\(minutes) minutes") { radio.sleep(after: minutes) }
                }
            }
            Button("Settings", systemImage: "gearshape", action: openSettings)
        } label: {
            Image(systemName: radio.sleepsAt == nil ? "ellipsis" : "moon.zzz.fill")
                .foregroundStyle(radio.sleepsAt == nil ? Theme.note : Theme.volume)
                .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Key())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More for the radio")
    }
}
