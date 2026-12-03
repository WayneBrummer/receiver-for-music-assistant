import Foundation
import SwiftUI

typealias JSONDict = [String: Any]

enum PlaybackState: String {
    case playing, paused, idle
}

struct Player: Identifiable, Equatable {
    let id: String
    var name: String
    var state: PlaybackState
    var volume: Int?
    var groupVolume: Int?
    var groupMembers: [String]
    var canGroupWith: [String]
    var syncedTo: String?
    var available: Bool

    var isGroupLeader: Bool { groupMembers.count > 1 }
    /// The volume the UI controls: group volume when this player leads a group.
    var volumeLevel: Int? { isGroupLeader ? (groupVolume ?? volume) : volume }
}

/// The player the UI controls: the saved choice if it's online, else one that's playing,
/// else the first online player. Offline players are never picked.
func choosePlayer(_ players: [Player], preferred: String?) -> Player? {
    let online = players.filter(\.available)
    return online.first { $0.id == preferred }
        ?? online.first { $0.state == .playing }
        ?? online.first
}

struct NowPlaying: Equatable {
    var title: String
    var artist: String?
    var album: String?
    var imageURL: URL?
    var duration: Double?
    var elapsed: Double
    var elapsedAt: Date
    var uri: String?
    var favorite: Bool?

    /// Elapsed time extrapolated to `now` while playing.
    func position(playing: Bool, now: Date = .now) -> Double {
        guard playing else { return elapsed }
        let pos = elapsed + now.timeIntervalSince(elapsedAt)
        if let duration, duration > 0 { return min(pos, duration) }
        return pos
    }
}

struct QueueState: Equatable {
    var queueId: String
    var shuffle: Bool
    var repeatMode: String  // off | one | all
    var crossfade: Bool
    var currentIndex: Int?
}

enum MediaKind: String {
    case track, playlist, radio, album, artist, unknown
}

struct MediaItem: Identifiable, Hashable {
    var id: String { uri }
    let uri: String
    let name: String
    let subtitle: String?
    let imageURL: URL?
    let kind: MediaKind
    let itemId: String
    let provider: String
    var favorite: Bool

    var isContainer: Bool { kind == .playlist || kind == .album || kind == .artist }
}

struct QueueEntry: Identifiable, Hashable {
    let id: String
    let index: Int
    let name: String
    let duration: Double?
    let imageURL: URL?
}

enum PlayerCommand {
    case playPause, next, previous
    case seek(Double)
    case volume(Int)
    case groupVolume(Int)
    case shuffle(Bool)
    case repeatMode(String)
    case crossfade(Bool)
}

enum LibrarySection: String, CaseIterable, Identifiable {
    case liked = "Liked"
    case playlists = "Playlists"
    case radio = "Radio"
    var id: String { rawValue }
}

enum EnqueueMode: String {
    case play, next, add, replace
}

struct BackendCapabilities {
    /// Can heart arbitrary items (not only the one currently playing).
    var favoriteAnyItem: Bool
    var crossfade: Bool
}

func formatTime(_ seconds: Double?) -> String {
    guard let seconds, seconds.isFinite, seconds >= 0 else { return "--:--" }
    let s = Int(seconds)
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}


/// `@State` resolves to a SwiftUI macro whose plugin only ships with Xcode; aliasing the
/// property wrapper keeps the project buildable with just the Command Line Tools.
typealias ViewState = SwiftUI.State
