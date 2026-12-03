import Foundation

/// Remote fallback: talks to Home Assistant's websocket API and drives Music Assistant
/// through the `music_assistant` integration services + `media_player` entities.
@MainActor
final class HABackend: MusicBackend {
    let baseURL: URL
    private let token: String
    private let ws: Transport
    private var nextId = 0
    private var pending: [Int: CheckedContinuation<Any?, Error>] = [:]
    private var authWaiter: CheckedContinuation<Void, Error>?

    private var configEntryId = ""
    private var entityIds: Set<String> = []
    private var favoriteButtons: [String: String] = [:]  // media_player entity -> button entity
    private var states: [String: JSONDict] = [:]
    private(set) var players: [Player] = []
    private(set) var queueRevision = 0
    private(set) var serverDetails: [String: String] = [:]

    var onUpdate: (() -> Void)?
    var onDisconnect: ((Error?) -> Void)?
    var label: String { L("Remote · %@", baseURL.host() ?? "Home Assistant") }
    let capabilities = BackendCapabilities(favoriteAnyItem: false, crossfade: false)

    init(baseURL: URL, token: String, transport: Transport? = nil) {
        self.baseURL = baseURL
        self.token = token
        self.ws = transport ?? WebSocket()
        ws.onMessage = { [weak self] in self?.handle($0) }
        ws.onClose = { [weak self] error in
            guard let self else { return }
            self.failAll(error ?? BackendError(L("Connection closed")))
            self.onDisconnect?(error)
        }
    }

    // MARK: Connection

    func connect() async throws {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.scheme = comps.scheme == "http" ? "ws" : "wss"
        comps.path = "/api/websocket"
        ws.open(comps.url!)

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            authWaiter = c
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(10))
                self?.authWaiter?.resume(throwing: BackendError(L("No response from Home Assistant")))
                self?.authWaiter = nil
            }
        }

        let entries = try await request(["type": "config_entries/get", "domain": "music_assistant"]) as? [JSONDict] ?? []
        guard let entry = entries.first(where: { $0.str("state") == "loaded" }) ?? entries.first,
              let entryId = entry.str("entry_id")
        else { throw BackendError(L("Music Assistant integration not found in Home Assistant")) }
        configEntryId = entryId

        let registry = try await request(["type": "config/entity_registry/list"]) as? [JSONDict] ?? []
        let maEntities = registry.filter { $0.str("platform") == "music_assistant" }
        let players = maEntities.filter { $0.str("entity_id")?.hasPrefix("media_player.") == true }
        entityIds = Set(players.compactMap { $0.str("entity_id") })
        for p in players {
            if let button = maEntities.first(where: {
                $0.str("entity_id")?.hasPrefix("button.") == true && $0.str("device_id") == p.str("device_id")
            }) {
                favoriteButtons[p.str("entity_id")!] = button.str("entity_id")
            }
        }

        for s in try await request(["type": "get_states"]) as? [JSONDict] ?? [] {
            if let id = s.str("entity_id"), entityIds.contains(id) { states[id] = s }
        }
        _ = try await request(["type": "subscribe_events", "event_type": "state_changed"])
        rebuildPlayers()
    }

    func disconnect() {
        ws.onClose = nil
        ws.close()
        failAll(BackendError(L("Disconnected")))
    }

    @discardableResult
    private func request(_ message: JSONDict) async throws -> Any? {
        let label = [message.str("type"), message.str("domain"), message.str("service")].compactMap { $0 }.joined(separator: " ")
        let start = ContinuousClock.now
        do {
            let result = try await send(message)
            Diagnostics.shared.call(label, milliseconds: start.milliseconds, ok: true)
            return result
        } catch {
            Diagnostics.shared.call(label, milliseconds: start.milliseconds, ok: false)
            throw error
        }
    }

    private func send(_ message: JSONDict) async throws -> Any? {
        nextId += 1
        let id = nextId
        var msg = message
        msg["id"] = id
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            Task { [weak self] in
                do { try await self?.ws.send(msg) } catch { self?.resolve(id, .failure(error)) }
                try? await Task.sleep(for: .seconds(30))
                self?.resolve(id, .failure(BackendError(L("Home Assistant request timed out"))))
            }
        }
    }

    private func resolve(_ id: Int, _ result: Result<Any?, Error>) {
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func failAll(_ error: Error) {
        for id in Array(pending.keys) { resolve(id, .failure(error)) }
        authWaiter?.resume(throwing: error)
        authWaiter = nil
    }

    private func handle(_ msg: JSONDict) {
        switch msg.str("type") {
        case "auth_required":
            serverDetails = ["Server": "Home Assistant", "Version": msg.str("ha_version") ?? "?"]
            Task { try? await ws.send(["type": "auth", "access_token": token]) }
        case "auth_ok":
            authWaiter?.resume()
            authWaiter = nil
        case "auth_invalid":
            authWaiter?.resume(throwing: BackendError(L("Home Assistant rejected the token")))
            authWaiter = nil
        case "result":
            guard let id = msg.int("id") else { return }
            if msg.bool("success") == true {
                resolve(id, .success(msg["result"]))
            } else {
                resolve(id, .failure(BackendError(msg.dict("error")?.str("message") ?? L("Home Assistant error"))))
            }
        case "event":
            Diagnostics.shared.event()
            guard let data = msg.dict("event")?.dict("data"),
                  let id = data.str("entity_id"), entityIds.contains(id)
            else { return }
            states[id] = data.dict("new_state")
            queueRevision += 1
            rebuildPlayers()
            onUpdate?()
        default:
            break
        }
    }

    // MARK: State mapping

    private func rebuildPlayers() {
        players = states.compactMap { id, s -> Player? in
            let a = s.dict("attributes") ?? [:]
            let state = s.str("state") ?? "unavailable"
            let members = a.strs("group_members")
            return Player(
                id: id,
                name: a.str("friendly_name") ?? id,
                state: PlaybackState(rawValue: state) ?? .idle,
                volume: a.dbl("volume_level").map { Int(($0 * 100).rounded()) },
                groupVolume: nil,
                groupMembers: members,
                canGroupWith: Array(entityIds.subtracting([id])),
                syncedTo: members.count > 1 && members.first != id ? members.first : nil,
                available: state != "unavailable"
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func nowPlaying(for playerId: String) -> NowPlaying? {
        guard let a = states[playerId]?.dict("attributes"), let title = a.str("media_title") else { return nil }
        let updated = a.str("media_position_updated_at").flatMap { try? Date($0, strategy: .iso8601) }
        return NowPlaying(
            title: title,
            artist: a.str("media_artist"),
            album: a.str("media_album_name"),
            imageURL: a.str("entity_picture").flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL },
            duration: a.dbl("media_duration"),
            elapsed: a.dbl("media_position") ?? 0,
            elapsedAt: updated ?? .now,
            uri: a.str("media_content_id"),
            favorite: nil
        )
    }

    func upcoming(for playerId: String) -> NowPlaying? { nil }

    func queueState(for playerId: String) -> QueueState? {
        guard let a = states[playerId]?.dict("attributes") else { return nil }
        return QueueState(
            queueId: a.str("active_queue") ?? playerId,
            shuffle: a.bool("shuffle") ?? false,
            repeatMode: a.str("repeat") ?? "off",
            crossfade: false,
            currentIndex: nil
        )
    }

    // MARK: Commands

    @discardableResult
    private func callService(
        _ domain: String, _ service: String, entity: String? = nil, data: JSONDict = [:], response: Bool = false
    ) async throws -> JSONDict? {
        var msg: JSONDict = ["type": "call_service", "domain": domain, "service": service, "service_data": data]
        if let entity { msg["target"] = ["entity_id": entity] }
        if response { msg["return_response"] = true }
        let result = try await request(msg) as? JSONDict
        return result?.dict("response")
    }

    func command(_ cmd: PlayerCommand, player: String) async throws {
        switch cmd {
        case .playPause: try await callService("media_player", "media_play_pause", entity: player)
        case .next: try await callService("media_player", "media_next_track", entity: player)
        case .previous: try await callService("media_player", "media_previous_track", entity: player)
        case .seek(let pos): try await callService("media_player", "media_seek", entity: player, data: ["seek_position": pos])
        case .volume(let v), .groupVolume(let v):
            try await callService("media_player", "volume_set", entity: player, data: ["volume_level": Double(v) / 100])
        case .shuffle(let on): try await callService("media_player", "shuffle_set", entity: player, data: ["shuffle": on])
        case .repeatMode(let m): try await callService("media_player", "repeat_set", entity: player, data: ["repeat": m])
        case .crossfade: throw BackendError(L("Crossfade needs the direct connection"))
        }
    }

    private func mediaItem(_ d: JSONDict) -> MediaItem? {
        guard let uri = d.str("uri"), let name = d.str("name") else { return nil }
        let artists = d.arr("artists").compactMap { $0.str("name") }
        return MediaItem(
            uri: uri, name: name, subtitle: artists.isEmpty ? nil : artists.joined(separator: ", "),
            imageURL: d.str("image").flatMap(URL.init(string:)),
            kind: MediaKind(rawValue: d.str("media_type") ?? "") ?? .unknown,
            itemId: uri, provider: "", favorite: d.bool("favorite") ?? false
        )
    }

    func library(_ section: LibrarySection) async throws -> [MediaItem] {
        var data: JSONDict = ["config_entry_id": configEntryId, "limit": 500]
        switch section {
        case .liked: data["media_type"] = "track"; data["favorite"] = true; data["order_by"] = "timestamp_added_desc"
        case .playlists: data["media_type"] = "playlist"
        case .radio: data["media_type"] = "radio"
        }
        let r = try await callService("music_assistant", "get_library", data: data, response: true)
        return (r?.arr("items") ?? []).compactMap(mediaItem)
    }

    func children(of item: MediaItem) async throws -> [MediaItem] {
        guard let player = players.first?.id else { return [] }
        let r = try await request([
            "type": "media_player/browse_media", "entity_id": player,
            "media_content_id": item.uri, "media_content_type": item.kind.rawValue,
        ]) as? JSONDict
        return (r?.arr("children") ?? []).compactMap { c in
            guard let uri = c.str("media_content_id"), let title = c.str("title") else { return nil }
            return MediaItem(
                uri: uri, name: title, subtitle: nil,
                imageURL: c.str("thumbnail").flatMap { URL(string: $0, relativeTo: baseURL)?.absoluteURL },
                kind: .track, itemId: uri, provider: "", favorite: false
            )
        }
    }

    func search(_ query: String) async throws -> [MediaItem] {
        let r = try await callService("music_assistant", "search", data: [
            "config_entry_id": configEntryId, "name": query,
            "media_type": ["track", "playlist", "radio", "album", "artist"], "limit": 15,
        ], response: true) ?? [:]
        return ["tracks", "radio", "playlists", "albums", "artists"].flatMap { r.arr($0) }.compactMap(mediaItem)
    }

    func play(_ item: MediaItem, on player: String, mode: EnqueueMode) async throws {
        try await callService("music_assistant", "play_media", entity: player,
                              data: ["media_id": item.uri, "enqueue": mode.rawValue])
    }

    func setFavorite(_ item: MediaItem, _ favorite: Bool) async throws {
        throw BackendError(L("Liking tracks from lists needs the home (direct) connection"))
    }

    func favoriteCurrent(player: String) async throws {
        guard let button = favoriteButtons[player] else { throw BackendError(L("No favorite button for this player")) }
        try await callService("button", "press", entity: button)
    }

    func queueItems(player: String) async throws -> [QueueEntry] {
        let r = try await callService("music_assistant", "get_queue", entity: player, response: true)
        guard let q = r?.dict(player) else { return [] }
        return ["current_item", "next_item"].enumerated().compactMap { i, key in
            guard let item = q.dict(key) else { return nil }
            return QueueEntry(
                id: item.str("queue_item_id") ?? key, index: i, name: item.str("name") ?? "?",
                duration: item.dbl("duration"), imageURL: item.str("image").flatMap(URL.init(string:))
            )
        }
    }

    func playQueueIndex(_ index: Int, player: String) async throws {
        throw BackendError(L("Jumping in the queue needs the home (direct) connection"))
    }

    func group(_ child: String, into target: String) async throws {
        try await callService("media_player", "join", entity: target, data: ["group_members": [child]])
    }

    func ungroup(_ player: String) async throws {
        try await callService("media_player", "unjoin", entity: player)
    }
}
