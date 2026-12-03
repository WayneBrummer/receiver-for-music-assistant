import Foundation
import Testing
@testable import Receiver

@MainActor
struct MABackendTests {
    let base = URL(string: "http://192.168.1.20:8095")!

    static let kitchen: JSONDict = [
        "player_id": "kitchen", "name": "Küche", "playback_state": "playing", "available": true,
        "volume_level": 40, "group_members": [String](), "can_group_with": ["bath"],
        "current_media": [
            "uri": "spotify://track/1", "title": "Jemand anders sein", "artist": "Luxuslärm",
            "image_url": "https://img.example/cover.jpg", "duration": 200.0, "source_id": "kitchen",
        ] as JSONDict,
    ]
    static let bath: JSONDict = [
        "player_id": "bath", "name": "Badezimmer", "playback_state": "idle", "available": true,
        "volume_level": 20,
    ]
    static let hidden: JSONDict = ["player_id": "ghost", "name": "Ghost", "hide_in_ui": true]
    static let queue: JSONDict = [
        "queue_id": "kitchen", "shuffle_enabled": true, "repeat_mode": "all", "crossfade_enabled": false,
        "current_index": 3, "elapsed_time": 42.0, "elapsed_time_last_updated": 1_000.0,
        "current_item": [
            "name": "Jemand anders sein", "duration": 200.0,
            "media_item": [
                "uri": "library://track/55", "favorite": true, "name": "Jemand anders sein",
                "media_type": "track", "item_id": "55", "provider": "library",
            ] as JSONDict,
        ] as JSONDict,
    ]

    func connected(results: [String: Any] = [:], errors: [String: String] = [:]) async throws -> (MABackend, FakeTransport) {
        let t = FakeTransport()
        var r: [String: Any] = [
            "players/all": [Self.kitchen, Self.bath, Self.hidden],
            "player_queues/all": [Self.queue],
        ]
        r.merge(results) { _, new in new }
        maServer(t, results: r, errors: errors)
        let b = MABackend(baseURL: base, token: "ma-token", transport: t)
        try await b.connect()
        return (b, t)
    }

    @Test func connectOpensWebsocketAndAuthenticates() async throws {
        let (_, t) = try await connected()
        #expect(t.openedURL?.absoluteString == "ws://192.168.1.20:8095/ws")
        #expect(t.args("auth")?["token"] as? String == "ma-token")
        #expect(t.command("players/all") != nil)
        #expect(t.command("player_queues/all") != nil)
    }

    @Test func httpsBaseUsesSecureWebsocket() async throws {
        let t = FakeTransport()
        maServer(t, results: ["players/all": [JSONDict](), "player_queues/all": [JSONDict]()])
        let b = MABackend(baseURL: URL(string: "https://ma.example.com")!, token: "x", transport: t)
        try await b.connect()
        #expect(t.openedURL?.absoluteString == "wss://ma.example.com/ws")
    }

    @Test func playersAreMappedSortedAndHiddenOnesDropped() async throws {
        let (b, _) = try await connected()
        #expect(b.players.map(\.name) == ["Badezimmer", "Küche"])
        let kitchen = try #require(b.players.first { $0.id == "kitchen" })
        #expect(kitchen.state == .playing)
        #expect(kitchen.volume == 40)
        #expect(kitchen.canGroupWith == ["bath"])
    }

    @Test func rejectedTokenFailsConnect() async throws {
        let t = FakeTransport()
        maServer(t, errors: ["auth": "Invalid or expired token"])
        let b = MABackend(baseURL: base, token: "bad", transport: t)
        await #expect(throws: BackendError.self) { try await b.connect() }
    }

    @Test func commandErrorsSurfaceServerDetails() async throws {
        let (b, _) = try await connected(errors: ["players/cmd/next": "Player is unavailable"])
        do {
            try await b.command(.next, player: "kitchen")
            Issue.record("expected an error")
        } catch {
            #expect(error.localizedDescription == "Player is unavailable")
        }
    }

    @Test func nowPlayingCombinesPlayerMediaAndQueue() async throws {
        let (b, _) = try await connected()
        let np = try #require(b.nowPlaying(for: "kitchen"))
        #expect(np.title == "Jemand anders sein")
        #expect(np.artist == "Luxuslärm")
        #expect(np.imageURL?.absoluteString == "https://img.example/cover.jpg")
        #expect(np.duration == 200)
        #expect(np.elapsed == 42)
        #expect(np.favorite == true)
        #expect(b.nowPlaying(for: "bath") == nil)
    }

    @Test func lanArtworkLinksAreRebasedOntoThePublicURL() async throws {
        let b = MABackend(baseURL: URL(string: "https://ma.example.com")!, token: "x", transport: FakeTransport())
        let lan = URL(string: "http://192.168.1.20:8095/imageproxy/abc123?size=256")!
        #expect(b.reachable(lan).absoluteString == "https://ma.example.com/imageproxy/abc123?size=256")
        // Third-party artwork is left alone.
        let cdn = URL(string: "https://i.scdn.co/image/xyz")!
        #expect(b.reachable(cdn) == cdn)
        // Already on the connected address: unchanged.
        let home = MABackend(baseURL: URL(string: "http://192.168.1.20:8095")!, token: "x", transport: FakeTransport())
        #expect(home.reachable(lan) == lan)
    }

    @Test func queueStateReflectsQueueFlags() async throws {
        let (b, _) = try await connected()
        let q = try #require(b.queueState(for: "kitchen"))
        #expect(q.shuffle)
        #expect(q.repeatMode == "all")
        #expect(!q.crossfade)
        #expect(q.currentIndex == 3)
    }

    @Test func eventsUpdateStateAndNotify() async throws {
        let (b, t) = try await connected()
        var updates = 0
        b.onUpdate = { updates += 1 }

        var kitchen = Self.kitchen
        kitchen["volume_level"] = 75
        t.push(["event": "player_updated", "object_id": "kitchen", "data": kitchen])
        #expect(b.players.first { $0.id == "kitchen" }?.volume == 75)

        t.push(["event": "queue_time_updated", "object_id": "kitchen", "data": 99.0])
        #expect(b.nowPlaying(for: "kitchen")?.elapsed == 99)

        t.push(["event": "player_removed", "object_id": "bath"])
        #expect(b.players.map(\.id) == ["kitchen"])

        t.push(["event": "some_unrelated_event", "object_id": "x"])
        #expect(updates == 3)
    }

    @Test func partialResultsAreConcatenated() async throws {
        let tracks: (Int) -> JSONDict = { i in
            ["uri": "spotify://track/\(i)", "name": "Song \(i)", "media_type": "track", "item_id": "\(i)", "provider": "spotify"]
        }
        let (b, _) = try await connected(results: [
            "music/tracks/library_items#chunks": [[tracks(1), tracks(2)], [tracks(3)]],
        ])
        let liked = try await b.library(.liked)
        #expect(liked.map(\.name) == ["Song 1", "Song 2", "Song 3"])
    }

    @Test func likedLibraryRequestsFavoriteTracksNewestFirst() async throws {
        let (b, t) = try await connected(results: ["music/tracks/library_items": [JSONDict]()])
        _ = try await b.library(.liked)
        let args = try #require(t.args("music/tracks/library_items"))
        #expect(args["favorite"] as? Bool == true)
        #expect(args["order_by"] as? String == "timestamp_added_desc")
    }

    @Test func mediaItemsParseArtistsAndImages() async throws {
        let item: JSONDict = [
            "uri": "spotify://track/9", "name": "Lovestore", "media_type": "track", "item_id": "9",
            "provider": "spotify", "favorite": false,
            "artists": [["name": "A"], ["name": "B"]],
            "metadata": ["images": [["type": "thumb", "path": "abc", "provider": "spotify", "proxy_id": "p123"]]] as JSONDict,
        ]
        let remote: JSONDict = [
            "uri": "radio://1", "name": "RADIO BOB!", "media_type": "radio", "item_id": "1", "provider": "tunein",
            "metadata": ["images": [["type": "thumb", "path": "https://cdn/bob.png", "provider": "tunein", "remotely_accessible": true]]] as JSONDict,
        ]
        let (b, _) = try await connected(results: ["music/search": ["tracks": [item], "radio": [remote]] as JSONDict])
        let results = try await b.search("love")
        let track = try #require(results.first { $0.kind == .track })
        #expect(track.subtitle == "A, B")
        #expect(track.imageURL?.absoluteString == "http://192.168.1.20:8095/imageproxy/p123?size=256")
        let radio = try #require(results.first { $0.kind == .radio })
        #expect(radio.imageURL?.absoluteString == "https://cdn/bob.png")
    }

    @Test func playlistChildrenUseProviderAndItemId() async throws {
        let (b, t) = try await connected(results: ["music/playlists/playlist_tracks": [JSONDict]()])
        let playlist = MediaItem(
            uri: "spotify://playlist/dw", name: "Discover Weekly", subtitle: nil, imageURL: nil,
            kind: .playlist, itemId: "dw", provider: "spotify--abc", favorite: false
        )
        _ = try await b.children(of: playlist)
        let args = try #require(t.args("music/playlists/playlist_tracks"))
        #expect(args["item_id"] as? String == "dw")
        #expect(args["provider_instance_id_or_domain"] as? String == "spotify--abc")
    }

    @Test func likingAddsByUri() async throws {
        let (b, t) = try await connected()
        let track = MediaItem(
            uri: "spotify://track/7", name: "x", subtitle: nil, imageURL: nil,
            kind: .track, itemId: "7", provider: "spotify", favorite: false
        )
        try await b.setFavorite(track, true)
        #expect(t.args("music/favorites/add_item")?["item"] as? String == "spotify://track/7")
        #expect(t.command("music/favorites/set_item") == nil)  // not available on MA 2.10
    }

    @Test func unlikingProviderTrackResolvesLibraryId() async throws {
        let (b, t) = try await connected(results: [
            "music/tracks/get": ["item_id": "321", "provider": "library", "uri": "library://track/321", "name": "x"] as JSONDict,
        ])
        let track = MediaItem(
            uri: "spotify://track/7", name: "x", subtitle: nil, imageURL: nil,
            kind: .track, itemId: "7", provider: "spotify--abc", favorite: true
        )
        try await b.setFavorite(track, false)
        #expect(t.args("music/tracks/get")?["provider_instance_id_or_domain"] as? String == "spotify--abc")
        #expect(t.args("music/favorites/remove_item")?["library_item_id"] as? String == "321")
        #expect(t.args("music/favorites/remove_item")?["media_type"] as? String == "track")
    }

    @Test func unlikingLibraryRadioSkipsLookup() async throws {
        let (b, t) = try await connected()
        let radio = MediaItem(
            uri: "library://radio/4", name: "BOB", subtitle: nil, imageURL: nil,
            kind: .radio, itemId: "4", provider: "library", favorite: true
        )
        try await b.setFavorite(radio, false)
        #expect(t.command("music/radios/get") == nil)
        #expect(t.args("music/favorites/remove_item")?["library_item_id"] as? String == "4")
        #expect(t.args("music/favorites/remove_item")?["media_type"] as? String == "radio")
    }

    @Test func unlikingItemOutsideLibraryFailsClearly() async throws {
        let (b, _) = try await connected(results: [
            "music/tracks/get": ["item_id": "7", "provider": "spotify", "name": "Song"] as JSONDict,
        ])
        let track = MediaItem(
            uri: "spotify://track/7", name: "Song", subtitle: nil, imageURL: nil,
            kind: .track, itemId: "7", provider: "spotify", favorite: true
        )
        do {
            try await b.setFavorite(track, false)
            Issue.record("expected an error")
        } catch {
            #expect(error.localizedDescription == "Song isn't in your library")
        }
    }

    @Test func heartOnCurrentTrackTogglesBasedOnFavoriteState() async throws {
        let (b, t) = try await connected()
        // Current item is already a favorite -> removes it via its library id.
        try await b.favoriteCurrent(player: "kitchen")
        #expect(t.args("music/favorites/remove_item")?["library_item_id"] as? String == "55")
        // Bath has nothing marked -> uses MA's "favorite what's playing".
        try await b.favoriteCurrent(player: "bath")
        #expect(t.args("players/add_currently_playing_to_favorites")?["player_id"] as? String == "bath")
    }

    @Test func playerCommandsMapToApi() async throws {
        let (b, t) = try await connected()
        try await b.command(.volume(55), player: "kitchen")
        #expect(t.args("players/cmd/volume_set")?["volume_level"] as? Int == 55)

        try await b.command(.seek(61.9), player: "kitchen")
        #expect(t.args("players/cmd/seek")?["position"] as? Int == 61)

        try await b.command(.shuffle(false), player: "kitchen")
        #expect(t.args("player_queues/shuffle")?["queue_id"] as? String == "kitchen")
        #expect(t.args("player_queues/shuffle")?["shuffle_enabled"] as? Bool == false)

        try await b.command(.crossfade(true), player: "kitchen")
        #expect(t.args("player_queues/crossfade")?["crossfade_enabled"] as? Bool == true)
    }

    @Test func playAndGroupCommands() async throws {
        let (b, t) = try await connected()
        let radio = MediaItem(
            uri: "radio://bob", name: "BOB", subtitle: nil, imageURL: nil,
            kind: .radio, itemId: "bob", provider: "tunein", favorite: true
        )
        try await b.play(radio, on: "kitchen", mode: .next)
        #expect(t.args("player_queues/play_media")?["media"] as? String == "radio://bob")
        #expect(t.args("player_queues/play_media")?["option"] as? String == "next")

        try await b.group("bath", into: "kitchen")
        #expect(t.args("players/cmd/group")?["target_player"] as? String == "kitchen")
        try await b.ungroup("bath")
        #expect(t.args("players/cmd/ungroup")?["player_id"] as? String == "bath")
    }

    @Test func addToQueueTargetsTheGroupLeadersQueue() async throws {
        var bath = Self.bath
        bath["current_media"] = ["uri": "x", "title": "Song", "source_id": "kitchen"] as JSONDict
        let (b, t) = try await connected(results: ["players/all": [Self.kitchen, bath]])
        let track = MediaItem(uri: "spotify://track/9", name: "Nine", subtitle: nil, imageURL: nil,
                              kind: .track, itemId: "9", provider: "spotify", favorite: false)
        try await b.play(track, on: "bath", mode: .add)
        #expect(t.args("player_queues/play_media")?["queue_id"] as? String == "kitchen")
        #expect(t.args("player_queues/play_media")?["option"] as? String == "add")
    }

    @Test func queueChangesBumpTheRevision() async throws {
        let (b, t) = try await connected()
        let start = b.queueRevision
        t.push(["event": "queue_items_updated", "object_id": "kitchen", "data": Self.queue])
        #expect(b.queueRevision == start + 1)

        var longer = Self.queue
        longer["items"] = 12
        t.push(["event": "queue_updated", "object_id": "kitchen", "data": longer])
        #expect(b.queueRevision == start + 2)

        // Same item count (e.g. elapsed-time update): no reload needed.
        t.push(["event": "queue_updated", "object_id": "kitchen", "data": longer])
        #expect(b.queueRevision == start + 2)
    }

    @Test func queueItemsAreNumberedByPositionAroundTheCurrentTrack() async throws {
        // MA 2.10 reports index 0 for every item; current_index in the fixture is 3.
        let items: [JSONDict] = (0..<4).map { ["queue_item_id": "q\($0)", "name": "Song \($0)", "index": 0] }
        let (b, t) = try await connected(results: ["player_queues/items": items])
        let entries = try await b.queueItems(player: "kitchen")
        #expect(t.args("player_queues/items")?["offset"] as? Int == 0)  // max(3 - 3, 0)
        #expect(entries.map(\.index) == [0, 1, 2, 3])
        #expect(Set(entries.map(\.id)).count == 4)
    }

    @Test func queueWindowStartsJustBeforeTheCurrentTrack() async throws {
        var q = Self.queue
        q["current_index"] = 40
        let (b, t) = try await connected(results: [
            "player_queues/all": [q],
            "player_queues/items": [["queue_item_id": "a", "name": "A"], ["queue_item_id": "b", "name": "B"]],
        ])
        let entries = try await b.queueItems(player: "kitchen")
        #expect(t.args("player_queues/items")?["offset"] as? Int == 37)
        #expect(entries.map(\.index) == [37, 38])
    }

    @Test func droppedConnectionFailsPendingAndNotifies() async throws {
        let (b, t) = try await connected()
        var disconnected = false
        b.onDisconnect = { _ in disconnected = true }
        t.responder = { _ in [] }  // server stops answering
        let pending = Task { try await b.command(.next, player: "kitchen") }
        try await Task.sleep(for: .milliseconds(20))
        t.drop(BackendError("gone"))
        await #expect(throws: BackendError.self) { try await pending.value }
        #expect(disconnected)
    }
}
