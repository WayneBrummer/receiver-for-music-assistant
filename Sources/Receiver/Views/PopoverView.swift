import SwiftUI

struct PopoverView: View {
    @Environment(Store.self) private var store
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(spacing: 12) {
            header
            switch store.status {
            case .connected:
                if let player = store.selectedPlayer {
                    DisplayPanel(player: player)
                    TransportKeys(player: player)
                    ZoneRow(player: player)
                    BrowserView()
                } else {
                    placeholder(L("No speakers are online. Turn one on, or enable \"Play on this Mac\" in Settings."),
                                systemImage: "hifispeaker.slash")
                }
            case .connecting:
                DisplayGlass {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L("Connecting…")).font(HiFi.din(16)).foregroundStyle(HiFi.displayText).phosphorGlow()
                        Text(L("Looking for Music Assistant")).font(HiFi.din(12)).foregroundStyle(HiFi.displayTextDim)
                    }
                    .frame(height: 84, alignment: .topLeading)
                }
            case .failed(let msg):
                placeholder(msg, systemImage: "wifi.exclamationmark") {
                    Button(L("Try again")) { store.reconnect(force: true) }.buttonStyle(PillButtonStyle())
                }
            case .notConfigured:
                placeholder(L("Add your Music Assistant address and token to start."), systemImage: "music.note.house") {
                    Button(L("Open Settings")) { openSettingsWindow() }.buttonStyle(PillButtonStyle())
                }
            }
        }
        .padding(14)
        .frame(width: 340)
        .themedBackground(HiFi.theme)
        .foregroundStyle(HiFi.ivory)
        .themedColorScheme(HiFi.theme)
        .environment(\.tooltipStyle, store.settings.tooltipStyle)
        .overlayPreferenceValue(TipKey.self) { TooltipLayer(tips: $0) }
        .environment(\.locale, Localizer.locale)
        // Rebuild every view when the theme or language changes (both are read from globals).
        .id("\(store.settings.themeID.rawValue)-\(store.settings.language.code)")
        .overlay(alignment: .bottom) { toast }
        .overlay(alignment: .bottom) { notice }
    }

    private var header: some View {
        HStack(spacing: 8) {
            LED(on: store.isDirect, size: 5)
                .overlay(Circle().fill(statusTint).frame(width: 5, height: 5).opacity(store.isDirect ? 0 : 1))
            Text(statusLabel)
                .font(HiFi.din(12))
                .foregroundStyle(HiFi.ivoryMuted)
                .tip(store.isLocal ? L("Connected directly on your home network")
                      : store.isDirect ? L("Connected to Music Assistant over the internet")
                      : L("Connected through Home Assistant (some features unavailable)"))
            Spacer()
            IconButton(systemImage: "arrow.clockwise", help: L("Reconnect")) { store.reconnect(force: true) }
            IconButton(systemImage: "gearshape", help: L("Settings")) { openSettingsWindow() }
            IconButton(systemImage: "power", help: L("Quit")) { NSApp.terminate(nil) }
        }
    }

    /// Non-direct states get a plain coloured lamp; direct connections use the amber LED.
    private var statusTint: Color {
        switch store.status {
        case .connected: .blue
        case .connecting: .orange
        default: .red
        }
    }

    private var statusLabel: String {
        switch store.status {
        case .connected: store.isLocal ? L("Home") : store.isDirect ? L("Online") : L("Via Home Assistant")
        case .connecting: L("Connecting")
        case .failed: L("Offline")
        case .notConfigured: L("Not set up")
        }
    }

    private func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func placeholder(
        _ text: String, systemImage: String, @ViewBuilder action: () -> some View = { EmptyView() }
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(HiFi.ivoryMuted)
            Text(text)
                .font(.system(size: 12))
                .multilineTextAlignment(.center)
                .foregroundStyle(HiFi.ivoryMuted)
            action()
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    /// Confirmation in faceplate style (errors use the red `toast`).
    @ViewBuilder private var notice: some View {
        if let msg = store.notice, store.toast == nil {
            HStack(spacing: 8) {
                LED(on: true)
                Text(msg).lineLimit(1)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(HiFi.ivory)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(HiFi.rail, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
            .padding(12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .task(id: msg) {
                try? await Task.sleep(for: .seconds(2.5))
                withAnimation { store.notice = nil }
            }
        }
    }

    @ViewBuilder private var toast: some View {
        if let msg = store.toast {
            Label(msg, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(hex: 0x8C2F24), in: Capsule())
                .foregroundStyle(.white)
                .padding(12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: msg) {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { store.toast = nil }
                }
        }
    }
}

// MARK: - Display

/// The glowing display: cover, title, artist, a status line (output / volume), and progress.
/// Fixed height in every state, so the popover never resizes.
struct DisplayPanel: View {
    @Environment(Store.self) private var store
    let player: Player

    var body: some View {
        let np = store.nowPlaying
        let _ = store.tick
        let playing = player.state == .playing
        DisplayGlass {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    Artwork(url: np?.imageURL, size: 58, corner: 4)
                        .opacity(np == nil ? 0.5 : 0.95)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(np?.title ?? L("Nothing playing"))
                            .font(HiFi.din(16))
                            .foregroundStyle(HiFi.displayText)
                            .phosphorGlow()
                            .lineLimit(1)
                        Text(np?.artist ?? L("Choose a song or station below"))
                            .font(HiFi.din(12))
                            .foregroundStyle(HiFi.displayTextDim)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        statusLine
                    }
                    .frame(height: 58)
                }
                progress(np: np, playing: playing)
            }
        }
    }

    /// Bottom line of the display: volume while the knob turns, else where the sound goes.
    @ViewBuilder private var statusLine: some View {
        HStack(spacing: 6) {
            if let vol = store.volumeReadout {
                Text(L("Volume")).foregroundStyle(HiFi.displayTextDim)
                SegmentBar(fraction: Double(vol) / 100, segments: 14, height: 5)
                    .frame(width: 84)
                Text("\(vol)").foregroundStyle(HiFi.displayText).phosphorGlow()
            } else if store.selectedIsThisMac {
                switch store.localPlayerStatus {
                case .connecting, .stopped:
                    Text(L("Connecting this Mac…"))
                case .buffering where player.state == .playing:
                    Text(L("Buffering…"))
                case .buffering, .connected, .playing:
                    Image(systemName: outputIcon(store.localOutputDevice))
                    Text(store.localOutputDevice ?? L("This Mac"))
                }
            } else {
                let extra = player.groupMembers.filter { $0 != player.id }.count
                Image(systemName: extra > 0 ? "hifispeaker.2" : "hifispeaker")
                Text(extra > 0 ? "\(player.name) + \(extra)" : player.name)
            }
        }
        .font(HiFi.din(11))
        .foregroundStyle(HiFi.displayTextDim)
        .lineLimit(1)
    }

    @ViewBuilder private func progress(np: NowPlaying?, playing: Bool) -> some View {
        HStack(spacing: 8) {
            if let np, let duration = np.duration, duration > 0 {
                let pos = np.position(playing: playing)
                Text(formatTime(pos)).frame(width: 34, alignment: .leading)
                SegmentBar(fraction: pos / duration) { store.send(.seek($0 * duration)) }
                Text(formatTime(duration)).frame(width: 34, alignment: .trailing)
            } else {
                Text(np == nil ? "" : L("Live")).frame(width: 34, alignment: .leading)
                SegmentBar(fraction: np == nil ? 0 : 1)
                    .opacity(np == nil ? 1 : 0.45)
                Text("").frame(width: 34)
            }
        }
        .font(HiFi.din(11))
        .monospacedDigit()
        .foregroundStyle(HiFi.displayTextDim)
    }

    /// Icon for the Mac's output device; deliberately not a speaker/volume glyph for built-ins.
    private func outputIcon(_ device: String?) -> String {
        let name = (device ?? "").lowercased()
        if name.contains("airpods max") { return "airpodsmax" }
        if name.contains("airpods pro") { return "airpodspro" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("headphone") || name.contains("headset") { return "headphones" }
        if name.contains("airplay") || name.contains("tv") { return "airplayaudio" }
        return "laptopcomputer"
    }
}

// MARK: - Keys

struct TransportKeys: View {
    @Environment(Store.self) private var store
    let player: Player

    var body: some View {
        let q = store.queueState
        let liked = store.nowPlaying?.favorite == true
        let playing = player.state == .playing
        let boxy = HiFi.theme.cornerRadius < 4
        HStack(spacing: 0) {
            FaceplateKey(systemImage: liked ? "heart.fill" : "heart",
                         help: liked ? L("Remove from Liked") : L("Add to Liked")) { store.toggleFavoriteCurrent() }
            FaceplateKey(systemImage: "shuffle", led: q?.shuffle == true, help: L("Shuffle")) {
                store.send(.shuffle(!(q?.shuffle ?? false)))
            }
            Spacer()
            FaceplateKey(systemImage: "backward.fill", size: 15, help: L("Previous")) { store.send(.previous) }
            Button { store.send(.playPause) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(HiFi.ivory)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: boxy ? 52 : 46, height: boxy ? 34 : 46)
                    .background {
                        // Boxy themes get a bevelled rectangular key; others a round one.
                        let key = boxy
                            ? AnyShape(RoundedRectangle(cornerRadius: HiFi.theme.cornerRadius, style: .continuous))
                            : AnyShape(Circle())
                        key.fill(HiFi.rail)
                            .overlay(key.stroke(.white.opacity(boxy ? 0.18 : 0.08), lineWidth: 1))
                            .shadow(color: .black.opacity(0.45), radius: 3, y: 2)
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .padding(.horizontal, 6)
            .tip(playing ? L("Pause") : L("Play"))
            FaceplateKey(systemImage: "forward.fill", size: 15, help: L("Next")) { store.send(.next) }
            Spacer()
            FaceplateKey(systemImage: q?.repeatMode == "one" ? "repeat.1" : "repeat",
                         led: q.map { $0.repeatMode != "off" } ?? false, help: L("Repeat")) {
                store.send(.repeatMode(nextRepeat(q?.repeatMode)))
            }
            if store.capabilities.crossfade {
                FaceplateKey(systemImage: "arrow.triangle.merge", led: q?.crossfade == true, help: L("Crossfade")) {
                    store.send(.crossfade(!(q?.crossfade ?? false)))
                }
            } else {
                Color.clear.frame(width: 34, height: 34)
            }
        }
    }

    private func nextRepeat(_ mode: String?) -> String {
        switch mode { case "off": "all"; case "all": "one"; default: "off" }
    }
}

// MARK: - Zone (volume knob + speaker)

struct ZoneRow: View {
    @Environment(Store.self) private var store
    let player: Player
    @ViewState private var grouping = false

    var body: some View {
        let members = player.groupMembers.filter { $0 != player.id }
            .compactMap { id in store.players.first { $0.id == id } }
        let others = store.groupCandidates.filter { !player.groupMembers.contains($0.id) }

        VStack(spacing: 10) {
            HStack(spacing: 10) {
                VolumeKnob(level: player.volumeLevel) { store.showVolumeReadout($0) } onCommit: { v in
                    store.send(player.isGroupLeader ? .groupVolume(v) : .volume(v))
                    store.showVolumeReadout(v)
                }
                PlayerMenu(player: player, memberCount: members.count)
                Spacer(minLength: 0)
                FaceplateKey(systemImage: "hifispeaker.2", led: grouping, help: L("Group speakers")) {
                    grouping.toggle()
                }
            }

            if grouping {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(members) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(m.name).font(HiFi.din(12))
                                Spacer()
                                Button { store.ungroup(m.id) } label: {
                                    Image(systemName: "minus.circle").foregroundStyle(HiFi.ivoryMuted)
                                }
                                .buttonStyle(PressableStyle())
                                .tip(L("Remove %@ from the group", m.name))
                            }
                            VolumeSlider(value: m.volume) { store.send(.volume($0), to: m.id) }
                        }
                    }
                    if !others.isEmpty {
                        Text(L("Add a speaker"))
                            .font(HiFi.din(11))
                            .foregroundStyle(HiFi.ivoryMuted)
                            .padding(.top, members.isEmpty ? 0 : 4)
                        ForEach(others) { o in
                            Button { store.group(o.id) } label: {
                                HStack {
                                    Text(o.name)
                                    Spacer()
                                    Image(systemName: "plus.circle")
                                }
                                .font(.system(size: 11))
                                .foregroundStyle(HiFi.ivory)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    if members.isEmpty && others.isEmpty {
                        Text(L("No other speakers are online")).font(.system(size: 11)).foregroundStyle(HiFi.ivoryMuted)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.opacity(0.2), in: RoundedRectangle(cornerRadius: HiFi.theme.cornerRadius, style: .continuous))
            }
        }
    }
}

/// Speaker selector: the zone name in faceplate lettering; opens a menu of all players.
struct PlayerMenu: View {
    @Environment(Store.self) private var store
    let player: Player
    let memberCount: Int

    var body: some View {
        Menu {
            ForEach(store.players.filter { $0.syncedTo == nil }) { p in
                Button {
                    store.settings.selectedPlayerId = p.id
                } label: {
                    if p.id == player.id {
                        Label(p.name, systemImage: "checkmark")
                    } else if !p.available {
                        Label(L("%@ (offline)", p.name), systemImage: "hifispeaker.slash")
                    } else {
                        Label(p.name, systemImage: p.state == .playing ? "speaker.wave.2" : "hifispeaker")
                    }
                }
                .disabled(!p.available)
            }
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(player.name)
                        .font(HiFi.din(16))
                        .foregroundStyle(HiFi.ivory)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(HiFi.ivoryMuted)
                }
                Text(memberCount > 0 ? L("Grouped with %d more", memberCount) : L("Speaker"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(HiFi.ivoryMuted)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .fixedSize()
        .tip(L("Choose a speaker"))
    }
}

// MARK: - Building blocks

struct Artwork: View {
    let url: URL?
    var size: CGFloat
    var corner: CGFloat = 6

    var body: some View {
        RemoteImage(url: url) { image in
            image.resizable().aspectRatio(contentMode: .fill)
        } placeholder: {
            ZStack {
                LinearGradient(colors: [HiFi.ivory.opacity(0.12), HiFi.ivory.opacity(0.05)], startPoint: .top, endPoint: .bottom)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.35, weight: .light))
                    .foregroundStyle(HiFi.ivoryMuted)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

struct IconButton: View {
    let systemImage: String
    var help: String = ""
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 24, height: 24)
                .background(.white.opacity(hovering ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.secondary)
        .onTrackedHover { hovering = $0 }
        .tip(help)
    }
}

struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(.white.opacity(configuration.isPressed ? 0.25 : 0.14), in: Capsule())
    }
}

/// Press feedback for every button: shrinks and dims while held, springs back on release.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.6 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Thin capsule slider that thickens on hover/drag, Control Center style.
struct ThinSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    var tint: Color = .white
    let onChanged: (Double) -> Void
    let onEnded: (Double) -> Void
    @ViewState private var hovering = false
    @ViewState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let span = range.upperBound - range.lowerBound
            let fraction = span > 0 ? min(max((value - range.lowerBound) / span, 0), 1) : 0
            let active = hovering || dragging
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.18))
                Capsule().fill(tint.opacity(active ? 1 : 0.85))
                    .frame(width: max(geo.size.width * fraction, active ? 8 : 4))
            }
            .frame(height: active ? 8 : 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        dragging = true
                        onChanged(range.lowerBound + span * min(max(g.location.x / geo.size.width, 0), 1))
                    }
                    .onEnded { g in
                        dragging = false
                        onEnded(range.lowerBound + span * min(max(g.location.x / geo.size.width, 0), 1))
                    }
            )
            .onTrackedHover { hovering = $0 }
            .animation(.spring(response: 0.25), value: active)
        }
        .frame(height: 14)
    }
}

// MARK: - Now playing

struct VolumeSlider: View {
    let value: Int?
    let onCommit: (Int) -> Void
    @ViewState private var local: Double?

    var body: some View {
        let v = local ?? Double(value ?? 0)
        HStack(spacing: 8) {
            Image(systemName: v == 0 ? "speaker.slash.fill" : "speaker.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            ThinSlider(value: v, range: 0...100, onChanged: { local = $0 }) {
                onCommit(Int($0))
                local = nil
            }
            .disabled(value == nil)
            .opacity(value == nil ? 0.4 : 1)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
    }
}
