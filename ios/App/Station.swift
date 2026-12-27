import Foundation

/// A kind of music the radio plays. Modland has no genres, so most stations go
/// by the names of songs.
enum Station: String, CaseIterable, Identifiable, Sendable {
    case everything = "Everything"
    case chiptune = "Chiptune"
    case keygen = "Keygens and intros"
    case techno = "Techno and acid"
    case trance = "Trance and goa"
    case house = "House and dance"
    case jungle = "Jungle and hardcore"
    case jazz = "Jazz and funk"
    case rock = "Rock and metal"
    case calm = "Calm"
    case game = "Game music"
    case christmas = "Christmas"
    case amiga = "Amiga MOD"
    case fastTracker = "FastTracker XM"
    case screamTracker = "Scream Tracker S3M"
    case impulseTracker = "Impulse Tracker IT"

    var id: Self { self }

    /// Chiptunes use tiny samples, so their files are small.
    private static let chiptuneSize = 30_000

    var symbol: String {
        switch self {
        case .everything: "shuffle"
        case .chiptune: "cpu"
        case .keygen: "key"
        case .techno: "bolt"
        case .trance: "sparkles"
        case .house: "figure.dance"
        case .jungle: "leaf"
        case .jazz: "music.quarternote.3"
        case .rock: "guitars"
        case .calm: "moon.stars"
        case .game: "gamecontroller"
        case .christmas: "snowflake"
        case .amiga: "desktopcomputer"
        case .fastTracker: "pc"
        case .screamTracker: "waveform"
        case .impulseTracker: "pianokeys"
        }
    }

    /// Its name on the dial of the tuner, where there is little room.
    var label: String {
        switch self {
        case .everything: "All"
        case .chiptune: "Chiptune"
        case .keygen: "Keygens"
        case .techno: "Techno"
        case .trance: "Trance"
        case .house: "House"
        case .jungle: "Jungle"
        case .jazz: "Jazz"
        case .rock: "Rock"
        case .calm: "Calm"
        case .game: "Games"
        case .christmas: "Christmas"
        case .amiga: "MOD"
        case .fastTracker: "XM"
        case .screamTracker: "S3M"
        case .impulseTracker: "IT"
        }
    }

    /// What the names of its songs have in them, as a regular expression.
    private var words: String? {
        switch self {
        case .everything, .chiptune, .amiga, .fastTracker, .screamTracker, .impulseTracker: nil
        case .keygen: "keygen|crack|\\bkg\\b|intro(?!duc|spec|vert)"
        case .techno: "te(ch|k)no(?!lo)|\\bacid|\\brave(?!n)"
        case .trance: "(?<!en)trance|\\bgoa\\b"
        case .house: "\\bhouse|\\bdance|disco(?!n|v|r)"
        case .jungle: "jungle|drum.{0,3}n.{0,3}bass|\\bdnb\\b|break ?beat|hardcore|gabber"
        case .jazz: "jazz|funk|blues"
        case .rock: "\\brock|metal"
        case .calm: "ambient|piano|ballad|dream"
        case .game: "in-?game|\\bgame|title"
        case .christmas: "christmas|x-?mas|jingle ?bell"
        }
    }

    /// The songs of `songs` it plays.
    func songs(from songs: [OnlineSong]) -> [OnlineSong] {
        switch self {
        case .everything: return songs
        case .chiptune: return songs.filter { $0.size < Self.chiptuneSize }
        case .amiga: return songs.filter { $0.path.hasPrefix("Protracker/") }
        case .fastTracker: return songs.filter { $0.path.hasPrefix("Fasttracker 2/") }
        case .screamTracker: return songs.filter { $0.path.hasPrefix("Screamtracker 3/") }
        case .impulseTracker: return songs.filter { $0.path.hasPrefix("Impulsetracker/") }
        default:
            guard let words, let pattern = try? NSRegularExpression(pattern: words, options: .caseInsensitive) else { return [] }
            return songs.filter {
                let title = $0.title
                return pattern.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)) != nil
            }
        }
    }
}
