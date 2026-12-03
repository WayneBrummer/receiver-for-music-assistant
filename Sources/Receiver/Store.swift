import AppKit
import Carbon.HIToolbox
import Foundation

/// App state: the connection to Music Assistant (or Home Assistant), players, cached library
/// lists, and the Mac's own speaker. Views read from here and call its actions.
@MainActor
@Observable
final class Store {
    enum Status: Equatable {
        case connecting
        case connected(String)
        case failed(String)
        case notConfigured
    }

    let settings = AppSettings()
    /// Cached browser lists (Liked, Playlists, Radio, containers, searches).
    let library = Library()

    private(set) var status: Status = .connecting
    private(set) var players: [Player] = []
    private(set) var capabilities = BackendCapabilities(favoriteAnyItem: false, crossfade: false)
    private(set) var backend: MusicBackend?
    /// Ticks once a second so progress bars advance.
    private(set) var tick = Date()

    /// Error message (red); `notice` is a neutral confirmation such as "Added to queue".
    var toast: String?
    var notice: String?
    /// Volume shown in the display while the knob is turned; clears itself shortly after.
    private(set) var volumeReadout: Int?

    /// Queue around the current track for the selected player; `nil` until first loaded.
    private(set) var queueEntries: [QueueEntry]?
    private(set) var queueRevision = 0

    /// Mirrors of the Mac player's state, so SwiftUI observes them.
    private(set) var localPlayerStatus: LocalPlayer.Status = .stopped
    private(set) var localOutputDevice: String?
    private(set) var localPlayerError: String?

    /// Click results shown before the server confirms them; see `Optimistic`.
    private var optimistic = Optimistic()
    private var expiryRefresh: Task<Void, Never>?
    private var readoutClear: Task<Void, Never>?
    private var route: Route?
    private var reconnectTask: Task<Void, Never>?
    private var ticker: Timer?
    private var queueOwner: String?
    private var queueLoading = false
    private var queueReloadPending = false

    private let router = NetworkRouter()
    private let nowPlayingBridge = NowPlayingBridge()
    private let localPlayer = LocalPlayer()
    private var relay: SendspinRelay?
    private let hotKeys = HotKeys()
    private let outputWatcher = OutputDeviceWatcher()

    /// `startServices: false` builds an inert store (no player cleanup, shortcuts, timers or
    /// connection) for rendering previews in tests; attach a backend with `attachForPreview`.
    init(startServices: Bool = true) {
        guard startServices else { return }
        LocalPlayer.killStale()
        // Always stop the Mac player on quit (also covers SIGTERM, which the app turns into a quit).
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.shutdown() }
        }
        localPlayer.onChange = { [weak self] in
            guard let self else { return }
            self.localPlayerStatus = self.localPlayer.status
            self.localOutputDevice = self.localPlayer.outputDevice
            self.localPlayerError = self.localPlayer.lastError
        }
        outputWatcher.onChange = { [weak self] in self?.localPlayer.restart() }
        router.onChange = { [weak self] in self?.reconnect() }
        nowPlayingBridge.handler = { [weak self] cmd in self?.send(cmd) }
        nowPlayingBridge.isPlaying = { [weak self] in self?.selectedPlayer?.state == .playing }
        updateHotKeys()
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick = .now }
        }
        reconnect()
    }

    // MARK: - Derived state

    var selectedPlayer: Player? { choosePlayer(players, preferred: settings.selectedPlayerId) }

    var nowPlaying: NowPlaying? {
        selectedPlayer.flatMap { optimistic.apply(to: backend?.nowPlaying(for: $0.id), player: $0.id) }
    }

    var queueState: QueueState? {
        selectedPlayer.flatMap { optimistic.apply(to: backend?.queueState(for: $0.id), player: $0.id) }
    }

    var isDirect: Bool { if case .direct = route { true } else { false } }
    /// For the Stats tab.
    var routeDescription: String {
        switch route {
        case .direct(let url, true): L("Home · %@", url.absoluteString)
        case .direct(let url, false): L("Online · %@", url.absoluteString)
        case .homeAssistant(let url): L("Via Home Assistant · %@", url.absoluteString)
        case .offline: L("Offline")
        case nil: L("Not resolved yet")
        }
    }
    var localPlayerPID: Int32? { localPlayer.pid }
    var relayPort: UInt16? { relay?.port }
    var pendingPredictions: Int {
        [optimistic.playState.count, optimistic.volume.count, optimistic.groupVolume.count, optimistic.shuffle.count,
         optimistic.repeatMode.count, optimistic.crossfade.count, optimistic.favorite.count,
         optimistic.track.count, optimistic.seek.count].reduce(0, +)
    }
    var isLocal: Bool { if case .direct(_, local: true) = route { true } else { false } }

    /// The selected player is this Mac's own Sendspin speaker.
    var selectedIsThisMac: Bool {
        settings.localPlayerEnabled && localPlayerStatus != .stopped && selectedPlayer?.name == settings.localPlayerName
    }

    /// Players that can join the selected player's group (excluding itself).
    var groupCandidates: [Player] {
        guard let sel = selectedPlayer else { return [] }
        return players.filter { $0.id != sel.id && $0.available && (sel.canGroupWith.isEmpty || sel.canGroupWith.contains($0.id)) }
    }

    // MARK: - Connection

    /// `force` rebuilds the connection even if the route is unchanged (e.g. after editing a token).
    func reconnect(force: Bool = false) {
        reconnectTask?.cancel()
        if force { status = .connecting }
        ProxyGate.configure(publicURL: URL(string: settings.maPublicURL), secret: settings.maGateSecret)
        reconnectTask = Task { [weak self] in
            guard let self else { return }
            let newRoute = await router.resolve(settings: settings)
            guard !Task.isCancelled else { return }
            if !force, newRoute == route, backend != nil, case .connected = status { return }
            await connect(to: newRoute)
        }
    }

    private func connect(to newRoute: Route) async {
        let previous = backend
        previous?.disconnect()
        backend = nil
        route = newRoute
        updateLocalPlayer()

        guard let b = makeBackend(for: newRoute) else {
            status = settings.maToken.isEmpty && settings.haToken.isEmpty ? .notConfigured : .failed(L("Offline"))
            players = []
            return
        }
        status = .connecting
        do {
            try await b.connect()
            guard !Task.isCancelled else { return b.disconnect() }
            // MA and HA describe library items differently; don't mix their cached lists.
            if let previous, type(of: previous) != type(of: b) { library.clear() }
            backend = b
            capabilities = b.capabilities
            status = .connected(b.label)
            Diagnostics.shared.connected(server: b.serverDetails)
            refresh()
        } catch {
            guard !Task.isCancelled else { return }
            b.disconnect()
            status = .failed(error.localizedDescription)
            Diagnostics.shared.disconnected(error.localizedDescription)
            scheduleRetry()
        }
    }

    private func makeBackend(for route: Route) -> MusicBackend? {
        let b: MusicBackend
        switch route {
        case .offline: return nil
        case .direct(let url, _): b = MABackend(baseURL: url, token: settings.maToken)
        case .homeAssistant(let url): b = HABackend(baseURL: url, token: settings.haToken)
        }
        b.onUpdate = { [weak self] in self?.refresh() }
        b.onDisconnect = { [weak self] error in
            guard let self else { return }
            status = .failed(error?.localizedDescription ?? L("Disconnected"))
            Diagnostics.shared.disconnected(error?.localizedDescription ?? L("Disconnected"))
            backend = nil
            scheduleRetry()
        }
        return b
    }

    /// Shows `backend` as connected without the network router (previews/tests only).
    func attachForPreview(_ backend: MusicBackend, label: String = "Preview") {
        self.backend = backend
        capabilities = backend.capabilities
        status = .connected(label)
        route = .direct(URL(string: "https://preview.invalid")!, local: false)
        refresh()
    }

    private func scheduleRetry() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, backend == nil else { return }
            reconnect()
        }
    }

    /// Re-derives state after any server update or local prediction.
    private func refresh() {
        let raw = backend?.players ?? []
        if !optimistic.isEmpty, let backend {
            optimistic.reconcile(players: raw, queue: backend.queueState(for:), nowPlaying: backend.nowPlaying(for:))
        }
        players = optimistic.apply(to: raw)
        queueRevision = backend?.queueRevision ?? 0
        nowPlayingBridge.update(nowPlaying, state: selectedPlayer?.state ?? .idle)
        scheduleExpiryRefresh()
    }

    /// Re-renders when the next unconfirmed prediction lapses, so the UI falls back to reality.
    private func scheduleExpiryRefresh() {
        expiryRefresh?.cancel()
        guard let next = optimistic.nextExpiry else { return }
        expiryRefresh = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(next.timeIntervalSinceNow, 0) + 0.05))
            guard !Task.isCancelled else { return }
            self?.refresh()
        }
    }

    // MARK: - Lists

    /// Fetches `key` in the background; views show the cached copy meanwhile.
    func refreshList(_ key: ListKey) {
        guard let backend else { return }
        library.refresh(key) {
            switch key {
            case .section(let section): try await backend.library(section)
            case .children(let item): try await backend.children(of: item)
            case .search(let query): try await backend.search(query)
            }
        }
    }

    /// Reloads the queue window for the selected player, keeping the old list on screen.
    func refreshQueue() {
        guard let backend, let id = selectedPlayer?.id else { return }
        if queueOwner != id {
            queueOwner = id
            queueEntries = nil
        }
        guard !queueLoading else { return queueReloadPending = true }
        queueLoading = true
        Task { [weak self] in
            let entries = try? await backend.queueItems(player: id)
            guard let self else { return }
            queueLoading = false
            if queueOwner == id { queueEntries = entries ?? queueEntries ?? [] }
            if queueReloadPending {
                queueReloadPending = false
                refreshQueue()
            }
        }
    }

    // MARK: - Playback

    func send(_ cmd: PlayerCommand) {
        guard let id = selectedPlayer?.id else { return }
        send(cmd, to: id)
    }

    func send(_ cmd: PlayerCommand, to playerId: String) {
        guard let backend else { return }
        if let player = players.first(where: { $0.id == playerId }) {
            predict(cmd, on: player, backend: backend)
            refresh()
        }
        Task {
            do {
                try await backend.command(cmd, player: playerId)
            } catch {
                optimistic.discard(cmd, on: playerId)
                if case .next = cmd { optimistic.track[playerId] = nil }
                if case .seek = cmd { optimistic.seek[playerId] = nil }
                refresh()
                toast = error.localizedDescription
            }
        }
    }

    private func predict(_ cmd: PlayerCommand, on player: Player, backend: MusicBackend) {
        switch cmd {
        case .next:
            if let upcoming = backend.upcoming(for: player.id) {
                optimistic.predictTrack(upcoming, on: player, replacing: backend.nowPlaying(for: player.id)?.title)
            }
        case .seek(let position):
            optimistic.predictSeek(position, on: player.id)
        default:
            optimistic.predict(cmd, on: player, queue: optimistic.apply(to: backend.queueState(for: player.id), player: player.id))
        }
    }

    func play(_ item: MediaItem, mode: EnqueueMode = .play) {
        guard let player = selectedPlayer, let backend else {
            toast = L("No speaker is online")
            return
        }
        if mode == .play || mode == .replace {
            let predicted = NowPlaying(
                title: item.name, artist: item.subtitle, album: nil, imageURL: item.imageURL, duration: nil,
                elapsed: 0, elapsedAt: .now, uri: item.isContainer ? nil : item.uri,
                favorite: item.isContainer ? nil : item.favorite
            )
            optimistic.predictTrack(predicted, on: player, replacing: backend.nowPlaying(for: player.id)?.title)
            refresh()
        }
        Task {
            do {
                try await backend.play(item, on: player.id, mode: mode)
                switch mode {
                case .next: notice = L("Playing next: %@", item.name)
                case .add: notice = L("Added to queue: %@", item.name)
                case .play, .replace: break
                }
            } catch {
                optimistic.track[player.id] = nil
                refresh()
                toast = error.localizedDescription
            }
        }
    }

    func playQueueIndex(_ index: Int) {
        guard let id = selectedPlayer?.id else { return }
        run { try await $0.playQueueIndex(index, player: id) }
    }

    // MARK: - Likes

    func toggleFavoriteCurrent() {
        guard let id = selectedPlayer?.id, let backend else { return }
        let liked = !(nowPlaying?.favorite ?? false)
        optimistic.predictFavorite(liked, on: id)
        refresh()
        Task {
            do {
                try await backend.favoriteCurrent(player: id)
            } catch {
                optimistic.favorite[id] = nil
                refresh()
                toast = error.localizedDescription
            }
        }
    }

    /// Likes/unlikes `item`, updating cached lists (and the current track's heart) immediately.
    func setFavorite(_ item: MediaItem, _ favorite: Bool) {
        guard let backend else { return }
        library.applyFavorite(item, favorite)
        if let player = selectedPlayer, nowPlaying?.uri == item.uri {
            optimistic.predictFavorite(favorite, on: player.id)
            refresh()
        }
        Task {
            do {
                try await backend.setFavorite(item, favorite)
            } catch {
                library.applyFavorite(item, !favorite)
                toast = error.localizedDescription
            }
        }
    }

    // MARK: - Speakers and volume

    func group(_ child: String) {
        guard let target = selectedPlayer?.id else { return }
        run { try await $0.group(child, into: target) }
    }

    func ungroup(_ player: String) {
        run { try await $0.ungroup(player) }
    }

    func showVolumeReadout(_ level: Int) {
        volumeReadout = level
        readoutClear?.cancel()
        readoutClear = Task {
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            volumeReadout = nil
        }
    }

    /// Changes the selected player's volume (group volume when it leads a group).
    func nudgeVolume(_ delta: Int) {
        guard let p = selectedPlayer, let current = p.volumeLevel else { return }
        let target = min(max(current + delta, 0), 100)
        send(p.isGroupLeader ? .groupVolume(target) : .volume(target))
        showVolumeReadout(target)
    }

    // MARK: - Mac speaker

    func updateLocalPlayer() {
        guard settings.localPlayerEnabled, case .direct(let maURL, let local) = route else {
            stopLocalPlayer()
            return
        }
        if local {
            relay?.stop()
            relay = nil
            if let server = LocalPlayer.serverURL(forMA: maURL) {
                localPlayer.start(path: settings.sendspinPath, name: settings.localPlayerName, server: server)
            }
            return
        }
        // Away from home: tunnel Sendspin through MA's authenticated /sendspin proxy.
        guard let upstream = SendspinRelay.upstreamURL(forMA: maURL) else { return }
        if let relay, relay.upstream == upstream, let local = relay.localURL {
            localPlayer.start(path: settings.sendspinPath, name: settings.localPlayerName, server: local)
            return
        }
        relay?.stop()
        let newRelay = SendspinRelay(upstream: upstream, token: settings.maToken)
        relay = newRelay
        Task {
            do {
                try await newRelay.start()
                guard relay === newRelay, let local = newRelay.localURL else { return }
                localPlayer.start(path: settings.sendspinPath, name: settings.localPlayerName, server: local)
            } catch {
                toast = L("Couldn't start the Mac speaker: %@", error.localizedDescription)
            }
        }
    }

    private func stopLocalPlayer() {
        localPlayer.stop()
        relay?.stop()
        relay = nil
    }

    func shutdown() {
        stopLocalPlayer()
        backend?.disconnect()
    }

    // MARK: - Shortcuts

    /// Global shortcut table; also shown in Settings.
    var hotKeyBindings: [HotKeys.Binding] {
        let m = HotKeys.modifiers
        return [
            .init(keyCode: kVK_Space, modifiers: m, label: "Space  Play / pause") { [weak self] in self?.send(.playPause) },
            .init(keyCode: kVK_RightArrow, modifiers: m, label: "→  Next") { [weak self] in self?.send(.next) },
            .init(keyCode: kVK_LeftArrow, modifiers: m, label: "←  Previous") { [weak self] in self?.send(.previous) },
            .init(keyCode: kVK_UpArrow, modifiers: m, label: "↑  Volume up") { [weak self] in self?.nudgeVolume(5) },
            .init(keyCode: kVK_DownArrow, modifiers: m, label: "↓  Volume down") { [weak self] in self?.nudgeVolume(-5) },
            .init(keyCode: kVK_ANSI_L, modifiers: m, label: "L  Like / unlike") { [weak self] in self?.toggleFavoriteCurrent() },
        ]
    }

    func updateHotKeys() {
        if settings.hotKeysEnabled { hotKeys.register(hotKeyBindings) } else { hotKeys.unregister() }
    }

    // MARK: - Helpers

    private func run(_ op: @escaping (MusicBackend) async throws -> Void) {
        guard let backend else { return }
        Task {
            do { try await op(backend) } catch { toast = error.localizedDescription }
        }
    }
}
