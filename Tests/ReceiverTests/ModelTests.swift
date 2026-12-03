import Foundation
import Testing
@testable import Receiver

struct ModelTests {
    func nowPlaying(elapsed: Double, at: Date, duration: Double?) -> NowPlaying {
        NowPlaying(title: "t", artist: nil, album: nil, imageURL: nil, duration: duration,
                   elapsed: elapsed, elapsedAt: at, uri: nil, favorite: nil)
    }

    @Test func positionAdvancesWhilePlaying() {
        let start = Date(timeIntervalSince1970: 1_000)
        let np = nowPlaying(elapsed: 10, at: start, duration: 100)
        #expect(np.position(playing: true, now: start.addingTimeInterval(5)) == 15)
    }

    @Test func positionIsFrozenWhenPaused() {
        let start = Date(timeIntervalSince1970: 1_000)
        let np = nowPlaying(elapsed: 10, at: start, duration: 100)
        #expect(np.position(playing: false, now: start.addingTimeInterval(60)) == 10)
    }

    @Test func positionIsCappedAtDuration() {
        let start = Date(timeIntervalSince1970: 1_000)
        let np = nowPlaying(elapsed: 90, at: start, duration: 100)
        #expect(np.position(playing: true, now: start.addingTimeInterval(60)) == 100)
    }

    @Test func livePositionHasNoCap() {
        let start = Date(timeIntervalSince1970: 1_000)
        let np = nowPlaying(elapsed: 0, at: start, duration: nil)
        #expect(np.position(playing: true, now: start.addingTimeInterval(7_200)) == 7_200)
    }

    @Test(arguments: [
        (0.0, "0:00"), (5.4, "0:05"), (65, "1:05"), (3_599, "59:59"), (3_600, "1:00:00"), (3_725, "1:02:05"),
    ])
    func formatsTimes(seconds: Double, expected: String) {
        #expect(formatTime(seconds) == expected)
    }

    @Test func invalidTimesShowPlaceholder() {
        #expect(formatTime(nil) == "--:--")
        #expect(formatTime(-1) == "--:--")
        #expect(formatTime(.infinity) == "--:--")
    }

    @Test func containersAreBrowsable() {
        func item(_ kind: MediaKind) -> MediaItem {
            MediaItem(uri: "u", name: "n", subtitle: nil, imageURL: nil, kind: kind, itemId: "i", provider: "p", favorite: false)
        }
        #expect(item(.playlist).isContainer)
        #expect(item(.album).isContainer)
        #expect(item(.artist).isContainer)
        #expect(!item(.track).isContainer)
        #expect(!item(.radio).isContainer)
    }

    func player(_ id: String, available: Bool = true, state: PlaybackState = .idle) -> Player {
        Player(id: id, name: id, state: state, volume: nil, groupVolume: nil, groupMembers: [],
               canGroupWith: [], syncedTo: nil, available: available)
    }

    @Test func offlinePlayersAreNeverChosen() {
        let players = [player("ay-offline", available: false), player("kitchen"), player("bedroom")]
        #expect(choosePlayer(players, preferred: nil)?.id == "kitchen")
        #expect(choosePlayer(players, preferred: "ay-offline")?.id == "kitchen")
    }

    @Test func savedChoiceWinsThenPlayingPlayer() {
        let players = [player("kitchen"), player("bedroom", state: .playing), player("shield")]
        #expect(choosePlayer(players, preferred: "shield")?.id == "shield")
        #expect(choosePlayer(players, preferred: "gone")?.id == "bedroom")
    }

    @Test func noOnlinePlayersMeansNoSelection() {
        #expect(choosePlayer([player("a", available: false)], preferred: "a") == nil)
        #expect(choosePlayer([], preferred: nil) == nil)
    }

    @Test func looseJSONHelpersCoerceTypes() {
        let d: JSONDict = ["s": "x", "n": 3, "d": 2.5, "b": true, "ids": ["a", "b"], "nested": ["k": "v"] as JSONDict]
        #expect(d.str("s") == "x")
        #expect(d.str("n") == "3")
        #expect(d.int("n") == 3)
        #expect(d.dbl("d") == 2.5)
        #expect(d.bool("b") == true)
        #expect(d.strs("ids") == ["a", "b"])
        #expect(d.dict("nested")?.str("k") == "v")
        #expect(d.arr("missing").isEmpty)
        #expect(d.str("missing") == nil)
    }
}

@MainActor
struct LocalPlayerTests {
    @Test func sendspinServerIsDerivedFromMAHost() {
        let url = LocalPlayer.serverURL(forMA: URL(string: "http://192.168.1.20:8095")!)
        #expect(url?.absoluteString == "ws://192.168.1.20:8927/sendspin")
    }

    @Test func daemonDialsOutToTheServer() {
        let args = LocalPlayer.arguments(name: "MacBook", server: URL(string: "ws://192.168.1.20:8927/sendspin")!)
        #expect(args == ["daemon", "--name", "MacBook", "--url", "ws://192.168.1.20:8927/sendspin"])
    }
}

struct SendspinLogParsingTests {
    @Test(arguments: [
        ("INFO:sendspin.audio_devices:Using audio device 1: MacBook Pro Speakers", LocalPlayer.LogEvent.device("MacBook Pro Speakers")),
        ("INFO:sendspin.audio_devices:Using audio device 0: External Headphones", .device("External Headphones")),
        ("INFO:aiosendspin.client.client:Connecting to Sendspin server at ws://127.0.0.1:61359/sendspin", .connecting),
        ("INFO:sendspin.daemon.daemon:Reconnecting to ws://127.0.0.1:61357/sendspin", .connecting),
        ("INFO:sendspin.daemon.daemon:Connected to ws://127.0.0.1:61359/sendspin", .connected),
        ("INFO:sendspin.daemon.daemon:Disconnected from server", .disconnected),
        ("INFO:aiosendspin.client.connection:Stream started with codec flac", .buffering),
        ("INFO:sendspin.audio:Stream STARTED: 2 chunks, 0.21 seconds buffered", .playing),
        ("WARNING:sendspin.audio:Audio underflow detected; requesting re-anchor", .underflow),
    ])
    func recognisesStatusLines(line: String, event: LocalPlayer.LogEvent) {
        #expect(LocalPlayer.parse(line) == event)
    }

    @Test func ignoresOtherLines() {
        #expect(LocalPlayer.parse("INFO:sendspin.daemon.daemon:Server set delay: 0ms") == nil)
        #expect(LocalPlayer.parse("INFO:sendspin.audio_devices:Detected 32 supported audio formats (FLAC + PCM)") == nil)
    }
}
