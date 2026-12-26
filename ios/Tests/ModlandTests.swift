import XCTest

final class ModlandTests: XCTestCase {
    private static let list = """
    129430\tProtracker/Jester/elysium.mod\r
    28841\tFasttracker 2/Radix/unreal superhero.xm\r
    10\tFasttracker 2/Radix/readme.txt\r
    20\tScreamtracker 3/Skaven/ice frontier.s3m\r
    25\tImpulsetracker/Skaven/catch that goblin.it\r
    30\tProtracker/../../escape.mod\r
    x\tProtracker/Jester/no size.mod\r
    40\tFasttracker 2/Björn/coop-Tip/50% #1?.xm\r

    """

    func testKeepsSongsTheAppOpens() {
        let songs = Modland.parse(Data(Self.list.utf8))
        XCTAssertEqual(songs.map(\.title), ["elysium.mod", "unreal superhero.xm", "ice frontier.s3m", "catch that goblin.it", "50% #1?.xm"])
        XCTAssertEqual(songs[0].size, 129_430)
        XCTAssertEqual(songs[4].artist, "Björn, coop-Tip")
        XCTAssertEqual(songs[1].url.absoluteString, "https://ftp.modland.com/pub/modules/Fasttracker%202/Radix/unreal%20superhero.xm")
        XCTAssertTrue(songs[4].url.absoluteString.hasSuffix("50%25%20%231%3F.xm"), songs[4].url.absoluteString)
    }

    func testFindsEveryWordInAnyCase() {
        let songs = Modland.parse(Data(Self.list.utf8))
        XCTAssertEqual(Modland.search(songs, for: "HERO radix").map(\.title), ["unreal superhero.xm"])
        XCTAssertEqual(Modland.search(songs, for: "bjorn").count, 1)
        XCTAssertEqual(Modland.search(songs, for: "radix elysium"), [])
        XCTAssertEqual(Modland.search(songs, for: " "), [])
        XCTAssertEqual(Modland.search(songs, for: "r", limit: 2).count, 2)
    }

    func testUnpacksTheList() throws {
        // Made with Python's zipfile: one deflated file, "hello " 20 times.
        let zip = Data(base64Encoded: "UEsDBBQAAAAIAAAAIQAv+vhICwAAAHgAAAAFAAAAYS50eHTLSM3JyVfIoDsJAFBLAQIUAxQAAAAIAAAAIQAv+vhICwAAAHgAAAAFAAAAAAAAAAAAAACAAQAAAABhLnR4dFBLBQYAAAAAAQABADMAAAAuAAAAAAA=")!
        XCTAssertEqual(String(decoding: try Modland.unzipFirstFile(zip), as: UTF8.self), String(repeating: "hello ", count: 20))
        for length in [0, 10, zip.count - 1] { XCTAssertThrowsError(try Modland.unzipFirstFile(zip.prefix(length))) }
    }

    func testUsesTheSavedListAndDownloads() async throws {
        let modland = Modland(folder: .temporaryDirectory.appending(path: "modland-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: modland.folder) }
        try FileManager.default.createDirectory(at: modland.folder.appending(path: "Protracker/Jester"), withIntermediateDirectories: true)
        try Data(Self.list.utf8).write(to: modland.folder.appending(path: "songs-it.txt"))
        let songs = try await modland.songs()
        XCTAssertEqual(songs.count, 5)
        try Data("song".utf8).write(to: modland.folder.appending(path: songs[0].path))
        let file = try await modland.file(for: songs[0])
        XCTAssertEqual(try Data(contentsOf: file), Data("song".utf8))
    }

    /// Uses the network, so it only runs when RUSTYTRACKER_ONLINE is set.
    func testModlandStillWorks() async throws {
        try XCTSkipUnless(getenv("RUSTYTRACKER_ONLINE") != nil, "needs the network")
        let modland = Modland(folder: .temporaryDirectory.appending(path: "modland-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: modland.folder) }
        let songs = try await modland.songs()
        XCTAssertGreaterThan(songs.count, 100_000)
        let started = ContinuousClock.now
        XCTAssertFalse(Modland.search(songs, for: "zzzz lizardking").count > 0)
        print("searched \(songs.count) songs in \(ContinuousClock.now - started)")
        let paths = Set(songs.map(\.path))
        for song in Modland.classics {
            XCTAssertTrue(paths.contains(song.path), song.path)
            _ = try SongEditor(data: Data(contentsOf: await modland.file(for: song)))
        }
    }
}
