import Foundation
import Testing
@testable import Receiver

@MainActor
struct HABackendTests {
    let base = URL(string: "https://ha.example.com")!

    static let registry: [JSONDict] = [
        ["entity_id": "media_player.kuche", "platform": "music_assistant", "device_id": "dev1"],
        ["entity_id": "button.kuche_favorite_current_song", "platform": "music_assistant", "device_id": "dev1"],
        ["entity_id": "media_player.wohnzimmer", "platform": "music_assistant", "device_id": "dev2"],
        ["entity_id": "media_player.tv", "platform": "cast", "device_id": "dev3"],
    ]
    static let states: [JSONDict] = [
        [
            "entity_id": "media_player.kuche", "state": "playing",
            "attributes": [
                "friendly_name": "Küche", "volume_level": 0.5, "media_title": "Lovestore",
                "media_artist": "Luxuslärm", "entity_picture": "/api/media_player_proxy/media_player.kuche?token=abc",
                "media_duration": 180.0, "media_position": 30.0,
                "media_position_updated_at": "2026-12-02T16:00:00+00:00",
                "shuffle": true, "repeat": "one", "group_members": ["media_player.kuche"],
                "active_queue": "queue-kuche",
            ] as JSONDict,
        ],
        ["entity_id": "media_player.wohnzimmer", "state": "idle", "attributes": ["friendly_name": "Wohnzimmer"] as JSONDict],
        ["entity_id": "media_player.tv", "state": "playing", "attributes": ["friendly_name": "TV"] as JSONDict],
    ]

    func connected(results: [String: Any] = [:]) async throws -> (HABackend, FakeTransport) {
        let t = FakeTransport()
        var r: [String: Any] = [
            "config_entries/get": [["entry_id": "ma-entry", "state": "loaded", "domain": "music_assistant"]],
            "config/entity_registry/list": Self.registry,
            "get_states": Self.states,
        ]
        r.merge(results) { _, new in new }
        haServer(t, results: r)
        let b = HABackend(baseURL: base, token: "ha-token", transport: t)
        try await b.connect()
        return (b, t)
    }

    @Test func connectAuthenticatesAndSubscribes() async throws {
        let (_, t) = try await connected()
        #expect(t.openedURL?.absoluteString == "wss://ha.example.com/api/websocket")
        #expect(t.haMessage(type: "auth")?["access_token"] as? String == "ha-token")
        #expect(t.haMessage(type: "subscribe_events")?["event_type"] as? String == "state_changed")
    }

    @Test func invalidTokenFailsWithClearMessage() async throws {
        let t = FakeTransport()
        haServer(t, token: "the-real-one")
        let b = HABackend(baseURL: base, token: "ma-token-pasted-by-mistake", transport: t)
        do {
            try await b.connect()
            Issue.record("expected auth failure")
        } catch {
            #expect(error.localizedDescription == "Home Assistant rejected the token")
        }
    }

    @Test func missingIntegrationFailsConnect() async throws {
        let t = FakeTransport()
        haServer(t, results: ["config_entries/get": [JSONDict]()])
        let b = HABackend(baseURL: base, token: "ha-token", transport: t)
        await #expect(throws: BackendError.self) { try await b.connect() }
    }

    @Test func onlyMusicAssistantPlayersAreListed() async throws {
        let (b, _) = try await connected()
        #expect(b.players.map(\.name) == ["Küche", "Wohnzimmer"])
        let kuche = try #require(b.players.first { $0.id == "media_player.kuche" })
        #expect(kuche.state == .playing)
        #expect(kuche.volume == 50)
    }

    @Test func nowPlayingMapsAttributes() async throws {
        let (b, _) = try await connected()
        let np = try #require(b.nowPlaying(for: "media_player.kuche"))
        #expect(np.title == "Lovestore")
        #expect(np.artist == "Luxuslärm")
        #expect(np.imageURL?.absoluteString == "https://ha.example.com/api/media_player_proxy/media_player.kuche?token=abc")
        #expect(np.elapsed == 30)
        #expect(np.elapsedAt == (try Date("2026-12-02T16:00:00+00:00", strategy: .iso8601)))
        #expect(b.nowPlaying(for: "media_player.wohnzimmer") == nil)

        let q = try #require(b.queueState(for: "media_player.kuche"))
        #expect(q.shuffle)
        #expect(q.repeatMode == "one")
    }

    @Test func stateChangedEventsUpdatePlayers() async throws {
        let (b, t) = try await connected()
        var updated = false
        b.onUpdate = { updated = true }
        t.push([
            "id": 99, "type": "event",
            "event": ["data": [
                "entity_id": "media_player.wohnzimmer",
                "new_state": ["entity_id": "media_player.wohnzimmer", "state": "playing",
                              "attributes": ["friendly_name": "Wohnzimmer", "volume_level": 0.25] as JSONDict] as JSONDict,
            ] as JSONDict] as JSONDict,
        ])
        #expect(updated)
        #expect(b.players.first { $0.id == "media_player.wohnzimmer" }?.volume == 25)

        updated = false
        t.push(["id": 99, "type": "event", "event": ["data": ["entity_id": "light.kitchen"] as JSONDict] as JSONDict])
        #expect(!updated)
    }

    @Test func libraryUsesGetLibraryServiceWithResponse() async throws {
        let (b, t) = try await connected(results: [
            "call_service:music_assistant.get_library": ["response": ["items": [
                ["uri": "library://track/1", "name": "Song", "media_type": "track", "image": "https://img/1.jpg",
                 "artists": [["name": "Artist"]]] as JSONDict,
            ]] as JSONDict] as JSONDict,
        ])
        let liked = try await b.library(.liked)
        #expect(liked.map(\.name) == ["Song"])
        #expect(liked.first?.subtitle == "Artist")

        let call = try #require(t.haMessage(type: "call_service", service: "music_assistant.get_library"))
        #expect(call["return_response"] as? Bool == true)
        let data = try #require(call["service_data"] as? JSONDict)
        #expect(data["config_entry_id"] as? String == "ma-entry")
        #expect(data["media_type"] as? String == "track")
        #expect(data["favorite"] as? Bool == true)
    }

    @Test func volumeIsScaledToHomeAssistantRange() async throws {
        let (b, t) = try await connected()
        try await b.command(.volume(30), player: "media_player.kuche")
        let call = try #require(t.haMessage(type: "call_service", service: "media_player.volume_set"))
        #expect((call["service_data"] as? JSONDict)?["volume_level"] as? Double == 0.3)
        #expect((call["target"] as? JSONDict)?["entity_id"] as? String == "media_player.kuche")
    }

    @Test func playUsesMusicAssistantPlayMedia() async throws {
        let (b, t) = try await connected()
        let item = MediaItem(uri: "spotify://playlist/dw", name: "Discover Weekly", subtitle: nil, imageURL: nil,
                             kind: .playlist, itemId: "x", provider: "", favorite: false)
        try await b.play(item, on: "media_player.kuche", mode: .replace)
        let data = try #require(t.haMessage(type: "call_service", service: "music_assistant.play_media")?["service_data"] as? JSONDict)
        #expect(data["media_id"] as? String == "spotify://playlist/dw")
        #expect(data["enqueue"] as? String == "replace")
    }

    @Test func favoriteCurrentPressesThePlayersButton() async throws {
        let (b, t) = try await connected()
        try await b.favoriteCurrent(player: "media_player.kuche")
        let call = try #require(t.haMessage(type: "call_service", service: "button.press"))
        #expect((call["target"] as? JSONDict)?["entity_id"] as? String == "button.kuche_favorite_current_song")

        await #expect(throws: BackendError.self) { try await b.favoriteCurrent(player: "media_player.wohnzimmer") }
    }

    @Test func remoteModeRefusesDirectOnlyFeatures() async throws {
        let (b, _) = try await connected()
        #expect(!b.capabilities.favoriteAnyItem)
        #expect(!b.capabilities.crossfade)
        let item = MediaItem(uri: "x", name: "x", subtitle: nil, imageURL: nil, kind: .track, itemId: "x", provider: "", favorite: false)
        await #expect(throws: BackendError.self) { try await b.setFavorite(item, true) }
        await #expect(throws: BackendError.self) { try await b.command(.crossfade(true), player: "media_player.kuche") }
        await #expect(throws: BackendError.self) { try await b.playQueueIndex(2, player: "media_player.kuche") }
    }
}
