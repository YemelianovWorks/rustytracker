import Foundation

/// Unsaved changes, kept on disk so they survive iOS closing the app. The
/// folder holds one XM file, named after the song.
struct Draft {
    let folder: URL

    static let standard = Draft(folder: .applicationSupportDirectory.appending(path: "Draft"))

    var file: URL? {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return files?.first { $0.pathExtension == "xm" }
    }

    func write(_ xm: Data, name: String) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try xm.write(to: folder.appending(path: name).appendingPathExtension("xm"), options: .atomic)
    }

    func remove() { try? FileManager.default.removeItem(at: folder) }
}
