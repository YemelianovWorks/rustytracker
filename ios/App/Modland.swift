import Foundation

/// A song in the Modland archive.
struct OnlineSong: Hashable, Identifiable, Sendable {
    /// Below `pub/modules`, such as "Protracker/Jester/elysium.mod".
    let path: String
    let size: Int

    var id: String { path }
    /// The size may be that in the list or of the file.
    static func == (first: Self, second: Self) -> Bool { first.path == second.path }
    func hash(into hasher: inout Hasher) { hasher.combine(path) }
    var title: String { (path as NSString).lastPathComponent }
    /// Everything between the format and the file: artists and collections.
    var artist: String { path.split(separator: "/").dropFirst().dropLast().joined(separator: ", ") }
    /// The artist alone, or nil if nobody knows.
    var author: String? {
        let parts = path.split(separator: "/")
        return parts.count > 2 && !parts[1].hasPrefix("_") ? String(parts[1]) : nil
    }
    var url: URL { Modland.base.appending(path: "pub/modules/\(path)") }
}

/// Modland, a public archive of tracker music. It publishes a list of all its
/// files, so searching happens on the device.
struct Modland: Sendable {
    static let base = URL(string: "https://ftp.modland.com/")!

    /// Famous songs, shown before anything is searched for.
    static let classics = [
        "Protracker/Jester/elysium.mod", "Protracker/Jester/stardust memories.mod",
        "Fasttracker 2/Radix/unreal superhero.xm", "Fasttracker 2/Jugi/dope.xm",
        "Fasttracker 2/Elwood/deadlock.xm", "Protracker/Purple Motion/sundance.mod",
        "Protracker/Romeo Knight/boesendorfer p.s.s.mod", "Protracker/Firefox/coop-Tip/the final hyperbase.mod",
        "Protracker/Lizardking/trans atlantic.mod", "Protracker/Lizardking/elimination.mod",
        "Protracker/Dr. Awesome/12th warrior.mod", "Protracker/Allister Brimble/toy story.mod",
        "Fasttracker 2/Dubmood/elimination keygen 1.xm",
    ].map { OnlineSong(path: $0, size: 0) }

    private static let formats = [("Protracker/", ".mod"), ("Fasttracker 2/", ".xm"), ("Screamtracker 3/", ".s3m"),
                                  ("Impulsetracker/", ".it")]
    private static let keptFor: TimeInterval = 30 * 24 * 3600

    /// Where the list and the downloads are kept.
    let folder: URL
    /// Where songs are kept for listening offline. The system may empty the other one.
    let keptFolder: URL
    let fetch: @Sendable (URL) async throws -> Data

    static let standard = Modland(folder: .cachesDirectory.appending(path: "Modland"),
                                  keptFolder: .applicationSupportDirectory.appending(path: "Offline songs"))

    init(folder: URL, keptFolder: URL? = nil, fetch: @escaping @Sendable (URL) async throws -> Data = Modland.download) {
        self.folder = folder
        self.keptFolder = keptFolder ?? folder.appending(path: "kept")
        self.fetch = fetch
    }

    /// Lists of the name used before have no IT songs.
    private var list: URL { folder.appending(path: "songs-it.txt") }

    /// The songs the app can open. Downloads the list once a month, and falls
    /// back on the old one without a connection.
    func songs() async throws -> [OnlineSong] {
        let saved = try? Data(contentsOf: list)
        let age = (try? list.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).map { -$0.timeIntervalSinceNow }
        if let saved, let age, age < Self.keptFor { return Self.parse(saved) }
        do {
            let zip = try await fetch(Self.base.appending(path: "allmods.zip"))
            let songs = Self.parse(try Self.unzipFirstFile(zip))
            guard !songs.isEmpty else { throw SongError(reason: "Modland's song list could not be read.") }
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(songs.map { "\($0.size)\t\($0.path)" }.joined(separator: "\n").utf8).write(to: list, options: .atomic)
            return songs
        } catch {
            if let saved { return Self.parse(saved) }
            let kept = kept()
            guard !kept.isEmpty else { throw error }
            return kept
        }
    }

    /// The song as a file, downloaded unless it was before.
    func file(for song: OnlineSong) async throws -> URL {
        let file = folder.appending(path: song.path)
        for file in [keptFolder.appending(path: song.path), file] where FileManager.default.fileExists(atPath: file.path) { return file }
        let data = try await fetch(song.url)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        return file
    }

    /// Those of `songs` that were downloaded before.
    func saved(of songs: [OnlineSong]) -> [OnlineSong] {
        let files = FileManager.default.enumerator(atPath: folder.path)?.compactMap { $0 as? String } ?? []
        let paths = Set((files + kept().map(\.path)).map(\.precomposedStringWithCanonicalMapping))
        return songs.filter { paths.contains($0.path.precomposedStringWithCanonicalMapping) }
    }

    // MARK: Listening offline

    /// The songs kept for offline, with their real sizes.
    func kept() -> [OnlineSong] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        let root = keptFolder.resolvingSymlinksInPath().pathComponents.count
        let files = FileManager.default.enumerator(at: keptFolder, includingPropertiesForKeys: Array(keys))?.compactMap { $0 as? URL } ?? []
        return files.compactMap { file in
            guard let values = try? file.resourceValues(forKeys: keys), values.isRegularFile == true else { return nil }
            let path = file.resolvingSymlinksInPath().pathComponents.dropFirst(root).joined(separator: "/")
            return OnlineSong(path: path, size: values.fileSize ?? 0)
        }
    }

    /// Moves a downloaded song to where the system leaves it alone.
    func keep(_ song: OnlineSong) throws {
        let file = keptFolder.appending(path: song.path)
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // They can be downloaded again, so they stay out of backups.
        var (folder, values) = (keptFolder, URLResourceValues())
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try FileManager.default.moveItem(at: self.folder.appending(path: song.path), to: file)
    }

    func removeKept(_ songs: [OnlineSong]) throws {
        for song in songs { try FileManager.default.removeItem(at: keptFolder.appending(path: song.path)) }
    }

    /// Gives up after a while, so the radio can go on with songs it has.
    static func download(_ url: URL) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20))
        guard let status = (response as? HTTPURLResponse)?.statusCode, status == 200 else {
            throw SongError(reason: "Modland does not have this file right now.")
        }
        return data
    }

    /// Songs with every word of `text` in their artist or title.
    static func search(_ songs: [OnlineSong], for text: String, limit: Int = 200) -> [OnlineSong] {
        let words = text.split(separator: " ")
        guard !words.isEmpty else { return [] }
        var found: [OnlineSong] = []
        for song in songs where words.allSatisfy({ song.path.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }) {
            found.append(song)
            if found.count == limit || Task.isCancelled { break }
        }
        return found
    }

    /// Reads lines of "size, tab, path", keeping the formats the app opens.
    static func parse(_ list: Data) -> [OnlineSong] {
        list.split(whereSeparator: { $0 == UInt8(ascii: "\n") || $0 == UInt8(ascii: "\r") }).compactMap { line in
            guard let tab = line.firstIndex(of: UInt8(ascii: "\t")),
                  let path = String(bytes: line[line.index(after: tab)...], encoding: .utf8),
                  formats.contains(where: { path.hasPrefix($0.0) && path.hasSuffix($0.1) }),
                  !path.split(separator: "/").contains(".."),
                  let size = Int(String(decoding: line[..<tab], as: UTF8.self))
            else { return nil }
            return OnlineSong(path: path, size: size)
        }
    }

    /// The first file of a ZIP archive, which must be stored or deflated.
    static func unzipFirstFile(_ zip: Data) throws -> Data {
        let bytes = [UInt8](zip)
        func number(_ at: Int, _ count: Int) -> Int? {
            guard at >= 0, at + count <= bytes.count else { return nil }
            return (0..<count).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
        }
        let broken = SongError(reason: "Modland's song list could not be read.")
        // The end record points at the directory, whose first entry points at the file.
        let end = stride(from: bytes.count - 22, through: max(0, bytes.count - 22 - 0xffff), by: -1).first { number($0, 4) == 0x0605_4b50 }
        guard let end, let entry = number(end + 16, 4), number(entry, 4) == 0x0201_4b50,
              let method = number(entry + 10, 2), let packed = number(entry + 20, 4), let header = number(entry + 42, 4),
              number(header, 4) == 0x0403_4b50, let name = number(header + 26, 2), let extra = number(header + 28, 2)
        else { throw broken }
        let start = header + 30 + name + extra
        guard start + packed <= bytes.count else { throw broken }
        let content = Data(bytes[start..<start + packed])
        switch method {
        case 0: return content
        case 8: return try (content as NSData).decompressed(using: .zlib) as Data
        default: throw broken
        }
    }
}
