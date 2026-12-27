import Foundation
import Observation

/// Plays random songs from the online library one after another.
@MainActor
@Observable
final class Radio {
    /// A downloaded song, read and measured.
    struct Pick: Sendable {
        let info: OnlineSong
        let editor: SongEditor
        let song: Song
        let seconds: Double
        var marks: [Song.Mark] = []
        var picture: SongPicture?

        var name: String { (info.title as NSString).deletingPathExtension }
    }

    /// Finds a song, which must not be one of the given.
    typealias Finder = @Sendable (RadioSource, Set<OnlineSong>) async throws -> Pick
    /// Gets a song that was played before.
    typealias Loader = @Sendable (OnlineSong) async throws -> Pick

    private(set) var source: RadioSource?
    private(set) var pick: Pick?
    /// What the last song looks like, also while the first one of another station is looked for.
    private(set) var picture: SongPicture?
    /// Between songs, or before the first one.
    private(set) var isChanging = false
    /// When the radio falls silent, if a sleep timer is set.
    private(set) var sleepsAt: Date?
    var canGoBack: Bool { place > 0 }
    /// How much of the song was heard, and how long it is, in seconds.
    var progress: (played: Double, seconds: Double) {
        pick.map { (min(played, length(of: $0)), length(of: $0)) } ?? (0, 0)
    }

    @ObservationIgnored private let player: Player
    @ObservationIgnored private let find: Finder
    @ObservationIgnored private let load: Loader
    @ObservationIgnored private let nowPlaying: NowPlaying?
    /// The next songs, each looked for once the one before it is there.
    @ObservationIgnored private var queue: [Task<Pick, any Error>] = []
    @ObservationIgnored private var changing: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    /// The songs played, and which of them is playing.
    private var history: [OnlineSong] = []
    private var place = 0
    /// How much of the song was heard, in seconds.
    @ObservationIgnored private var played = 0.0
    /// The player's settings and song when the radio last had a say.
    @ObservationIgnored private var repeats = Song.Repeat.off
    @ObservationIgnored private var opened = 0
    @ObservationIgnored private var wasPlaying = false

    /// Some songs only play for this long, others never end.
    nonisolated static let shortest = 20.0
    private static let longest = 600.0
    private static let ahead = 3
    /// How long a song that starts over takes to fade out.
    nonisolated static let songFade = 6.0
    nonisolated static let sleepFade = 30.0
    static let sleepMinutes = [15, 30, 45, 60, 90]

    init(player: Player, nowPlaying: NowPlaying? = nil, find: @escaping Finder = Radio.find, load: @escaping Loader = Radio.load) {
        self.player = player
        self.nowPlaying = nowPlaying
        self.find = find
        self.load = load
        nowPlaying?.handle = { [weak self] in await self?.handle($0) }
    }

    /// Turns the radio on. The first song replaces the one that is open.
    func start(_ source: RadioSource) {
        // Another station does not keep the user awake for longer.
        let (sleepsAt, wasOn) = (sleepsAt, self.source != nil)
        stop()
        self.sleepsAt = sleepsAt
        // The system lets no app in the background start a widget, so that one stays.
        if wasOn {
            nowPlaying?.show(.init(station: source.name, title: "Finding a song…", artist: "", isPlaying: false, played: 0, seconds: 0, canGoBack: false))
        }
        player.pause()
        self.source = source
        repeats = player.repeats
        opened = player.opened
        player.repeats = .off
        player.onEnd = { [weak self] in self?.next() }
        next()
        watching = Task { [weak self] in
            // Also while the app is in the background, where no view does it.
            while let radio = self, !Task.isCancelled {
                let start = ContinuousClock.now
                // Smooth enough for fading.
                try? await Task.sleep(for: .milliseconds(radio.player.loudness < 1 ? 50 : 500))
                radio.watch(since: start)
            }
        }
    }

    /// Leaves the song open.
    func turnOff() {
        guard source != nil else { return }
        stop()
        picture = nil
        nowPlaying?.clear()
    }

    private func stop() {
        guard source != nil else { return }
        for task in [changing, watching] { task?.cancel() }
        for task in queue { task.cancel() }
        (changing, watching, queue) = (nil, nil, [])
        (history, place) = ([], 0)
        source = nil
        pick = nil
        sleepsAt = nil
        isChanging = false
        player.onEnd = nil
        player.repeats = repeats
        player.loudness = 1
    }

    /// Goes to another song, or on through those gone back from. This one plays
    /// until that is there.
    func next() {
        guard source != nil, !isChanging else { return }
        if place + 1 < history.count { return goBack(to: place + 1) }
        fillQueue()
        let following = queue.removeFirst()
        change { [weak self] in
            if case .success(let pick) = await following.result { return pick }
            // The connection may be back, or there are songs from before.
            guard let search = self?.search() else { throw CancellationError() }
            return try await search.value
        } then: { [weak self] pick in
            guard let self else { return }
            history.append(pick.info)
            place = history.count - 1
        }
    }

    func previous() {
        guard source != nil, !isChanging, canGoBack else { return }
        goBack(to: place - 1)
    }

    private func goBack(to place: Int) {
        let (info, load) = (history[place], load)
        change { try await load(info) } then: { [weak self] _ in self?.place = place }
    }

    private func change(to find: @escaping @MainActor () async throws -> Pick, then done: @escaping @MainActor (Pick) -> Void) {
        isChanging = true
        changing = Task { [weak self] in
            do {
                let pick = try await find()
                guard let self, !Task.isCancelled else { return }
                isChanging = false
                // The user may have opened or changed a song meanwhile.
                guard player.opened == opened, self.pick == nil || !player.hasUnsavedChanges else { return turnOff() }
                done(pick)
                play(pick)
            } catch {
                guard let self, !Task.isCancelled else { return }
                turnOff()
                player.pause()
                player.errorMessage = "The radio stopped: \(error.localizedDescription)"
            }
        }
    }

    /// Plays on from the row nearest before a time.
    func seek(to seconds: Double) {
        guard let pick, player.opened == opened, let mark = Self.landing(at: seconds, from: played, in: pick.marks) else { return }
        player.jump(to: mark)
        played = mark.seconds
        updateVolume()
        show()
    }

    /// The row to go on from. While a part of a pattern repeats, no row is new, so
    /// winding on from there leaves the part behind instead of starting it over.
    static func landing(at seconds: Double, from played: Double, in marks: [Song.Mark]) -> Song.Mark? {
        let before = marks.last { $0.seconds <= seconds } ?? marks.first
        if seconds > played, let before, before.seconds <= played { return marks.first { $0.seconds > seconds } }
        return before
    }

    /// Pauses after a while, or never.
    func sleep(after minutes: Int?) {
        sleepsAt = minutes.map { .now + Double($0) * 60 }
        updateVolume()
    }

    func handle(_ action: RadioAction) async {
        guard source != nil else {
            // Left over from before the app was closed.
            nowPlaying?.clear()
            return
        }
        // Until the first song of a station is there, the player has another one.
        guard pick != nil else { return }
        switch action {
        case .playOrPause: if player.isPlaying { player.pause() } else { player.play() }
        case .play: if !player.isPlaying { player.play() }
        case .pause: player.pause()
        case .next: next()
        case .previous: previous()
        }
        if action == .next || action == .previous { await changing?.value } else { show() }
    }

    /// Puts the widget back if the system took it away, which it does after hours.
    func returned() { if pick != nil { show() } }

    /// Songs are downloaded early, because the system may stop a silent app in
    /// the background, and the connection may be gone for a while.
    private func fillQueue() {
        while queue.count < Self.ahead, let search = search() { queue.append(search) }
    }

    private func search() -> Task<Pick, any Error>? {
        guard let source else { return nil }
        let (find, before, heard) = (find, queue, Set(history))
        return Task.detached {
            var heard = heard
            for task in before { if let pick = try? await task.value { heard.insert(pick.info) } }
            try Task.checkCancellation()
            return try await find(source, heard)
        }
    }

    private func play(_ pick: Pick) {
        self.pick = pick
        picture = pick.picture
        played = 0
        player.play(pick.editor, pick.song, named: pick.name)
        opened = player.opened
        // Not before, or the end of a faded song would be heard.
        updateVolume()
        fillQueue()
        show()
    }

    private func watch(since start: ContinuousClock.Instant) {
        guard let pick else {
            if player.opened != opened { turnOff() }
            return
        }
        guard player.opened == opened, !player.hasUnsavedChanges else { return turnOff() }
        player.refresh()
        if player.isPlaying { played += (ContinuousClock.now - start) / .seconds(1) }
        if let sleepsAt, sleepsAt <= .now {
            self.sleepsAt = nil
            player.pause()
        }
        updateVolume()
        if player.isPlaying != wasPlaying { show() }
        if played > length(of: pick) + Self.songFade { next() }
    }

    private func length(of pick: Pick) -> Double { min(pick.seconds, Self.longest) }

    /// Songs that end do so by themselves; the others go on, and fade out as they start over.
    private func updateVolume() {
        let song = pick.map { Self.volume(left: length(of: $0) + Self.songFade - played, fade: Self.songFade) } ?? 1
        let sleep = sleepsAt.map { Self.volume(left: $0.timeIntervalSinceNow, fade: Self.sleepFade) } ?? 1
        player.loudness = min(song, sleep)
    }

    /// Falls evenly to the ear.
    nonisolated static func volume(left: Double, fade: Double) -> Float {
        let part = Float(min(max(left / fade, 0), 1))
        return part * part
    }

    private func show() {
        guard let source, let pick else { return }
        wasPlaying = player.isPlaying
        nowPlaying?.show(.init(station: source.name, title: pick.name, artist: pick.info.artist, isPlaying: wasPlaying,
                               played: played, seconds: length(of: pick), canGoBack: canGoBack))
    }

    // MARK: Finding songs

    /// The setting to play only songs kept for offline.
    nonisolated static let onlyKeptKey = "radioPlaysOnlyKept"

    nonisolated static func find(_ source: RadioSource, except heard: Set<OnlineSong>) async throws -> Pick {
        try await find(source, except: heard, in: .standard, onlyKept: UserDefaults.standard.bool(forKey: onlyKeptKey))
    }

    /// A random song that can be played. Without a connection, one that was
    /// downloaded before.
    nonisolated static func find(_ source: RadioSource, except heard: Set<OnlineSong>, in modland: Modland, onlyKept: Bool = false) async throws -> Pick {
        if onlyKept {
            let kept = Set(modland.kept())
            let songs = source.songs(from: Array(kept)).filter(kept.contains).shuffled()
            for info in songs.filter({ !heard.contains($0) }) + songs.filter(heard.contains) {
                try Task.checkCancellation()
                if let pick = try? measure(info, await modland.file(for: info)) { return pick }
            }
            throw SongError(reason: "None of these songs are downloaded.")
        }
        let songs = source.songs(from: try await modland.songs())
        var problem: any Error = SongError(reason: "There are no such songs.")
        for info in songs.filter({ !heard.contains($0) }).shuffled().prefix(8) {
            try Task.checkCancellation()
            do {
                if let pick = try measure(info, await modland.file(for: info)) { return pick }
            } catch let error as URLError where error.code != .cancelled {
                problem = error
                break
            } catch {
                problem = error
            }
        }
        let saved = modland.saved(of: songs).shuffled()
        for info in saved.filter({ !heard.contains($0) }) + saved.filter(heard.contains) {
            try Task.checkCancellation()
            if let pick = try? measure(info, await modland.file(for: info)) { return pick }
        }
        throw problem
    }

    nonisolated static func load(_ song: OnlineSong) async throws -> Pick {
        guard let pick = try measure(song, await Modland.standard.file(for: song)) else { throw SongError(reason: "This song is too short.") }
        return pick
    }

    /// Nil if it is only a jingle or cannot be played.
    nonisolated static func measure(_ info: OnlineSong, _ file: URL) throws -> Pick? {
        let editor = try SongEditor(data: Data(contentsOf: file))
        let song = try editor.song()
        let (seconds, picture) = song.picture()
        return seconds < shortest ? nil : Pick(info: info, editor: editor, song: song, seconds: seconds, marks: picture.marks, picture: picture)
    }
}
