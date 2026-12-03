import Foundation
import Testing
@testable import Receiver

struct OptimisticTests {
    let t0 = Date(timeIntervalSince1970: 1_000)

    func player(_ state: PlaybackState = .paused, volume: Int = 30) -> Player {
        Player(id: "kitchen", name: "Küche", state: state, volume: volume, groupVolume: nil,
               groupMembers: [], canGroupWith: [], syncedTo: nil, available: true)
    }

    func queue(shuffle: Bool = false, repeatMode: String = "off") -> QueueState {
        QueueState(queueId: "kitchen", shuffle: shuffle, repeatMode: repeatMode, crossfade: false, currentIndex: 0)
    }

    @Test func playPauseFlipsImmediately() {
        var o = Optimistic()
        o.predict(.playPause, on: player(.paused), queue: nil, now: t0)
        #expect(o.apply(to: [player(.paused)]).first?.state == .playing)
    }

    @Test func doubleClickTogglesBack() {
        var o = Optimistic()
        o.predict(.playPause, on: player(.paused), queue: nil, now: t0)
        o.predict(.playPause, on: player(.paused), queue: nil, now: t0)
        #expect(o.apply(to: [player(.paused)]).first?.state == .paused)
    }

    @Test func serverConfirmationClearsPrediction() {
        var o = Optimistic()
        o.predict(.playPause, on: player(.paused), queue: nil, now: t0)
        o.reconcile(players: [player(.playing)], queue: { _ in nil }, nowPlaying: { _ in nil }, now: t0.addingTimeInterval(0.5))
        #expect(o.isEmpty)
    }

    @Test func unconfirmedPredictionHoldsUntilItExpires() {
        var o = Optimistic()
        o.predict(.volume(55), on: player(volume: 30), queue: nil, now: t0)
        o.reconcile(players: [player(volume: 30)], queue: { _ in nil }, nowPlaying: { _ in nil }, now: t0.addingTimeInterval(1))
        #expect(o.apply(to: [player(volume: 30)]).first?.volume == 55)

        o.reconcile(players: [player(volume: 30)], queue: { _ in nil }, nowPlaying: { _ in nil },
                    now: t0.addingTimeInterval(Optimistic.lifetime + 0.1))
        #expect(o.isEmpty)
        #expect(o.apply(to: [player(volume: 30)]).first?.volume == 30)
    }

    @Test func queueTogglesApply() {
        var o = Optimistic()
        o.predict(.shuffle(true), on: player(), queue: queue(), now: t0)
        o.predict(.repeatMode("all"), on: player(), queue: queue(), now: t0)
        let q = o.apply(to: queue(), player: "kitchen")
        #expect(q?.shuffle == true)
        #expect(q?.repeatMode == "all")
        #expect(o.apply(to: queue(), player: "bath")?.shuffle == false)
    }

    @Test func failedCommandIsDiscarded() {
        var o = Optimistic()
        o.predict(.shuffle(true), on: player(), queue: queue(), now: t0)
        o.discard(.shuffle(true), on: "kitchen")
        #expect(o.isEmpty)
    }

    @Test func heartFlipsAndConfirms() {
        var o = Optimistic()
        let np = NowPlaying(title: "t", artist: nil, album: nil, imageURL: nil, duration: nil,
                            elapsed: 0, elapsedAt: t0, uri: "u", favorite: false)
        o.predictFavorite(true, on: "kitchen", now: t0)
        #expect(o.apply(to: np, player: "kitchen")?.favorite == true)
        var liked = np
        liked.favorite = true
        o.reconcile(players: [], queue: { _ in nil }, nowPlaying: { _ in liked }, now: t0.addingTimeInterval(0.3))
        #expect(o.isEmpty)
    }

    @Test func nextAndSeekPredictNothing() {
        var o = Optimistic()
        o.predict(.next, on: player(), queue: nil, now: t0)
        o.predict(.seek(30), on: player(), queue: nil, now: t0)
        #expect(o.isEmpty)
        #expect(o.nextExpiry == nil)
    }
}
