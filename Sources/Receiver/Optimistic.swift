import Foundation

/// Values the UI shows immediately after a click, before the server confirms them.
///
/// Each entry is dropped as soon as the server reports the same value, or after `lifetime`
/// if it never does (the command failed or was ignored), so the UI falls back to reality.
struct Optimistic {
    struct Entry<V: Equatable>: Equatable {
        var value: V
        var expires: Date
    }

    static let lifetime: TimeInterval = 4

    var playState: [String: Entry<PlaybackState>] = [:]
    var volume: [String: Entry<Int>] = [:]
    var groupVolume: [String: Entry<Int>] = [:]
    var shuffle: [String: Entry<Bool>] = [:]
    var repeatMode: [String: Entry<String>] = [:]
    var crossfade: [String: Entry<Bool>] = [:]
    /// Heart state of the track currently playing on a player.
    var favorite: [String: Entry<Bool>] = [:]
    /// Track shown right after "play" or "next", until the server reports what's playing.
    var track: [String: Entry<PredictedTrack>] = [:]
    /// Position shown right after a seek, until the server reports a matching position.
    var seek: [String: Entry<SeekTarget>] = [:]

    struct PredictedTrack: Equatable {
        var nowPlaying: NowPlaying
        /// Title playing when the prediction was made; any other title means the switch happened.
        var previousTitle: String?
    }

    struct SeekTarget: Equatable {
        var position: Double
        var at: Date
    }

    /// Switching tracks can take a moment (buffering), so track predictions live longer.
    static let trackLifetime: TimeInterval = 8

    var isEmpty: Bool {
        playState.isEmpty && volume.isEmpty && groupVolume.isEmpty && shuffle.isEmpty
            && repeatMode.isEmpty && crossfade.isEmpty && favorite.isEmpty && track.isEmpty && seek.isEmpty
    }

    /// Records the predicted outcome of `cmd` on `player`.
    mutating func predict(_ cmd: PlayerCommand, on player: Player, queue: QueueState?, now: Date = .now) {
        let expires = now.addingTimeInterval(Self.lifetime)
        switch cmd {
        case .playPause:
            let current = playState[player.id]?.value ?? player.state
            playState[player.id] = Entry(value: current == .playing ? .paused : .playing, expires: expires)
        case .volume(let v): volume[player.id] = Entry(value: v, expires: expires)
        case .groupVolume(let v): groupVolume[player.id] = Entry(value: v, expires: expires)
        case .shuffle(let on): shuffle[player.id] = Entry(value: on, expires: expires)
        case .repeatMode(let m): repeatMode[player.id] = Entry(value: m, expires: expires)
        case .crossfade(let on): crossfade[player.id] = Entry(value: on, expires: expires)
        case .next, .previous, .seek: break  // need queue/position context: see predictTrack/predictSeek
        }
    }

    mutating func predictFavorite(_ value: Bool, on playerId: String, now: Date = .now) {
        favorite[playerId] = Entry(value: value, expires: now.addingTimeInterval(Self.lifetime))
    }

    /// Shows `nowPlaying` immediately (and as playing), e.g. after choosing a song or "next".
    mutating func predictTrack(_ nowPlaying: NowPlaying, on player: Player, replacing previousTitle: String?, now: Date = .now) {
        track[player.id] = Entry(value: PredictedTrack(nowPlaying: nowPlaying, previousTitle: previousTitle),
                                 expires: now.addingTimeInterval(Self.trackLifetime))
        seek[player.id] = nil
        playState[player.id] = Entry(value: .playing, expires: now.addingTimeInterval(Self.trackLifetime))
    }

    mutating func predictSeek(_ position: Double, on playerId: String, now: Date = .now) {
        seek[playerId] = Entry(value: SeekTarget(position: position, at: now), expires: now.addingTimeInterval(Self.lifetime))
    }

    /// Forgets the prediction for `cmd`, e.g. because the command failed.
    mutating func discard(_ cmd: PlayerCommand, on playerId: String) {
        switch cmd {
        case .playPause: playState[playerId] = nil
        case .volume: volume[playerId] = nil
        case .groupVolume: groupVolume[playerId] = nil
        case .shuffle: shuffle[playerId] = nil
        case .repeatMode: repeatMode[playerId] = nil
        case .crossfade: crossfade[playerId] = nil
        case .next, .previous, .seek: break
        }
    }

    /// Drops predictions that the server confirmed or that expired.
    mutating func reconcile(
        players: [Player], queue: (String) -> QueueState?, nowPlaying: (String) -> NowPlaying?, now: Date = .now
    ) {
        let byId = Dictionary(players.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        func settle<V>(_ dict: inout [String: Entry<V>], _ actual: (String) -> V?) {
            dict = dict.filter { id, entry in entry.expires > now && actual(id) != entry.value }
        }
        settle(&playState) { byId[$0]?.state }
        settle(&volume) { byId[$0]?.volume }
        settle(&groupVolume) { byId[$0]?.groupVolume }
        settle(&shuffle) { queue($0)?.shuffle }
        settle(&repeatMode) { queue($0)?.repeatMode }
        settle(&crossfade) { queue($0)?.crossfade }
        settle(&favorite) { nowPlaying($0)?.favorite }
        track = track.filter { id, entry in
            guard entry.expires > now else { return false }
            // Keep the prediction until the server reports a different track than before the click
            // (e.g. a playlist's first song) or the predicted one itself.
            guard let actual = nowPlaying(id) else { return true }
            let predicted = entry.value.nowPlaying
            let switched = actual.title != entry.value.previousTitle
            let matches = actual.title == predicted.title || (actual.uri != nil && actual.uri == predicted.uri)
            return !(switched || matches)
        }
        seek = seek.filter { id, entry in
            guard entry.expires > now, let actual = nowPlaying(id) else { return false }
            // Confirmed once the server reports a position near where we expect to be by now.
            let expected = entry.value.position + now.timeIntervalSince(entry.value.at)
            return abs(actual.position(playing: true, now: now) - expected) > 2.5
        }
    }

    func apply(to players: [Player]) -> [Player] {
        guard !isEmpty else { return players }
        return players.map { p in
            var p = p
            if let v = playState[p.id]?.value { p.state = v }
            if let v = volume[p.id]?.value { p.volume = v }
            if let v = groupVolume[p.id]?.value { p.groupVolume = v }
            return p
        }
    }

    func apply(to queue: QueueState?, player: String) -> QueueState? {
        guard var q = queue else { return nil }
        if let v = shuffle[player]?.value { q.shuffle = v }
        if let v = repeatMode[player]?.value { q.repeatMode = v }
        if let v = crossfade[player]?.value { q.crossfade = v }
        return q
    }

    func apply(to nowPlaying: NowPlaying?, player: String) -> NowPlaying? {
        guard var np = track[player]?.value.nowPlaying ?? nowPlaying else { return nil }
        if let v = favorite[player]?.value { np.favorite = v }
        if let target = seek[player]?.value {
            np.elapsed = target.position
            np.elapsedAt = target.at
        }
        return np
    }

    /// Earliest expiry, so the store can refresh when a prediction lapses.
    var nextExpiry: Date? {
        let all: [Date] = playState.values.map(\.expires) + volume.values.map(\.expires)
            + groupVolume.values.map(\.expires) + shuffle.values.map(\.expires)
            + repeatMode.values.map(\.expires) + crossfade.values.map(\.expires) + favorite.values.map(\.expires)
            + track.values.map(\.expires) + seek.values.map(\.expires)
        return all.min()
    }
}
