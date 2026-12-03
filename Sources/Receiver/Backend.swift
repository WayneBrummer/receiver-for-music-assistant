import Foundation

/// A source of Music Assistant state/control. Implemented directly against the MA
/// websocket API (LAN) and via Home Assistant's music_assistant integration (remote).
@MainActor
protocol MusicBackend: AnyObject {
    var label: String { get }
    var capabilities: BackendCapabilities { get }
    var onUpdate: (() -> Void)? { get set }
    var onDisconnect: ((Error?) -> Void)? { get set }

    var players: [Player] { get }
    /// Server facts for the Stats tab (version, schema, …), learned while connecting.
    var serverDetails: [String: String] { get }
    /// Bumped whenever queue contents may have changed, so queue views know to reload.
    var queueRevision: Int { get }
    func nowPlaying(for playerId: String) -> NowPlaying?
    func queueState(for playerId: String) -> QueueState?
    /// The queue's next track, if known, so "next" can update the display before the server does.
    func upcoming(for playerId: String) -> NowPlaying?

    func connect() async throws
    func disconnect()

    func command(_ cmd: PlayerCommand, player: String) async throws
    func library(_ section: LibrarySection) async throws -> [MediaItem]
    func children(of item: MediaItem) async throws -> [MediaItem]
    func search(_ query: String) async throws -> [MediaItem]
    func play(_ item: MediaItem, on player: String, mode: EnqueueMode) async throws
    func setFavorite(_ item: MediaItem, _ favorite: Bool) async throws
    func favoriteCurrent(player: String) async throws
    func queueItems(player: String) async throws -> [QueueEntry]
    func playQueueIndex(_ index: Int, player: String) async throws
    func group(_ child: String, into target: String) async throws
    func ungroup(_ player: String) async throws
}

struct BackendError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

// MARK: - Loose JSON helpers

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String? {
        if let s = self[key] as? String { return s }
        if let n = self[key] as? NSNumber { return n.stringValue }
        return nil
    }
    func dbl(_ key: String) -> Double? { (self[key] as? NSNumber)?.doubleValue }
    func int(_ key: String) -> Int? { (self[key] as? NSNumber)?.intValue }
    func bool(_ key: String) -> Bool? { (self[key] as? NSNumber)?.boolValue }
    func dict(_ key: String) -> JSONDict? { self[key] as? JSONDict }
    func arr(_ key: String) -> [JSONDict] { self[key] as? [JSONDict] ?? [] }
    func strs(_ key: String) -> [String] { self[key] as? [String] ?? [] }
}
