import Foundation

/// Unsaved changes, kept on disk so they survive iOS closing the app. The
/// folder holds one file, named after the song.
struct Draft {
    let folder: URL

    static let standard = Draft(folder: .applicationSupportDirectory.appending(path: "Draft"))

    private var files: [URL] {
        (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    }

    /// Drafts used to be XM files.
    var file: URL? { files.first { $0.pathExtension == "draft" } ?? files.first { $0.pathExtension == "xm" } }

    func write(_ data: Data, name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name).appendingPathExtension("draft")
        try data.write(to: url, options: .atomic)
        for old in files where old.lastPathComponent != url.lastPathComponent { try? FileManager.default.removeItem(at: old) }
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}
