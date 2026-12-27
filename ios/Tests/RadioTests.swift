import XCTest

final class RadioTests: XCTestCase {
    override class func setUp() { setenv(Sound.mutedKey, "1", 1) }

    private static func info(_ path: String, _ size: Int = 100_000) -> OnlineSong { OnlineSong(path: path, size: size) }

    /// A new song, which takes about 7.7 seconds to play.
    private static func pick(_ name: String, seconds: Double = 8) throws -> Radio.Pick {
        let editor = SongEditor()
        return Radio.Pick(info: info("Protracker/Someone/\(name).mod"), editor: editor, song: try editor.song(), seconds: seconds)
    }

    func testStationsChooseByNameSizeAndFormat() {
        let songs = [
            Self.info("Protracker/A/techno-beat.mod"), Self.info("Protracker/A/entrance.mod"), Self.info("Fasttracker 2/A/Goa Trance.xm"),
            Self.info("Protracker/Trance/ballad.mod"), Self.info("Protracker/A/tiny.mod", 9_000), Self.info("Fasttracker 2/A/the raven.xm"),
            Self.info("Protracker/A/razor keygen 3.mod"), Self.info("Protracker/A/drum'n'bass.mod"), Self.info("Screamtracker 3/A/ice.s3m"),
            Self.info("Impulsetracker/A/fire.it"),
        ]
        func titles(_ station: Station) -> [String] { station.songs(from: songs).map(\.title) }
        XCTAssertEqual(titles(.everything).count, songs.count)
        XCTAssertEqual(titles(.techno), ["techno-beat.mod"])
        XCTAssertEqual(titles(.trance), ["Goa Trance.xm"], "goes by the title only")
        XCTAssertEqual(titles(.calm), ["ballad.mod"])
        XCTAssertEqual(titles(.chiptune), ["tiny.mod"])
        XCTAssertEqual(titles(.keygen), ["razor keygen 3.mod"])
        XCTAssertEqual(titles(.jungle), ["drum'n'bass.mod"])
        XCTAssertEqual(titles(.fastTracker), ["Goa Trance.xm", "the raven.xm"])
        XCTAssertEqual(titles(.screamTracker), ["ice.s3m"])
        XCTAssertEqual(titles(.impulseTracker), ["fire.it"])
        XCTAssertEqual(titles(.amiga).count, 6)
        for station in Station.allCases where station != .everything { XCTAssertLessThan(titles(station).count, songs.count) }
    }

    @MainActor
    func testPlaysOneSongAfterAnother() async throws {
        let player = Player()
        player.repeats = .song
        let asked = Asked()
        let radio = Radio(player: player) { station, heard in
            XCTAssertEqual(station, .station(.calm))
            return try Self.pick("song \(await asked.add(heard))")
        } load: { try Self.pick(($0.title as NSString).deletingPathExtension) }
        radio.start(.station(.calm))
        XCTAssertTrue(radio.isChanging)
        try await wait { radio.pick != nil }
        XCTAssertEqual(radio.pick?.name, "song 1")
        XCTAssertEqual(player.fileName, "song 1")
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(player.repeats, .off)

        radio.next()
        try await wait { radio.pick?.name == "song 2" }
        // The song ends by itself.
        player.pause()
        player.moveCursor(row: 60)
        player.play()
        try await wait { radio.pick?.name == "song 3" }
        XCTAssertTrue(player.isPlaying)
        // Three more are found ahead, none of them twice.
        try await wait { await asked.heard.count == 6 }
        let heard = await asked.heard.map(\.count)
        XCTAssertEqual(heard, [0, 1, 2, 3, 4, 5])

        radio.previous()
        try await wait { radio.pick?.name == "song 2" }
        radio.previous()
        try await wait { radio.pick?.name == "song 1" }
        XCTAssertFalse(radio.canGoBack)
        radio.previous()
        XCTAssertFalse(radio.isChanging)
        for name in ["song 2", "song 3", "song 4"] {
            radio.next()
            try await wait { radio.pick?.name == name }
        }
        XCTAssertTrue(player.isPlaying)

        radio.turnOff()
        XCTAssertNil(radio.source)
        XCTAssertEqual(player.repeats, .song)
        XCTAssertEqual(player.fileName, "song 4")
        player.stop()
    }

    @MainActor
    func testWindsThroughASong() async throws {
        let player = Player()
        let radio = Radio(player: player) { _, _ in
            let editor = SongEditor(), song = try editor.song()
            let (seconds, marks) = song.timeline()
            XCTAssertEqual(seconds, song.seconds)
            return Radio.Pick(info: Self.info("Protracker/Someone/long.mod"), editor: editor, song: song, seconds: seconds, marks: marks)
        }
        radio.start(.station(.calm))
        try await wait { radio.pick != nil }
        player.pause()
        radio.seek(to: 3.05)
        // Rows of 0.12 seconds.
        XCTAssertEqual(player.cursor.row, 25)
        XCTAssertEqual(radio.progress.played, 3, accuracy: 0.001)
        XCTAssertFalse(player.isPlaying, "a paused song stays paused")
        player.play()
        radio.seek(to: 1)
        XCTAssertTrue(player.isPlaying)
        XCTAssertEqual(radio.progress.played, 0.96, accuracy: 0.001)
        radio.seek(to: -5)
        XCTAssertLessThan(player.cursor.row, 3)
        XCTAssertNotNil(radio.source, "winding is not a change")
        radio.turnOff()
        player.pause()
    }

    @MainActor
    func testChangingOrOpeningASongTurnsItOff() async throws {
        let player = Player()
        let radio = Radio(player: player) { _, _ in try Self.pick("song") }
        radio.start(.station(.everything))
        try await wait { radio.pick != nil }
        player.enter(note: 49)
        try await wait { radio.source == nil }
        XCTAssertTrue(player.hasUnsavedChanges)

        radio.start(.station(.everything))
        try await wait { radio.pick != nil }
        XCTAssertFalse(player.hasUnsavedChanges)
        player.startNewSong()
        try await wait { radio.source == nil }
        XCTAssertEqual(player.fileName, "New song")
        XCTAssertNil(player.errorMessage)
    }

    @MainActor
    func testSongsThatNeverEndAreCut() async throws {
        let player = Player()
        let asked = Asked()
        let radio = Radio(player: player) { _, heard in try Self.pick("song \(await asked.add(heard))", seconds: 0.5 - Radio.songFade) }
        radio.start(.station(.everything))
        try await wait { radio.pick?.name == "song 2" }
        radio.turnOff()
        player.stop()
    }

    @MainActor
    func testSaysWhyItStopped() async throws {
        let player = Player()
        let radio = Radio(player: player) { _, _ in throw SongError(reason: "No connection.") }
        radio.start(.station(.everything))
        try await wait { radio.source == nil }
        XCTAssertEqual(player.errorMessage, "The radio stopped: No connection.")
        XCTAssertFalse(player.isPlaying)
    }

    @MainActor
    func testObeysTheWidget() async throws {
        let player = Player()
        let asked = Asked()
        let radio = Radio(player: player) { _, heard in try Self.pick("song \(await asked.add(heard))") }
            load: { try Self.pick(($0.title as NSString).deletingPathExtension) }
        await radio.handle(.playOrPause)
        XCTAssertFalse(player.isPlaying)
        radio.start(.station(.everything))
        try await wait { radio.pick != nil }
        await radio.handle(.playOrPause)
        XCTAssertFalse(player.isPlaying)
        await radio.handle(.playOrPause)
        XCTAssertTrue(player.isPlaying)
        await radio.handle(.play)
        XCTAssertTrue(player.isPlaying)
        await radio.handle(.pause)
        await radio.handle(.pause)
        XCTAssertFalse(player.isPlaying)
        await radio.handle(.next)
        XCTAssertEqual(radio.pick?.name, "song 2")
        await radio.handle(.previous)
        XCTAssertEqual(radio.pick?.name, "song 1")
        radio.turnOff()
        player.stop()
    }

    func testSourcesChooseTheirSongs() {
        let songs = [
            Self.info("Protracker/Jester/elysium.mod"), Self.info("Fasttracker 2/Jester/coop-Tip/elysium 2.xm"),
            Self.info("Protracker/Someone/jester.mod"), Self.info("Protracker/_unknown/elysium.mod"),
        ]
        XCTAssertEqual(songs.map(\.author), ["Jester", "Jester", "Someone", nil])
        XCTAssertEqual(RadioSource.artist("Jester").songs(from: songs), Array(songs[..<2]))
        XCTAssertEqual(RadioSource.search("jester").songs(from: songs).count, 3)
        XCTAssertEqual(RadioSource.favorites([songs[3]]).songs(from: songs), [songs[3]])
        XCTAssertEqual(Self.info("a/b/c.mod", 1), Self.info("a/b/c.mod", 2))
    }

    @MainActor
    func testFavoritesAreRemembered() throws {
        let name = "favorites-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let favorites = Favorites(store: store)
        favorites.toggle(Self.info("a/b/one.mod"))
        favorites.toggle(Self.info("a/b/two.mod"))
        XCTAssertEqual(Favorites(store: store).songs.map(\.title), ["two.mod", "one.mod"])
        favorites.toggle(Self.info("a/b/two.mod"))
        XCTAssertFalse(favorites.contains(Self.info("a/b/two.mod")))
        XCTAssertEqual(Favorites(store: store).songs.map(\.title), ["one.mod"])
    }

    /// The part from second 2 to 3 repeats until second 20.
    @MainActor
    func testWindsPastPartsThatRepeat() {
        let marks = [0, 1, 2, 3, 20, 21].map { Song.Mark(seconds: $0, order: 0, row: Int($0)) }
        XCTAssertEqual(Radio.landing(at: 2.5, from: 0, in: marks)?.seconds, 2)
        XCTAssertEqual(Radio.landing(at: 10, from: 5, in: marks)?.seconds, 20)
        XCTAssertEqual(Radio.landing(at: 10, from: 21, in: marks)?.seconds, 3)
        XCTAssertEqual(Radio.landing(at: 1.5, from: 5, in: marks)?.seconds, 1)
        XCTAssertNil(Radio.landing(at: 30, from: 25, in: marks), "nothing new follows")
    }

    @MainActor
    func testFadesOutAndSleeps() async throws {
        XCTAssertEqual(Radio.volume(left: 100, fade: 30), 1)
        XCTAssertEqual(Radio.volume(left: 15, fade: 30), 0.25)
        XCTAssertEqual(Radio.volume(left: -1, fade: 30), 0)

        let player = Player()
        // It starts over after half a second, and then has 6 seconds to fade.
        let radio = Radio(player: player) { _, _ in try Self.pick("song", seconds: 0.5) }
        radio.start(.station(.everything))
        try await wait { radio.pick != nil }
        XCTAssertEqual(player.loudness, 1)
        try await wait { player.loudness < 0.8 }
        XCTAssertGreaterThan(player.loudness, 0.2)

        radio.sleep(after: 15)
        let time = try XCTUnwrap(radio.sleepsAt)
        radio.start(.station(.calm))
        XCTAssertEqual(radio.sleepsAt, time, "another station keeps the user awake")
        try await wait { radio.pick != nil }
        radio.sleep(after: nil)
        XCTAssertNil(radio.sleepsAt)
        XCTAssertTrue(player.isPlaying)
        radio.sleep(after: 0)
        try await wait { !player.isPlaying }
        XCTAssertNil(radio.sleepsAt)
        XCTAssertNotNil(radio.source)
        radio.turnOff()
        XCTAssertEqual(player.loudness, 1)
    }

    @MainActor
    func testKeepsThePictureUntilTheNextSong() async throws {
        let picture = SongPicture(channels: 1, marks: [.init(seconds: 0, order: 0, row: 0)], cells: [1, 200, 100, 50, 50, 1, 0, 0])
        let radio = Radio(player: Player()) { _, _ in
            var pick = try Self.pick("song")
            pick.picture = picture
            return pick
        }
        radio.start(.station(.everything))
        XCTAssertNil(radio.picture)
        try await wait { radio.pick != nil }
        radio.start(.station(.calm))
        XCTAssertNil(radio.pick)
        XCTAssertNotNil(radio.picture, "the disc is gone while another song is looked for")
        try await wait { radio.pick != nil }
        radio.turnOff()
        XCTAssertNil(radio.picture)
    }

    func testTunerFindsEveryStation() {
        for station in Station.allCases {
            XCTAssertEqual(Tuner.station(at: Tuner.place(of: station)), station)
            XCTAssertLessThanOrEqual(station.label.count, 9, "too long for the dial")
        }
        XCTAssertEqual(Tuner.station(at: -1), Station.allCases.first)
        XCTAssertEqual(Tuner.station(at: 2), Station.allCases.last)
    }

    func testFindsDownloadedSongsAndSkipsBadOnes() async throws {
        let modland = Modland(folder: .temporaryDirectory.appending(path: "radio-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: modland.folder) }
        let paths = ["Fasttracker 2/A/broken.xm", "Fasttracker 2/A/jingle.xm", "Fasttracker 2/B/søng.xm"]
        try Data(paths.map { "100\t\($0)" }.joined(separator: "\n").utf8).writeCreating(modland.folder.appending(path: "songs-it.txt"))
        try Data("broken".utf8).writeCreating(modland.folder.appending(path: paths[0]))
        let editor = SongEditor()
        try editor.xm().data.writeCreating(modland.folder.appending(path: paths[1]))
        for order in 0..<3 { XCTAssertTrue(editor.repeatPattern(at: order)) }
        try editor.xm().data.writeCreating(modland.folder.appending(path: paths[2]))
        let songs = try await modland.songs()
        XCTAssertEqual(modland.saved(of: songs).count, 3)
        for heard in [[], Set(songs)] {
            let pick = try await Radio.find(.station(.everything), except: heard, in: modland)
            XCTAssertEqual(pick.name, "søng")
            XCTAssertGreaterThan(pick.seconds, Radio.shortest)
        }
        do {
            _ = try await Radio.find(.station(.amiga), except: [], in: modland)
            XCTFail("there is none")
        } catch {
            XCTAssertEqual(error.localizedDescription, "There are no such songs.")
        }
    }

    @MainActor
    func testKeepsAStationForOffline() async throws {
        let root = URL.temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = SongEditor()
        let jingle = try editor.xm().data
        for order in 0..<3 { XCTAssertTrue(editor.repeatPattern(at: order)) }
        let long = try editor.xm().data
        let connection = Connection()
        let modland = Modland(folder: root.appending(path: "cache"), keptFolder: root.appending(path: "kept")) { url in
            try await connection.use()
            return url.lastPathComponent.hasPrefix("jingle") ? jingle : long
        }
        let paths = (0..<20).map { "Fasttracker 2/Å & B/calm piano \($0).xm" } + (0..<5).map { "Fasttracker 2/C/jingle piano \($0).xm" }
            + ["Fasttracker 2/C/loud.xm"]
        try Data(paths.map { "100\t\($0)" }.joined(separator: "\n").utf8).writeCreating(root.appending(path: "cache/songs-it.txt"))
        let downloads = RadioDownloads(modland: modland)
        downloads.start(.calm, count: 8)
        XCTAssertEqual(downloads.progress, .init(station: .calm, wanted: 8))
        try await wait { downloads.progress == nil }
        XCTAssertNil(downloads.problem)
        let kept = modland.kept()
        XCTAssertEqual(kept.count, 8)
        XCTAssertTrue(kept.allSatisfy { $0.title.hasPrefix("calm") && paths.map(\.precomposedStringWithCanonicalMapping).contains($0.path.precomposedStringWithCanonicalMapping) }, "\(kept)")
        let amount = try await downloads.amount(of: .calm)
        XCTAssertEqual(amount, .init(available: 25, size: 100, kept: 8, keptSize: 8 * long.count))

        // Without a connection, and after the system emptied the cache.
        await connection.cut()
        try FileManager.default.removeItem(at: modland.folder)
        for onlyKept in [true, false] {
            let pick = try await Radio.find(.station(.calm), except: Set(kept), in: modland, onlyKept: onlyKept)
            XCTAssertTrue(pick.name.hasPrefix("calm"))
        }
        downloads.start(.calm, count: 5)
        try await wait { downloads.progress == nil }
        XCTAssertEqual(modland.kept().count, 8)

        downloads.remove(.calm)
        XCTAssertNil(downloads.problem)
        XCTAssertEqual(modland.kept(), [])
        do {
            _ = try await Radio.find(.station(.calm), except: [], in: modland, onlyKept: true)
            XCTFail("nothing is left")
        } catch {
            XCTAssertEqual(error.localizedDescription, "None of these songs are downloaded.")
        }
    }

    @MainActor
    func testADownloadCanBeStoppedAndFails() async throws {
        let root = URL.temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let list = (0..<40).map { "100\tProtracker/A/song \($0).mod" }.joined(separator: "\n")
        try Data(list.utf8).writeCreating(root.appending(path: "songs-it.txt"))
        let connection = Connection()
        let downloads = RadioDownloads(modland: Modland(folder: root) { _ in
            try await connection.use()
            try await Task.sleep(for: .seconds(60))
            return Data()
        })
        downloads.start(.amiga, count: 10)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertNotNil(downloads.progress)
        downloads.cancel()
        try await wait { downloads.progress == nil }
        XCTAssertNil(downloads.problem)

        await connection.cut()
        downloads.start(.amiga, count: 10)
        try await wait { downloads.progress == nil }
        XCTAssertTrue(downloads.problem?.hasPrefix("The download stopped:") == true)
    }

    /// Uses the network, so it only runs when RUSTYTRACKER_ONLINE is set.
    func testEveryStationFindsASong() async throws {
        try XCTSkipUnless(getenv("RUSTYTRACKER_ONLINE") != nil, "needs the network")
        let songs = try await Modland.standard.songs()
        for station in Station.allCases {
            let started = ContinuousClock.now
            let pick = try await Radio.find(.station(station), except: [])
            print("RADIO \(station.rawValue): \(station.songs(from: songs).count) songs, \(pick.info.path), \(Int(pick.seconds)) s, found in \(ContinuousClock.now - started)")
        }
    }

    @MainActor
    private func wait(until done: () async -> Bool, line: UInt = #line) async throws {
        for _ in 0..<400 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTFail("waited too long", line: line)
    }
}

private actor Asked {
    var heard: [Set<OnlineSong>] = []

    func add(_ songs: Set<OnlineSong>) -> Int {
        heard.append(songs)
        return heard.count
    }
}

private actor Connection {
    private var isCut = false

    func cut() { isCut = true }
    func use() throws { if isCut { throw URLError(.notConnectedToInternet) } }
}

private extension Data {
    func writeCreating(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try write(to: url)
    }
}
