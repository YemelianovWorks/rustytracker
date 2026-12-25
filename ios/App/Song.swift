import Foundation
import RustyTrackerBridge

struct SongError: LocalizedError {
    let reason: String
    var errorDescription: String? { reason }
}

/// One loaded song and its playback position, owned by the Rust engine.
///
/// `render` belongs to the audio thread and everything else may be called from
/// any thread, which is what the engine's C interface allows.
final class Song: @unchecked Sendable {
    enum State { case playing, ended, failed }

    struct Position: Equatable {
        var order = 0
        var row = 0
        var state = State.playing
    }

    let title: String
    let format: String
    let channels: Int
    let orders: Int

    private let handle: OpaquePointer

    init(data: Data) throws {
        var error = [CChar](repeating: 0, count: 256)
        let handle = data.withUnsafeBytes { bytes in
            rt_song_open(bytes.bindMemory(to: UInt8.self).baseAddress, bytes.count, &error, error.count)
        }
        guard let handle else {
            throw SongError(reason: error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
        self.handle = handle
        let info = rt_song_info(handle)
        title = String(cString: rt_song_title(handle)).trimmingCharacters(in: .whitespaces)
        format = info.is_mod != 0 ? "MOD" : "XM"
        channels = Int(info.channels)
        orders = Int(info.orders)
    }

    deinit { rt_song_free(handle) }

    var position: Position {
        let position = rt_song_position(handle)
        let state: State = switch position.state {
        case RtSongStatePlaying: .playing
        case RtSongStateEnded: .ended
        default: .failed
        }
        return Position(order: Int(position.order), row: Int(position.row), state: state)
    }

    /// The pattern played at `order` as text, one string per row.
    func patternRows(atOrder order: Int) -> [String] {
        guard let order = UInt16(exactly: order) else { return [] }
        var text = [CChar](repeating: 0, count: channels * Int(RT_CELL_COLUMNS) + 1)
        return (0..<rt_song_order_rows(handle, order)).map { row in
            _ = rt_song_row_text(handle, order, row, &text, text.count)
            return text.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        }
    }

    func render(sampleRate: UInt32, left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        rt_song_render(handle, sampleRate, left, right, frames)
    }
}
