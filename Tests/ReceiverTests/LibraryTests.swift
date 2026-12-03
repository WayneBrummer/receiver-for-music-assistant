import Foundation
import Testing
@testable import Receiver

private func track(_ id: String, _ name: String, favorite: Bool = false, artist: String? = nil) -> MediaItem {
    MediaItem(uri: "spotify://track/\(id)", name: name, subtitle: artist, imageURL: nil, kind: .track,
              itemId: id, provider: "spotify", favorite: favorite)
}

/// Runs main-actor work queued by `Library.refresh`'s background task.
private func settle() async { for _ in 0..<5 { await Task.yield() } ; try? await Task.sleep(for: .milliseconds(10)) }

@MainActor
struct LibraryTests {
    @Test func firstLoadFillsTheListAndLaterVisitsShowCacheWhileRefreshing() async {
        let library = Library()
        library.refresh(.section(.liked)) { [track("1", "One")] }
        #expect(library.state(.section(.liked)).items == nil)  // spinner on the very first load
        await settle()
        #expect(library.state(.section(.liked)).items?.map(\.name) == ["One"])

        library.refresh(.section(.liked)) { [track("2", "Two"), track("1", "One")] }
        // Second visit: cached items stay on screen while the refresh runs.
        #expect(library.state(.section(.liked)).items?.map(\.name) == ["One"])
        #expect(library.state(.section(.liked)).refreshing)
        await settle()
        #expect(library.state(.section(.liked)).items?.map(\.name) == ["Two", "One"])
    }

    @Test func failedRefreshKeepsCachedItemsAndOnlyErrorsWhenEmpty() async {
        let library = Library()
        library.refresh(.section(.radio)) { throw BackendError("offline") }
        await settle()
        #expect(library.state(.section(.radio)).error == "offline")

        library.refresh(.section(.playlists)) { [track("p", "Mix")] }
        await settle()
        library.refresh(.section(.playlists)) { throw BackendError("offline") }
        await settle()
        #expect(library.state(.section(.playlists)).items?.map(\.name) == ["Mix"])
        #expect(library.state(.section(.playlists)).error == nil)
    }

    @Test func likingUpdatesEveryListAndTheLikedList() async {
        let library = Library()
        let song = track("9", "Nine")
        library.refresh(.section(.liked)) { [track("1", "One", favorite: true)] }
        library.refresh(.search("nine")) { [song] }
        await settle()

        library.applyFavorite(song, true)
        #expect(library.state(.search("nine")).items?.first?.favorite == true)
        #expect(library.state(.section(.liked)).items?.map(\.name) == ["Nine", "One"])

        library.applyFavorite(song, false)
        #expect(library.state(.search("nine")).items?.first?.favorite == false)
        #expect(library.state(.section(.liked)).items?.map(\.name) == ["One"])
    }

    @Test func localMatchesSearchCachedSectionsWithoutDuplicates() async {
        let library = Library()
        let struts = track("s", "One Night Only", favorite: true, artist: "The Struts")
        library.refresh(.section(.liked)) { [struts, track("x", "Other")] }
        library.refresh(.section(.playlists)) { [struts] }
        await settle()
        #expect(library.localMatches("struts").map(\.name) == ["One Night Only"])
        #expect(library.localMatches("s").isEmpty)  // too short to be useful
    }

    @Test func oldSearchesAreForgotten() async {
        let library = Library()
        for i in 0..<20 {
            library.refresh(.search("q\(i)")) { [track("\(i)", "Song \(i)")] }
            await settle()
        }
        #expect(library.state(.search("q0")).items == nil)
        #expect(library.state(.search("q19")).items != nil)
    }

    @Test func containerKeysIgnoreTheLikeFlag() {
        var playlist = MediaItem(uri: "spotify://playlist/dw", name: "Discover Weekly", subtitle: nil, imageURL: nil,
                                 kind: .playlist, itemId: "dw", provider: "spotify", favorite: false)
        let before = ListKey.children(playlist)
        playlist.favorite = true
        #expect(ListKey.children(playlist) == before)
    }
}

struct TrackPredictionTests {
    let t0 = Date(timeIntervalSince1970: 1_000)
    let mac = Player(id: "mac", name: "MacBook", state: .paused, volume: 20, groupVolume: nil,
                     groupMembers: [], canGroupWith: [], syncedTo: nil, available: true)

    func np(_ title: String, elapsed: Double = 0, at: Date? = nil) -> NowPlaying {
        NowPlaying(title: title, artist: nil, album: nil, imageURL: nil, duration: 200, elapsed: elapsed,
                   elapsedAt: at ?? t0, uri: "u:\(title)", favorite: nil)
    }

    @Test func chosenSongShowsImmediatelyAsPlaying() {
        var o = Optimistic()
        o.predictTrack(np("New Song"), on: mac, replacing: "Old Song", now: t0)
        #expect(o.apply(to: np("Old Song"), player: "mac")?.title == "New Song")
        #expect(o.apply(to: [mac]).first?.state == .playing)
    }

    @Test func playlistPredictionClearsWhenAnyNewTrackStarts() {
        var o = Optimistic()
        o.predictTrack(np("Discover Weekly"), on: mac, replacing: "Old Song", now: t0)
        // Server still reports the old track: keep showing the prediction.
        o.reconcile(players: [mac], queue: { _ in nil }, nowPlaying: { _ in np("Old Song") }, now: t0.addingTimeInterval(0.5))
        #expect(!o.track.isEmpty)
        // Playlist's first song starts (a different title than the playlist): confirmed.
        o.reconcile(players: [mac], queue: { _ in nil }, nowPlaying: { _ in np("First Song") }, now: t0.addingTimeInterval(1))
        #expect(o.track.isEmpty)
    }

    @Test func seekHoldsPositionUntilServerAgrees() {
        var o = Optimistic()
        o.predictSeek(120, on: "mac", now: t0)
        let stale = np("Song", elapsed: 30, at: t0)
        #expect(o.apply(to: stale, player: "mac")?.position(playing: false) == 120)
        o.reconcile(players: [], queue: { _ in nil }, nowPlaying: { _ in stale }, now: t0.addingTimeInterval(0.5))
        #expect(!o.seek.isEmpty)
        let caughtUp = np("Song", elapsed: 120.4, at: t0.addingTimeInterval(0.5))
        o.reconcile(players: [], queue: { _ in nil }, nowPlaying: { _ in caughtUp }, now: t0.addingTimeInterval(0.5))
        #expect(o.seek.isEmpty)
    }
}

@MainActor
struct StoreReactivityTests {
    func connectedStore() async throws -> (Store, FakeTransport) {
        let t = FakeTransport()
        maServer(t, results: [
            "players/all": [["player_id": "mac", "name": "MacBook", "playback_state": "playing", "available": true,
                             "volume_level": 20,
                             "current_media": ["uri": "u:old", "title": "Old Song", "source_id": "mac"] as JSONDict] as JSONDict],
            "player_queues/all": [["queue_id": "mac", "current_index": 0,
                                   "next_item": ["name": "Up Next", "media_item": ["name": "Up Next", "uri": "u:next"] as JSONDict] as JSONDict]
                                  as JSONDict],
        ])
        let backend = MABackend(baseURL: URL(string: "https://ma.example.com")!, token: "x", transport: t)
        try await backend.connect()
        let store = Store(startServices: false)
        store.attachForPreview(backend)
        return (store, t)
    }

    @Test func playingASongUpdatesTheDisplayBeforeTheServerAnswers() async throws {
        let (store, t) = try await connectedStore()
        t.responder = { _ in [] }  // server never answers
        store.play(track("9", "Nine"))
        #expect(store.nowPlaying?.title == "Nine")
    }

    @Test func nextShowsTheUpcomingTrackImmediately() async throws {
        let (store, t) = try await connectedStore()
        t.responder = { _ in [] }
        store.send(.next)
        #expect(store.nowPlaying?.title == "Up Next")
    }

    @Test func likingFromAListUpdatesItInstantly() async throws {
        let (store, t) = try await connectedStore()
        let song = track("9", "Nine")
        store.library.refresh(.search("nine")) { [song] }
        await settle()
        t.responder = { _ in [] }
        store.setFavorite(song, true)
        #expect(store.library.state(.search("nine")).items?.first?.favorite == true)
        #expect(store.library.state(.section(.liked)).items == nil)  // Liked not loaded yet: nothing to update
    }
}
