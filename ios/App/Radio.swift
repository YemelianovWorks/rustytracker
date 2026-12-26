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

        var name: String { (info.title as NSString).deletingPathExtension }
    }

    /// Finds the next song for a station, which must not be one of the given.
    typealias Finder = @Sendable (Station, Set<OnlineSong>) async throws -> Pick

    private(set) var station: Station?
    private(set) var pick: Pick?
    /// Between songs, or before the first one.
    private(set) var isChanging = false
    /// How much of the song was heard, in seconds.
    private(set) var played = 0.0

    @ObservationIgnored private let player: Player
    @ObservationIgnored private let find: Finder
    @ObservationIgnored private let nowPlaying: NowPlaying?
    @ObservationIgnored private var following: Task<Pick, any Error>?
    @ObservationIgnored private var changing: Task<Void, Never>?
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var heard: Set<OnlineSong> = []
    /// The player's settings and song when the radio last had a say.
    @ObservationIgnored private var repeats = Song.Repeat.off
    @ObservationIgnored private var opened = 0
    @ObservationIgnored private var wasPlaying = false

    /// Some songs only play for this long, others never end.
    nonisolated static let shortest = 20.0
    private static let longest = 600.0

    init(player: Player, nowPlaying: NowPlaying? = nil, find: @escaping Finder = Radio.find) {
        self.player = player
        self.nowPlaying = nowPlaying
        self.find = find
        nowPlaying?.handle = { [weak self] in await self?.handle($0) }
    }

    /// Turns the radio on. The first song replaces the one that is open.
    func start(_ station: Station) {
        turnOff()
        player.pause()
        self.station = station
        repeats = player.repeats
        opened = player.opened
        player.repeats = .off
        player.onEnd = { [weak self] in self?.next() }
        next()
        watching = Task { [weak self] in
            // Also while the app is in the background, where no view does it.
            while !Task.isCancelled {
                let start = ContinuousClock.now
                try? await Task.sleep(for: .milliseconds(500))
                self?.watch(since: start)
            }
        }
    }

    /// Leaves the song open.
    func turnOff() {
        guard station != nil else { return }
        for task in [changing, watching] { task?.cancel() }
        following?.cancel()
        (changing, watching, following) = (nil, nil, nil)
        station = nil
        pick = nil
        isChanging = false
        player.onEnd = nil
        player.repeats = repeats
        nowPlaying?.clear()
    }

    /// Goes to another song. This one plays on until that is there.
    func next() {
        guard let station, !isChanging else { return }
        isChanging = true
        let following = following ?? search(station)
        self.following = nil
        changing = Task { [weak self] in
            let result = await following.result
            guard let self, !Task.isCancelled else { return }
            isChanging = false
            // The user may have opened or changed a song meanwhile.
            guard player.opened == opened, pick == nil || !player.hasUnsavedChanges else { return turnOff() }
            switch result {
            case .success(let pick): play(pick, on: station)
            case .failure(let error):
                turnOff()
                player.pause()
                player.errorMessage = "The radio stopped: \(error.localizedDescription)"
            }
        }
    }

    func handle(_ action: RadioAction) async {
        guard station != nil else {
            // Left over from before the app was closed.
            nowPlaying?.clear()
            return
        }
        switch action {
        case .playOrPause:
            if player.isPlaying { player.pause() } else { player.play() }
            show()
        case .next:
            next()
            await changing?.value
        }
    }

    /// Puts the widget back if the system took it away, which it does after hours.
    func returned() { if pick != nil { show() } }

    private func search(_ station: Station) -> Task<Pick, any Error> {
        let (find, heard) = (find, heard)
        return Task.detached { try await find(station, heard) }
    }

    private func play(_ pick: Pick, on station: Station) {
        heard.insert(pick.info)
        self.pick = pick
        played = 0
        player.play(pick.editor, pick.song, named: pick.name)
        opened = player.opened
        // Downloaded early, because the system may stop a silent app in the background.
        following = search(station)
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
        if player.isPlaying != wasPlaying { show() }
        if played > min(pick.seconds, Self.longest) + 2 { next() }
    }

    private func show() {
        guard let station, let pick else { return }
        wasPlaying = player.isPlaying
        nowPlaying?.show(.init(station: station.rawValue, title: pick.name, artist: pick.info.artist, isPlaying: wasPlaying,
                               played: played, seconds: min(pick.seconds, Self.longest)))
    }

    // MARK: Finding songs

    /// The setting to play only songs kept for offline.
    nonisolated static let onlyKeptKey = "radioPlaysOnlyKept"

    nonisolated static func find(_ station: Station, except heard: Set<OnlineSong>) async throws -> Pick {
        try await find(station, except: heard, in: .standard, onlyKept: UserDefaults.standard.bool(forKey: onlyKeptKey))
    }

    /// A random song that can be played. Without a connection, one that was
    /// downloaded before.
    nonisolated static func find(_ station: Station, except heard: Set<OnlineSong>, in modland: Modland, onlyKept: Bool = false) async throws -> Pick {
        if onlyKept {
            let kept = station.songs(from: modland.kept()).shuffled()
            for info in kept.filter({ !heard.contains($0) }) + kept.filter(heard.contains) {
                try Task.checkCancellation()
                if let pick = try? measure(info, await modland.file(for: info)) { return pick }
            }
            throw SongError(reason: "No songs of this station are downloaded.")
        }
        let songs = station.songs(from: try await modland.songs())
        var problem: any Error = SongError(reason: "There are no songs for this station.")
        for _ in 0..<8 {
            guard let info = songs.randomElement() else { break }
            try Task.checkCancellation()
            if heard.contains(info) { continue }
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

    /// Nil if it is only a jingle or cannot be played.
    nonisolated static func measure(_ info: OnlineSong, _ file: URL) throws -> Pick? {
        let editor = try SongEditor(data: Data(contentsOf: file))
        let song = try editor.song()
        let seconds = song.seconds
        return seconds < shortest ? nil : Pick(info: info, editor: editor, song: song, seconds: seconds)
    }
}
