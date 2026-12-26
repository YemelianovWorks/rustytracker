import Foundation
import Observation

/// What the radio picks its songs from.
enum RadioSource: Hashable, Sendable {
    case station(Station)
    case artist(String)
    case search(String)
    case favorites([OnlineSong])

    var name: String {
        switch self {
        case .station(let station): station.rawValue
        case .artist(let name): name
        case .search(let text): "“\(text)”"
        case .favorites: "Favorites"
        }
    }

    var symbol: String {
        switch self {
        case .station(let station): station.symbol
        case .artist: "person"
        case .search: "magnifyingglass"
        case .favorites: "heart.fill"
        }
    }

    func songs(from songs: [OnlineSong]) -> [OnlineSong] {
        switch self {
        case .station(let station): station.songs(from: songs)
        case .artist(let name): songs.filter { $0.author == name }
        case .search(let text): Modland.search(songs, for: text, limit: .max)
        case .favorites(let favorites): favorites
        }
    }
}

/// Songs the user wants to find again.
@MainActor
@Observable
final class Favorites {
    private static let key = "favoriteSongs"

    /// The newest first.
    private(set) var songs: [OnlineSong] {
        didSet { store.set(songs.map(\.path), forKey: Self.key) }
    }
    @ObservationIgnored private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        songs = (store.stringArray(forKey: Self.key) ?? []).map { OnlineSong(path: $0, size: 0) }
    }

    func contains(_ song: OnlineSong) -> Bool { songs.contains(song) }

    func toggle(_ song: OnlineSong) {
        if contains(song) { songs.removeAll { $0 == song } } else { songs.insert(song, at: 0) }
    }
}
