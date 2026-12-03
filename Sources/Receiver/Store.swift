import AppKit
import Carbon.HIToolbox
import Foundation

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
    private(set) var status: Status = .connecting
    private(set) var players: [Player] = []
    private(set) var queueRevision = 0
    /// Neutral confirmation (e.g. "Added to queue"); `toast` is for errors.
    var notice: String?
    /// Click results shown before the server confirms them; see `Optimistic`.
    private var optimistic = Optimistic()
    private var expiryRefresh: Task<Void, Never>?
    private(set) var capabilities = BackendCapabilities(favoriteAnyItem: false, crossfade: false)
    private(set) var tick = Date()
    var toast: String?
    /// Volume shown in the display while the knob is turned; clears itself shortly after.
    private(set) var volumeReadout: Int?
    private var readoutClear: Task<Void, Never>?

    private var backend: MusicBackend?
    private var route: Route?
    private let router = NetworkRouter()
    private let nowPlayingBridge = NowPlayingBridge()
    private let localPlayer = LocalPlayer()
    private var relay: SendspinRelay?
    private let hotKeys = HotKeys()
    private let outputWatcher = OutputDeviceWatcher()
    /// Mirrors of the Mac player's state, so SwiftUI observes them.
    private(set) var localPlayerStatus: LocalPlayer.Status = .stopped
    private(set) var localOutputDevice: String?
    private var reconnectTask: Task<Void, Never>?
    private var ticker: Timer?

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

    // MARK: Derived state

    var selectedPlayer: Player? { choosePlayer(players, preferred: settings.selectedPlayerId) }
    var nowPlaying: NowPlaying? {
        selectedPlayer.flatMap { optimistic.apply(to: backend?.nowPlaying(for: $0.id), player: $0.id) }
    }
    var queueState: QueueState? {
        selectedPlayer.flatMap { optimistic.apply(to: backend?.queueState(for: $0.id), player: $0.id) }
    }
    var isDirect: Bool { if case .direct = route { true } else { false } }
    var isLocal: Bool { if case .direct(_, local: true) = route { true } else { false } }
    var localPlayerError: String? { localPlayer.lastError }

    /// Players that can join the selected player's group (excluding itself).
    var groupCandidates: [Player] {
        guard let sel = selectedPlayer else { return [] }
        return players.filter { $0.id != sel.id && $0.available && (sel.canGroupWith.isEmpty || sel.canGroupWith.contains($0.id)) }
    }

    // MARK: Connection

    /// `force` rebuilds the connection even if the route is unchanged (e.g. after editing a token).
    func reconnect(force: Bool = false) {
        reconnectTask?.cancel()
        if force { status = .connecting }
        ProxyGate.configure(publicURL: URL(string: settings.maPublicURL), secret: settings.maGateSecret)
        reconnectTask = Task {
            let newRoute = await router.resolve(settings: settings)
            guard !Task.isCancelled else { return }
            if !force, newRoute == route, backend != nil, case .connected = status { return }
            backend?.disconnect()
            backend = nil
            route = newRoute
            updateLocalPlayer()

            let b: MusicBackend
            switch newRoute {
            case .offline:
                status = settings.maToken.isEmpty && settings.haToken.isEmpty ? .notConfigured : .failed("Offline")
                players = []
                return
            case .direct(let url, _): b = MABackend(baseURL: url, token: settings.maToken)
            case .homeAssistant(let url): b = HABackend(baseURL: url, token: settings.haToken)
            }
            status = .connecting
            b.onUpdate = { [weak self] in self?.refresh() }
            b.onDisconnect = { [weak self] error in
                self?.status = .failed(error?.localizedDescription ?? "Disconnected")
                self?.backend = nil
                self?.scheduleRetry()
            }
            do {
                try await b.connect()
                guard !Task.isCancelled else { return b.disconnect() }
                backend = b
                capabilities = b.capabilities
                status = .connected(b.label)
                refresh()
            } catch {
                guard !Task.isCancelled else { return }
                b.disconnect()
                status = .failed(error.localizedDescription)
                scheduleRetry()
            }
        }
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
        Task {
            try? await Task.sleep(for: .seconds(10))
            if backend == nil { reconnect() }
        }
    }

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
                toast = "Couldn't start the Mac speaker: \(error.localizedDescription)"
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

    // MARK: Actions

    private func run(_ op: @escaping (MusicBackend) async throws -> Void) {
        guard let backend else { return }
        Task {
            do { try await op(backend) } catch { toast = error.localizedDescription }
        }
    }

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

    /// The selected player is this Mac's own Sendspin speaker.
    var selectedIsThisMac: Bool {
        settings.localPlayerEnabled && localPlayerStatus != .stopped && selectedPlayer?.name == settings.localPlayerName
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
        guard let p = selectedPlayer else { return }
        let current = p.volumeLevel
        guard let current else { return }
        let target = min(max(current + delta, 0), 100)
        send(p.isGroupLeader ? .groupVolume(target) : .volume(target))
        showVolumeReadout(target)
    }

    func send(_ cmd: PlayerCommand) {
        guard let id = selectedPlayer?.id else { return }
        send(cmd, to: id)
    }

    func send(_ cmd: PlayerCommand, to playerId: String) {
        guard let backend else { return }
        if let player = players.first(where: { $0.id == playerId }) {
            optimistic.predict(cmd, on: player, queue: optimistic.apply(to: backend.queueState(for: playerId), player: playerId))
            refresh()
        }
        Task {
            do {
                try await backend.command(cmd, player: playerId)
            } catch {
                optimistic.discard(cmd, on: playerId)
                refresh()
                toast = error.localizedDescription
            }
        }
    }

    func play(_ item: MediaItem, mode: EnqueueMode = .play) {
        guard let id = selectedPlayer?.id else {
            toast = "No speaker is online"
            return
        }
        run { [weak self] backend in
            try await backend.play(item, on: id, mode: mode)
            switch mode {
            case .next: self?.notice = "Playing next: \(item.name)"
            case .add: self?.notice = "Added to queue: \(item.name)"
            case .play, .replace: break
            }
        }
    }

    func toggleFavoriteCurrent() {
        guard let id = selectedPlayer?.id, let backend else { return }
        optimistic.predictFavorite(!(nowPlaying?.favorite ?? false), on: id)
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

    func setFavorite(_ item: MediaItem, _ favorite: Bool) async throws {
        guard let backend else { throw BackendError("Not connected") }
        try await backend.setFavorite(item, favorite)
    }

    func group(_ child: String) {
        guard let target = selectedPlayer?.id else { return }
        run { try await $0.group(child, into: target) }
    }

    func ungroup(_ player: String) {
        run { try await $0.ungroup(player) }
    }

    func playQueueIndex(_ index: Int) {
        guard let id = selectedPlayer?.id else { return }
        run { try await $0.playQueueIndex(index, player: id) }
    }

    func library(_ section: LibrarySection) async throws -> [MediaItem] {
        guard let backend else { throw BackendError("Not connected") }
        return try await backend.library(section)
    }

    func children(of item: MediaItem) async throws -> [MediaItem] {
        guard let backend else { throw BackendError("Not connected") }
        return try await backend.children(of: item)
    }

    func search(_ query: String) async throws -> [MediaItem] {
        guard let backend else { throw BackendError("Not connected") }
        return try await backend.search(query)
    }

    func queueItems() async throws -> [QueueEntry] {
        guard let backend, let id = selectedPlayer?.id else { return [] }
        return try await backend.queueItems(player: id)
    }
}
