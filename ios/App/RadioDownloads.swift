import Foundation
import Observation

/// Downloads songs of a station ahead of time, for listening without a connection.
@MainActor
@Observable
final class RadioDownloads {
    struct Progress: Equatable {
        let station: Station
        let wanted: Int
        var done = 0
    }

    /// What there is of a station.
    struct Amount: Equatable, Sendable {
        var available = 0
        /// The usual size of a song.
        var size = 0
        var kept = 0
        var keptSize = 0
    }

    static let choices = [50, 100, 250, 500]
    /// Modland is run by volunteers, so not too many at once.
    private static let atOnce = 4
    private static let mostFailures = 12

    private(set) var progress: Progress?
    private(set) var problem: String?
    @ObservationIgnored private let modland: Modland
    @ObservationIgnored private var task: Task<Void, Never>?

    init(modland: Modland = .standard) { self.modland = modland }

    func amount(of station: Station) async throws -> Amount {
        try await Task.detached { [modland] in
            let kept = station.songs(from: modland.kept())
            var amount = Amount(kept: kept.count, keptSize: kept.reduce(0) { $0 + $1.size })
            let songs = station.songs(from: try await modland.songs())
            amount.available = songs.count
            amount.size = songs.isEmpty ? 0 : songs.reduce(0) { $0 + $1.size } / songs.count
            return amount
        }.value
    }

    /// Adds `count` random songs to those kept.
    func start(_ station: Station, count: Int) {
        guard task == nil else { return }
        problem = nil
        progress = Progress(station: station, wanted: count)
        task = Task {
            do {
                try await download(station, count)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { problem = "The download stopped: \(error.localizedDescription) What came before is kept." }
            }
            progress = nil
            task = nil
        }
    }

    /// Keeps what was downloaded so far.
    func cancel() { task?.cancel() }

    func remove(_ station: Station) {
        do {
            try modland.removeKept(station.songs(from: modland.kept()))
        } catch {
            problem = error.localizedDescription
        }
    }

    private func download(_ station: Station, _ count: Int) async throws {
        let modland = modland
        let candidates = try await Task.detached {
            let kept = Set(modland.kept().map(\.path))
            return station.songs(from: try await modland.songs()).filter { !kept.contains($0.path) }.shuffled()
        }.value
        try await withThrowingTaskGroup(of: Result<Bool, any Error>.self) { group in
            var (left, running, failures) = (candidates[...], 0, 0)
            while true {
                try Task.checkCancellation()
                // Never more than are still wanted.
                while running < min(Self.atOnce, count - (progress?.done ?? 0)), let song = left.popFirst() {
                    running += 1
                    group.addTask { await Self.keep(song, in: modland) }
                }
                guard running > 0, let result = try await group.next() else { return }
                running -= 1
                switch result {
                case .success(let isKept):
                    failures = 0
                    if isKept { progress?.done += 1 }
                case .failure(let error):
                    failures += 1
                    if failures == Self.mostFailures { throw error }
                }
            }
        }
    }

    /// False if the radio would not play the song.
    private nonisolated static func keep(_ song: OnlineSong, in modland: Modland) async -> Result<Bool, any Error> {
        do {
            let file = try await modland.file(for: song)
            guard let pick = try? Radio.measure(song, file) else {
                try? FileManager.default.removeItem(at: file)
                return .success(false)
            }
            try modland.keep(pick.info)
            return .success(true)
        } catch {
            return .failure(error)
        }
    }
}
