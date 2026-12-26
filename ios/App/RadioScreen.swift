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

    var body: some View {
        GeometryReader { area in
            let isWide = area.size.width > area.size.height
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            VStack(spacing: 0) {
                if !isFull { header.frame(height: 46) }
                layout {
                    VisualizerView(player: player, insets: isFull ? area.safeAreaInsets : EdgeInsets())
                        .modifier(Sunken())
                        .contentShape(.rect)
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { isFull.toggle() } }
                        .accessibilityAction(named: isFull ? "Show the controls" : "Fill the screen") { isFull.toggle() }
                    if !isFull {
                        VStack(spacing: 0) {
                            notes
                            progress.frame(height: 34)
                            controls.frame(height: 56)
                        }
                        .frame(width: isWide ? min(area.size.width * 0.42, 420) : nil,
                               height: isWide ? nil : min(area.size.height * 0.42, 420))
                    }
                }
            }
            .ignoresSafeArea(edges: isFull ? .all : [])
        }
        .background(Theme.shade)
        .statusBarHidden(isFull)
        .persistentSystemOverlays(isFull ? .hidden : .automatic)
    }

    private var header: some View {
        HStack(spacing: 0) {
            Button("Songs", systemImage: "music.note.list", action: openSongs)
            VStack(alignment: .leading, spacing: 1) {
                Text(radio.pick?.name ?? "Finding a song…")
                    .font(.subheadline.bold())
                    .foregroundStyle(Theme.note)
                    .accessibilityIdentifier("title")
                if let source = radio.source {
                    Text([source.name, radio.pick?.info.artist].compactMap(\.self).joined(separator: ": "))
                        .font(.caption)
                        .foregroundStyle(Theme.instrument)
                        .accessibilityIdentifier("radio")
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .modifier(Bevel())
            if radio.isChanging { ProgressView().controlSize(.small).frame(width: 38).frame(maxHeight: .infinity).modifier(Bevel()) }
            Button("Turn off the radio", systemImage: "xmark") { radio.turnOff(); player.pause() }
        }
        .buttonStyle(BevelButtonStyle(minWidth: 46))
    }

    @ViewBuilder private var notes: some View {
        if radio.pick != nil, let song = player.song {
            NotesView(player: player, song: song).modifier(Sunken())
        } else {
            Theme.ink.modifier(Sunken())
        }
    }

    private var progress: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { _ in
            let (played, seconds) = radio.progress
            HStack(spacing: 10) {
                Text(Self.clock(played))
                GeometryReader { area in
                    ZStack(alignment: .leading) {
                        Theme.ink
                        Theme.volume.frame(width: area.size.width * (seconds > 0 ? min(played / seconds, 1) : 0))
                    }
                }
                .frame(height: 6)
                .modifier(Sunken())
                Text(Self.clock(seconds))
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(Theme.note)
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)
            .modifier(Bevel())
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
        .buttonStyle(BevelButtonStyle(fills: true))
    }

    private var more: some View {
        Menu {
            if let author = radio.pick?.info.author, radio.source != .artist(author) {
                Button("Radio with \(author)", systemImage: "person") { radio.start(.artist(author)) }
            }
            if radio.pick != nil {
                Button("Open in the editor", systemImage: "pianokeys") { radio.turnOff() }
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
                .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Bevel())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More for the radio")
    }

    private static func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.time(pattern: .minuteSecond))
    }
}

/// An edge around something set into the metal.
private struct Sunken: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(1).modifier(Bevel(isSunken: true, fill: Theme.ink)).clipped()
    }
}
