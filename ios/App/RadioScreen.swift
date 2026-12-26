import SwiftUI

/// The radio while it is on: something to listen to and watch, with nothing to
/// edit.
struct RadioScreen: View {
    let radio: Radio
    let player: Player
    let openSongs: () -> Void
    @Environment(Favorites.self) private var favorites
    /// Only the picture, until the next tap.
    @State private var isFull = false
    /// On a wide screen the picture is always full, and a tap shows the controls over it.
    @State private var showsControls = false
    @State private var analyzer = AudioAnalyzer()

    var body: some View {
        GeometryReader { area in
            let isWide = area.size.width > area.size.height
            let isCovered = isWide || isFull
            ZStack {
                VStack(spacing: 0) {
                    if !isCovered { header.frame(height: 46) }
                    VisualizerView(player: player, analyzer: analyzer, insets: isCovered ? area.safeAreaInsets : EdgeInsets()) {
                        withAnimation(.easeInOut(duration: 0.2)) { if isWide { showsControls.toggle() } else { isFull.toggle() } }
                    }
                    // Two meters side by side; the notes get the rest.
                    .frame(height: isCovered ? nil : min(area.size.width * 0.42, area.size.height * 0.4))
                    if !isCovered {
                        VStack(spacing: 0) {
                            SensitivitySlider().frame(height: 40)
                            notes
                            progress.frame(height: 34)
                            controls.frame(height: 56)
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
                            HStack(spacing: 0) { progress; SensitivitySlider() }.frame(height: 40)
                            controls.frame(height: 52)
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
            NotesView(player: player, song: song).modifier(Display())
        } else {
            Color.clear.modifier(Display())
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let (played, seconds) = radio.progress
            HStack(spacing: 10) {
                Readout(text: Self.places(played), color: Theme.volume)
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Color.clear
                        Theme.volume.frame(width: area.size.width * (seconds > 0 ? min(played / seconds, 1) : 0))
                    }
                }
                .frame(height: 6)
                .modifier(Display())
                Readout(text: Self.places(seconds), color: Theme.volume)
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .modifier(Plate())
            .accessibilityElement()
            .accessibilityLabel("\(Self.clock(played)) of \(Self.clock(seconds))")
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
        } label: {
            Image(systemName: radio.sleepsAt == nil ? "ellipsis" : "moon.zzz.fill")
                .foregroundStyle(radio.sleepsAt == nil ? Theme.note : Theme.volume)
                .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Key())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More for the radio")
    }

    /// The time with a place for every digit it may need.
    private static func places(_ seconds: Double) -> String {
        let clock = clock(seconds)
        return String(repeating: " ", count: max(5 - clock.count, 0)) + clock
    }

    private static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }
}
