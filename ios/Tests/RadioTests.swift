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
            Self.info("Protracker/A/razor keygen 3.mod"), Self.info("Protracker/A/drum'n'bass.mod"),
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
        XCTAssertEqual(titles(.amiga).count, 6)
        for station in Station.allCases where station != .everything { XCTAssertLessThan(titles(station).count, songs.count) }
    }

    @MainActor
    func testPlaysOneSongAfterAnother() async throws {
        let player = Player()
        player.repeats = .song
        let asked = Asked()
        let radio = Radio(player: player) { station, heard in
            XCTAssertEqual(station, .calm)
            return try Self.pick("song \(await asked.add(heard))")
        }
        radio.start(.calm)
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
        let heard = await asked.heard.map(\.count)
        XCTAssertEqual(heard.prefix(3), [0, 1, 2])

        radio.turnOff()
        XCTAssertNil(radio.station)
        XCTAssertEqual(player.repeats, .song)
        XCTAssertEqual(player.fileName, "song 3")
        player.stop()
    }

    @MainActor
    func testChangingOrOpeningASongTurnsItOff() async throws {
        let player = Player()
        let radio = Radio(player: player) { _, _ in try Self.pick("song") }
        radio.start(.everything)
        try await wait { radio.pick != nil }
        player.enter(note: 49)
        try await wait { radio.station == nil }
        XCTAssertTrue(player.hasUnsavedChanges)

        radio.start(.everything)
        try await wait { radio.pick != nil }
        XCTAssertFalse(player.hasUnsavedChanges)
        player.startNewSong()
        try await wait { radio.station == nil }
        XCTAssertEqual(player.fileName, "New song")
        XCTAssertNil(player.errorMessage)
    }

    @MainActor
    func testSongsThatNeverEndAreCut() async throws {
        let player = Player()
        let asked = Asked()
        let radio = Radio(player: player) { _, heard in try Self.pick("song \(await asked.add(heard))", seconds: -1.5) }
        radio.start(.everything)
        try await wait { radio.pick?.name == "song 2" }
        radio.turnOff()
        player.stop()
    }

    @MainActor
    func testSaysWhyItStopped() async throws {
        let player = Player()
        let radio = Radio(player: player) { _, _ in throw SongError(reason: "No connection.") }
        radio.start(.everything)
        try await wait { radio.station == nil }
        XCTAssertEqual(player.errorMessage, "The radio stopped: No connection.")
        XCTAssertFalse(player.isPlaying)
    }

    @MainActor
    func testObeysTheWidget() async throws {
        let player = Player()
        let asked = Asked()
        let radio = Radio(player: player) { _, heard in try Self.pick("song \(await asked.add(heard))") }
        await radio.handle(.playOrPause)
        XCTAssertFalse(player.isPlaying)
        radio.start(.everything)
        try await wait { radio.pick != nil }
        await radio.handle(.playOrPause)
        XCTAssertFalse(player.isPlaying)
        await radio.handle(.playOrPause)
        XCTAssertTrue(player.isPlaying)
        await radio.handle(.next)
        XCTAssertEqual(radio.pick?.name, "song 2")
        radio.turnOff()
        player.stop()
    }

    func testFindsDownloadedSongsAndSkipsBadOnes() async throws {
        let modland = Modland(folder: .temporaryDirectory.appending(path: "radio-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: modland.folder) }
        let paths = ["Fasttracker 2/A/broken.xm", "Fasttracker 2/A/jingle.xm", "Fasttracker 2/B/søng.xm"]
        try Data(paths.map { "100\t\($0)" }.joined(separator: "\n").utf8).writeCreating(modland.folder.appending(path: "songs.txt"))
        try Data("broken".utf8).writeCreating(modland.folder.appending(path: paths[0]))
        let editor = SongEditor()
        try editor.xm().writeCreating(modland.folder.appending(path: paths[1]))
        for order in 0..<3 { XCTAssertTrue(editor.repeatPattern(at: order)) }
        try editor.xm().writeCreating(modland.folder.appending(path: paths[2]))
        let songs = try await modland.songs()
        XCTAssertEqual(modland.saved(of: songs).count, 3)
        for heard in [[], Set(songs)] {
            let pick = try await Radio.find(.everything, except: heard, in: modland)
            XCTAssertEqual(pick.name, "søng")
            XCTAssertGreaterThan(pick.seconds, Radio.shortest)
        }
        do {
            _ = try await Radio.find(.amiga, except: [], in: modland)
            XCTFail("there is none")
        } catch {
            XCTAssertEqual(error.localizedDescription, "There are no songs for this station.")
        }
    }

    @MainActor
    func testKeepsAStationForOffline() async throws {
        let root = URL.temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let editor = SongEditor()
        let jingle = try editor.xm()
        for order in 0..<3 { XCTAssertTrue(editor.repeatPattern(at: order)) }
        let long = try editor.xm()
        let connection = Connection()
        let modland = Modland(folder: root.appending(path: "cache"), keptFolder: root.appending(path: "kept")) { url in
            try await connection.use()
            return url.lastPathComponent.hasPrefix("jingle") ? jingle : long
        }
        let paths = (0..<20).map { "Fasttracker 2/Å & B/calm piano \($0).xm" } + (0..<5).map { "Fasttracker 2/C/jingle piano \($0).xm" }
            + ["Fasttracker 2/C/loud.xm"]
        try Data(paths.map { "100\t\($0)" }.joined(separator: "\n").utf8).writeCreating(root.appending(path: "cache/songs.txt"))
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
            let pick = try await Radio.find(.calm, except: Set(kept), in: modland, onlyKept: onlyKept)
            XCTAssertTrue(pick.name.hasPrefix("calm"))
        }
        downloads.start(.calm, count: 5)
        try await wait { downloads.progress == nil }
        XCTAssertEqual(modland.kept().count, 8)

        downloads.remove(.calm)
        XCTAssertNil(downloads.problem)
        XCTAssertEqual(modland.kept(), [])
        do {
            _ = try await Radio.find(.calm, except: [], in: modland, onlyKept: true)
            XCTFail("nothing is left")
        } catch {
            XCTAssertEqual(error.localizedDescription, "No songs of this station are downloaded.")
        }
    }

    @MainActor
    func testADownloadCanBeStoppedAndFails() async throws {
        let root = URL.temporaryDirectory.appending(path: "offline-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let list = (0..<40).map { "100\tProtracker/A/song \($0).mod" }.joined(separator: "\n")
        try Data(list.utf8).writeCreating(root.appending(path: "songs.txt"))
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
            let pick = try await Radio.find(station, except: [])
            print("RADIO \(station.rawValue): \(station.songs(from: songs).count) songs, \(pick.info.path), \(Int(pick.seconds)) s, found in \(ContinuousClock.now - started)")
        }
    }

    @MainActor
    private func wait(until done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<400 {
            if done() { return }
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
