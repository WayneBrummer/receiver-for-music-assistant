import Foundation

/// Direct connection to the Music Assistant server websocket API (`<base>/ws`).
@MainActor
final class MABackend: MusicBackend {
    let baseURL: URL
    private let token: String
    private let ws: Transport
    private var pending: [String: CheckedContinuation<Any?, Error>] = [:]
    private var partials: [String: [Any]] = [:]
    private var serverInfoWaiter: CheckedContinuation<Void, Error>?
    private var nextId = 0

    private var rawPlayers: [String: JSONDict] = [:]
    private var rawQueues: [String: JSONDict] = [:]
    private(set) var players: [Player] = []
    private(set) var queueRevision = 0
    private(set) var serverDetails: [String: String] = [:]

    var onUpdate: (() -> Void)?
    var onDisconnect: ((Error?) -> Void)?
    var label: String { L("Direct · %@", baseURL.host() ?? baseURL.absoluteString) }
    let capabilities = BackendCapabilities(favoriteAnyItem: true, crossfade: true)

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
        comps.scheme = comps.scheme == "https" ? "wss" : "ws"
        comps.path = comps.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
            ? "/ws" : comps.path + "/ws"
        ws.open(comps.url!)

        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            serverInfoWaiter = c
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(8))
                self?.serverInfoWaiter?.resume(throwing: BackendError(L("No response from Music Assistant")))
                self?.serverInfoWaiter = nil
            }
        }
        _ = try await rpc("auth", ["token": token])

        for p in try await rpc("players/all") as? [JSONDict] ?? [] {
            if let id = p.str("player_id") { rawPlayers[id] = p }
        }
        for q in try await rpc("player_queues/all") as? [JSONDict] ?? [] {
            if let id = q.str("queue_id") { rawQueues[id] = q }
        }
        rebuildPlayers()
    }

    func disconnect() {
        ws.onClose = nil
        ws.close()
        failAll(BackendError(L("Disconnected")))
    }

    @discardableResult
    private func rpc(_ command: String, _ args: JSONDict? = nil) async throws -> Any? {
        let start = ContinuousClock.now
        do {
            let result = try await send(command, args)
            Diagnostics.shared.call(command, milliseconds: start.milliseconds, ok: true)
            return result
        } catch {
            Diagnostics.shared.call(command, milliseconds: start.milliseconds, ok: false)
            throw error
        }
    }

    private func send(_ command: String, _ args: JSONDict?) async throws -> Any? {
        nextId += 1
        let id = String(nextId)
        var msg: JSONDict = ["message_id": id, "command": command]
        if let args { msg["args"] = args }
        return try await withCheckedThrowingContinuation { c in
            pending[id] = c
            Task { [weak self] in
                do { try await self?.ws.send(msg) } catch { self?.resolve(id, .failure(error)) }
                try? await Task.sleep(for: .seconds(30))
                self?.resolve(id, .failure(BackendError("\(command) timed out")))
            }
        }
    }

    private func resolve(_ id: String, _ result: Result<Any?, Error>) {
        guard let c = pending.removeValue(forKey: id) else { return }
        partials[id] = nil
        c.resume(with: result)
    }

    private func failAll(_ error: Error) {
        for id in Array(pending.keys) { resolve(id, .failure(error)) }
        serverInfoWaiter?.resume(throwing: error)
        serverInfoWaiter = nil
    }

    private func handle(_ msg: JSONDict) {
        if let id = msg.str("message_id") {
            if let code = msg.int("error_code") {
                resolve(id, .failure(BackendError(msg.str("details") ?? L("Error %d", code))))
            } else if msg.bool("partial") == true {
                partials[id, default: []] += msg["result"] as? [Any] ?? []
            } else if let chunks = partials[id] {
                resolve(id, .success(chunks + (msg["result"] as? [Any] ?? [])))
            } else {
                resolve(id, .success(msg["result"]))
            }
            return
        }
        if msg["server_id"] != nil {
            serverDetails = [
                "Server": msg.str("name") ?? "Music Assistant",
                "Version": msg.str("server_version") ?? "?",
                "Schema": msg.str("schema_version") ?? "?",
                "Server ID": String((msg.str("server_id") ?? "").prefix(8)),
                "Home Assistant add-on": msg.bool("homeassistant_addon") == true ? "Yes" : "No",
            ]
            serverInfoWaiter?.resume()
            serverInfoWaiter = nil
            return
        }
        guard let event = msg.str("event") else { return }
        Diagnostics.shared.event()
        let objectId = msg.str("object_id")
        switch event {
        case "player_added", "player_updated":
            if let id = objectId, let data = msg.dict("data") { rawPlayers[id] = data }
        case "player_removed":
            if let id = objectId { rawPlayers[id] = nil }
        case "queue_added", "queue_updated":
            if let id = objectId, let data = msg.dict("data") {
                if rawQueues[id]?.int("items") != data.int("items") { queueRevision += 1 }
                rawQueues[id] = data
            }
        case "queue_items_updated":
            if let id = objectId, let data = msg.dict("data") { rawQueues[id] = data }
            queueRevision += 1
        case "queue_time_updated":
            if let id = objectId, let elapsed = msg.dbl("data") {
                rawQueues[id]?["elapsed_time"] = elapsed
                rawQueues[id]?["elapsed_time_last_updated"] = Date().timeIntervalSince1970
            }
        default:
            return
        }
        rebuildPlayers()
        onUpdate?()
    }

    // MARK: State mapping

    private func rebuildPlayers() {
        players = rawPlayers.values
            .filter { $0.bool("enabled") != false && $0.bool("hide_in_ui") != true && $0.bool("hidden") != true }
            .map { p in
                Player(
                    id: p.str("player_id") ?? "",
                    name: p.str("name") ?? p.str("display_name") ?? p.str("player_id") ?? "?",
                    state: PlaybackState(rawValue: p.str("playback_state") ?? p.str("state") ?? "") ?? .idle,
                    volume: p.int("volume_level"),
                    groupVolume: p.int("group_volume"),
                    groupMembers: p.strs("group_members"),
                    canGroupWith: p.strs("can_group_with"),
                    syncedTo: p.str("synced_to"),
                    available: p.bool("available") ?? true
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func activeQueue(for playerId: String) -> JSONDict? {
        let p = rawPlayers[playerId]
        let candidates = [p?.dict("current_media")?.str("source_id"), p?.str("active_source"), playerId]
        for id in candidates.compactMap({ $0 }) {
            if let q = rawQueues[id] { return q }
        }
        return nil
    }

    func nowPlaying(for playerId: String) -> NowPlaying? {
        guard let p = rawPlayers[playerId] else { return nil }
        let queue = activeQueue(for: playerId)
        let qItem = queue?.dict("current_item")
        let media = p.dict("current_media")
        let mediaItem = qItem?.dict("media_item")
        guard let title = media?.str("title") ?? qItem?.str("name") ?? mediaItem?.str("name") else { return nil }

        var elapsed = media?.dbl("elapsed_time") ?? p.dbl("elapsed_time") ?? 0
        var updated = media?.dbl("elapsed_time_last_updated") ?? p.dbl("elapsed_time_last_updated")
        if let queue, queue.dbl("elapsed_time") != nil, qItem != nil {
            elapsed = queue.dbl("elapsed_time") ?? elapsed
            updated = queue.dbl("elapsed_time_last_updated") ?? updated
        }
        return NowPlaying(
            title: title,
            artist: media?.str("artist") ?? artistNames(mediaItem),
            album: media?.str("album") ?? mediaItem?.dict("album")?.str("name"),
            imageURL: media?.str("image_url").flatMap(URL.init(string:)).map(reachable) ?? imageURL(qItem) ?? imageURL(mediaItem),
            duration: media?.dbl("duration") ?? qItem?.dbl("duration"),
            elapsed: elapsed,
            elapsedAt: updated.map { Date(timeIntervalSince1970: $0) } ?? .now,
            uri: mediaItem?.str("uri") ?? media?.str("uri"),
            favorite: mediaItem?.bool("favorite")
        )
    }

    func upcoming(for playerId: String) -> NowPlaying? {
        guard let next = activeQueue(for: playerId)?.dict("next_item") else { return nil }
        let item = next.dict("media_item")
        guard let title = item?.str("name") ?? next.str("name") else { return nil }
        return NowPlaying(
            title: title, artist: artistNames(item), album: item?.dict("album")?.str("name"),
            imageURL: imageURL(next) ?? imageURL(item), duration: next.dbl("duration"),
            elapsed: 0, elapsedAt: .now, uri: item?.str("uri"), favorite: item?.bool("favorite")
        )
    }

    func queueState(for playerId: String) -> QueueState? {
        guard let q = activeQueue(for: playerId), let id = q.str("queue_id") else { return nil }
        return QueueState(
            queueId: id,
            shuffle: q.bool("shuffle_enabled") ?? false,
            repeatMode: q.str("repeat_mode") ?? "off",
            crossfade: q.bool("crossfade_enabled") ?? false,
            currentIndex: q.int("current_index")
        )
    }

    private func artistNames(_ item: JSONDict?) -> String? {
        let names = item?.arr("artists").compactMap { $0.str("name") } ?? []
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    /// MA builds some URLs (e.g. now-playing artwork) from its own LAN address, which isn't
    /// reachable when connected via the public URL. Point MA image-proxy links at `baseURL`.
    func reachable(_ url: URL) -> URL {
        guard url.path.contains("/imageproxy"), url.host() != baseURL.host() || url.port != baseURL.port,
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        let basePath = baseURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        comps.scheme = baseURL.scheme
        comps.host = baseURL.host()
        comps.port = baseURL.port
        if !basePath.isEmpty { comps.path = "/" + basePath + comps.path }
        return comps.url ?? url
    }

    private func imageURL(_ item: JSONDict?) -> URL? {
        guard let item else { return nil }
        let img = item.dict("image") ?? item.dict("metadata")?.arr("images").first
        guard let img, let path = img.str("path") else { return nil }
        if img.bool("remotely_accessible") == true, let url = URL(string: path) { return url }
        if let proxyId = img.str("proxy_id") {
            return URL(string: "\(baseURL.absoluteString.trimmingCharacters(in: ["/"]))/imageproxy/\(proxyId)?size=256")
        }
        var comps = URLComponents(url: baseURL.appending(path: "imageproxy"), resolvingAgainstBaseURL: false)
        comps?.queryItems = [
            .init(name: "path", value: path),
            .init(name: "provider", value: img.str("provider")),
            .init(name: "size", value: "256"),
        ]
        return comps?.url
    }

    private func mediaItem(_ d: JSONDict) -> MediaItem? {
        guard let uri = d.str("uri"), let name = d.str("name") else { return nil }
        let kind = MediaKind(rawValue: d.str("media_type") ?? "") ?? .unknown
        var subtitle = artistNames(d)
        if kind == .playlist { subtitle = d.str("owner") }
        return MediaItem(
            uri: uri, name: name, subtitle: subtitle, imageURL: imageURL(d), kind: kind,
            itemId: d.str("item_id") ?? "", provider: d.str("provider") ?? "",
            favorite: d.bool("favorite") ?? false
        )
    }

    // MARK: Commands

    func command(_ cmd: PlayerCommand, player: String) async throws {
        let queueId = queueState(for: player)?.queueId ?? player
        switch cmd {
        case .playPause: try await rpc("players/cmd/play_pause", ["player_id": player])
        case .next: try await rpc("players/cmd/next", ["player_id": player])
        case .previous: try await rpc("players/cmd/previous", ["player_id": player])
        case .seek(let pos): try await rpc("players/cmd/seek", ["player_id": player, "position": Int(pos)])
        case .volume(let v): try await rpc("players/cmd/volume_set", ["player_id": player, "volume_level": v])
        case .groupVolume(let v): try await rpc("players/cmd/group_volume", ["player_id": player, "volume_level": v])
        case .shuffle(let on): try await rpc("player_queues/shuffle", ["queue_id": queueId, "shuffle_enabled": on])
        case .repeatMode(let m): try await rpc("player_queues/repeat", ["queue_id": queueId, "repeat_mode": m])
        case .crossfade(let on): try await rpc("player_queues/crossfade", ["queue_id": queueId, "crossfade_enabled": on])
        }
    }

    func library(_ section: LibrarySection) async throws -> [MediaItem] {
        let result: Any?
        switch section {
        case .liked:
            result = try await rpc("music/tracks/library_items", ["favorite": true, "limit": 1000, "order_by": "timestamp_added_desc"])
        case .playlists:
            result = try await rpc("music/playlists/library_items", ["limit": 500])
        case .radio:
            result = try await rpc("music/radios/library_items", ["limit": 500])
        }
        return (result as? [JSONDict] ?? []).compactMap(mediaItem)
    }

    func children(of item: MediaItem) async throws -> [MediaItem] {
        let args: JSONDict = ["item_id": item.itemId, "provider_instance_id_or_domain": item.provider]
        let result: Any?
        switch item.kind {
        case .playlist: result = try await rpc("music/playlists/playlist_tracks", args)
        case .album: result = try await rpc("music/albums/album_tracks", args)
        case .artist: result = try await rpc("music/artists/artist_tracks", args)
        default: return []
        }
        return (result as? [JSONDict] ?? []).compactMap(mediaItem)
    }

    func search(_ query: String) async throws -> [MediaItem] {
        let r = try await rpc("music/search", [
            "search_query": query,
            "media_types": ["track", "playlist", "radio", "album", "artist"],
            "limit": 15,
        ]) as? JSONDict ?? [:]
        return ["tracks", "radio", "playlists", "albums", "artists"]
            .flatMap { r.arr($0) }
            .compactMap(mediaItem)
    }

    func play(_ item: MediaItem, on player: String, mode: EnqueueMode) async throws {
        // A grouped speaker plays its leader's queue; target that queue, not the member.
        let queueId = queueState(for: player)?.queueId ?? player
        try await rpc("player_queues/play_media", ["queue_id": queueId, "media": item.uri, "option": mode.rawValue])
    }

    // Uses add_item/remove_item, which exist in MA 2.10 and later (set_item is 2.11+).
    func setFavorite(_ item: MediaItem, _ favorite: Bool) async throws {
        if favorite {
            try await rpc("music/favorites/add_item", ["item": item.uri])
            return
        }
        let libraryId = try await libraryItemId(for: item)
        try await rpc("music/favorites/remove_item", ["media_type": item.kind.rawValue, "library_item_id": libraryId])
    }

    /// Favorites live on library items; provider items (e.g. a Discover Weekly track from
    /// Spotify) are resolved to their library copy via `music/<type>s/get`.
    private func libraryItemId(for item: MediaItem) async throws -> String {
        if item.provider == "library" { return item.itemId }
        let resolved = try await rpc("music/\(item.kind.rawValue)s/get", [
            "item_id": item.itemId, "provider_instance_id_or_domain": item.provider,
        ]) as? JSONDict
        guard resolved?.str("provider") == "library", let id = resolved?.str("item_id") else {
            throw BackendError(L("%@ isn't in your library", item.name))
        }
        return id
    }

    func favoriteCurrent(player: String) async throws {
        let current = activeQueue(for: player)?.dict("current_item")?.dict("media_item").flatMap(mediaItem)
        if let current, current.favorite {
            try await setFavorite(current, false)
        } else {
            try await rpc("players/add_currently_playing_to_favorites", ["player_id": player])
        }
    }

    func queueItems(player: String) async throws -> [QueueEntry] {
        guard let q = queueState(for: player) else { return [] }
        // Load a window around the current track: a few played items for context, then what's next.
        let offset = max((q.currentIndex ?? 0) - 3, 0)
        let items = try await rpc("player_queues/items", ["queue_id": q.queueId, "limit": 150, "offset": offset]) as? [JSONDict] ?? []
        // Number by position: MA 2.10 serializes `index` as 0 for every item.
        return items.enumerated().map { i, d in
            QueueEntry(
                id: d.str("queue_item_id") ?? UUID().uuidString,
                index: offset + i,
                name: d.str("name") ?? "?",
                duration: d.dbl("duration"),
                imageURL: imageURL(d)
            )
        }
    }


    func playQueueIndex(_ index: Int, player: String) async throws {
        guard let queueId = queueState(for: player)?.queueId else { return }
        try await rpc("player_queues/play_index", ["queue_id": queueId, "index": index])
    }

    func group(_ child: String, into target: String) async throws {
        try await rpc("players/cmd/group", ["player_id": child, "target_player": target])
    }

    func ungroup(_ player: String) async throws {
        try await rpc("players/cmd/ungroup", ["player_id": player])
    }
}
