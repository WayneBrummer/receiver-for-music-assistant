import AppKit
import MediaPlayer

/// Publishes MA playback to macOS Now Playing (Control Center) and routes media keys back.
@MainActor
final class NowPlayingBridge {
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?
    var handler: ((PlayerCommand) -> Void)?
    /// Current MA playback state, so explicit play/pause commands don't toggle the wrong way.
    var isPlaying: () -> Bool = { false }

    init() {
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.send(.playPause) ?? .commandFailed }
        center.playCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            return self.isPlaying() ? .success : self.send(.playPause)
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            return self.isPlaying() ? self.send(.playPause) : .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.send(.next) ?? .commandFailed }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.send(.previous) ?? .commandFailed }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            return self?.send(.seek(e.positionTime)) ?? .commandFailed
        }
    }

    private func send(_ cmd: PlayerCommand) -> MPRemoteCommandHandlerStatus {
        guard let handler else { return .noActionableNowPlayingItem }
        handler(cmd)
        return .success
    }

    func update(_ np: NowPlaying?, state: PlaybackState) {
        let center = MPNowPlayingInfoCenter.default()
        guard let np else {
            center.nowPlayingInfo = nil
            center.playbackState = .stopped
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: np.title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: np.position(playing: state == .playing),
            MPNowPlayingInfoPropertyPlaybackRate: state == .playing ? 1.0 : 0.0,
        ]
        if let artist = np.artist { info[MPMediaItemPropertyArtist] = artist }
        if let album = np.album { info[MPMediaItemPropertyAlbumTitle] = album }
        if let duration = np.duration, duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let artwork, artworkURL == np.imageURL { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = state == .playing ? .playing : .paused

        if np.imageURL != artworkURL {
            artworkURL = np.imageURL
            artwork = nil
            if let url = np.imageURL { Task { await loadArtwork(url) } }
        }
    }

    private func loadArtwork(_ url: URL) async {
        guard let image = await ImageLoader.shared.load(url), url == artworkURL else { return }
        let art = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        artwork = art
        var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
        info[MPMediaItemPropertyArtwork] = art
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
