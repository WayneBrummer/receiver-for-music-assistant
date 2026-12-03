import CoreLocation
import CoreWLAN
import SwiftUI

/// Settings window: General, Connection, Speaker and Appearance tabs. Everything applies as
/// you change it; connection edits trigger a reconnect after a short pause.
struct SettingsView: View {
    @Environment(Store.self) private var store

    enum Pane: String, CaseIterable {
        case general, connection, speaker, appearance, stats
    }

    @ViewState private var pane: Pane = .connection

    var body: some View {
        TabView(selection: $pane) {
            GeneralSettings()
                .tabItem { Label(L("General"), systemImage: "gearshape") }
                .tag(Pane.general)
            ConnectionSettings()
                .tabItem { Label(L("Connection"), systemImage: "network") }
                .tag(Pane.connection)
            SpeakerSettings()
                .tabItem { Label(L("Speaker"), systemImage: "hifispeaker") }
                .tag(Pane.speaker)
            AppearanceSettings()
                .tabItem { Label(L("Appearance"), systemImage: "paintpalette") }
                .tag(Pane.appearance)
            StatsSettings()
                .tabItem { Label(L("Stats"), systemImage: "chart.bar.xaxis") }
                .tag(Pane.stats)
        }
        .frame(width: 520)
        .environment(\.locale, Localizer.locale)
        // Translations are read from a global; rebuild when the language changes.
        .id(store.settings.language)
    }
}

// MARK: - General

struct GeneralSettings: View {
    @Environment(Store.self) private var store
    @ViewState private var launchAtLogin = false

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Picker(L("Language"), selection: $settings.language) {
                    ForEach(AppLanguage.choices) { Text($0.title).tag($0) }
                }
                Toggle(L("Open Receiver when you log in"), isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { settings.launchAtLogin = launchAtLogin }
            } footer: {
                Text(L("Receiver follows your Mac's language unless you choose one here."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle(L("Keyboard shortcuts in every app"), isOn: $settings.hotKeysEnabled)
                    .onChange(of: settings.hotKeysEnabled) { store.updateHotKeys() }
                ForEach(shortcuts, id: \.keys) { shortcut in
                    LabeledContent(L(shortcut.action)) {
                        HStack(spacing: 3) {
                            ForEach(["⌃", "⌥"] + shortcut.keys, id: \.self) { KeyCap($0) }
                        }
                    }
                    .opacity(settings.hotKeysEnabled ? 1 : 0.4)
                }
            } header: {
                Text(L("Shortcuts"))
            } footer: {
                Text(L("Media keys (⏮ ⏯ ⏭) also work while Receiver is the Now Playing app."))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section(L("About")) {
                LabeledContent(L("Version"), value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")
                LabeledContent(L("Source code")) {
                    Link(L("github.com/WayneBrummer/receiver-for-music-assistant"),
                         destination: URL(string: "https://github.com/WayneBrummer/receiver-for-music-assistant")!)
                }
                LabeledContent(L("License"), value: "MIT")
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { launchAtLogin = settings.launchAtLogin }
    }

    private var shortcuts: [(action: String, keys: [String])] {
        [("Play or pause", ["Space"]), ("Next track", ["→"]), ("Previous track", ["←"]),
         ("Volume up", ["↑"]), ("Volume down", ["↓"]), ("Like or unlike", ["L"])]
    }
}

private struct KeyCap: View {
    let label: String
    init(_ label: String) { self.label = label }

    var body: some View {
        Text(L(label))
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 6)
            .frame(minWidth: 22, minHeight: 20)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.separator))
    }
}

// MARK: - Connection

struct ConnectionSettings: View {
    @Environment(Store.self) private var store
    @ViewState private var applyTask: Task<Void, Never>?
    @ViewState private var secretCopied = false

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                ConnectionBanner()
            }

            Section {
                AddressField(title: L("Address"), text: $settings.maURL, prompt: L("http://192.168.1.10:8095"),
                             unreachableNote: L("Not reachable from this network. That's expected when you're away."))
                SecretField(title: L("Token"), text: $settings.maToken, prompt: L("Paste a Music Assistant token"))
            } header: {
                Text(L("Music Assistant at home"))
            } footer: {
                Text(L("Create a token in Music Assistant under Settings → Profile → Tokens."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                WiFiList(names: $settings.homeSSIDs)
            } header: {
                Text(L("Home Wi-Fi"))
            } footer: {
                Text(L("Optional. On these networks Receiver connects to the home address straight away."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                AddressField(title: L("Public address"), text: $settings.maPublicURL, prompt: L("https://ma.example.com"),
                             secret: settings.maGateSecret, timeout: 4,
                             unreachableNote: L("Not reachable. Check the address, and the header secret if your proxy needs one."))
                SecretField(title: L("Header secret"), text: $settings.maGateSecret, prompt: L("Optional"))
                HStack {
                    Button(settings.maGateSecret.isEmpty ? L("Generate secret") : L("Copy secret")) {
                        if settings.maGateSecret.isEmpty { settings.maGateSecret = ProxyGate.generateSecret() }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(settings.maGateSecret, forType: .string)
                        secretCopied = true
                    }
                    if secretCopied {
                        Label(L("Copied"), systemImage: "checkmark").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Link(L("Proxy setup guide"),
                         destination: URL(string: "https://github.com/WayneBrummer/receiver-for-music-assistant#set-up")!)
                        .font(.caption)
                }
            } header: {
                Text(L("Away from home"))
            } footer: {
                Text(L("Music Assistant behind your reverse proxy. Uses the token above. The secret is sent as %@, only to this address.", ProxyGate.headerName))
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                AddressField(title: L("Address"), text: $settings.haURL, prompt: L("https://ha.example.com"), timeout: 4,
                             unreachableNote: L("Not reachable."), probe: .homeAssistant)
                SecretField(title: L("Token"), text: $settings.haToken, prompt: L("Long-lived access token"))
                if !settings.haToken.isEmpty, settings.haToken == settings.maToken {
                    Label(L("This is the Music Assistant token. Home Assistant needs its own: Profile → Security → Long-lived access tokens."),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text(L("Home Assistant fallback"))
            } footer: {
                Text(L("Optional. Used when Music Assistant can't be reached, with fewer features."))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 620)
        .onChange(of: fingerprint) { scheduleReconnect() }
    }

    /// Any change to these reconnects (after a pause, so typing doesn't reconnect per keystroke).
    private var fingerprint: [String] {
        let s = store.settings
        return [s.maURL, s.maToken, s.homeSSIDs, s.maPublicURL, s.maGateSecret, s.haURL, s.haToken]
    }

    private func scheduleReconnect() {
        applyTask?.cancel()
        applyTask = Task {
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            store.reconnect(force: true)
        }
    }
}

/// Current connection, in words, with a way to retry.
private struct ConnectionBanner: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            icon.font(.system(size: 22)).frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
            }
            Spacer()
            Button(L("Reconnect")) { store.reconnect(force: true) }
                .disabled(store.status == .connecting)
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var icon: some View {
        switch store.status {
        case .connecting: ProgressView().controlSize(.small)
        case .connected: Image(systemName: store.isLocal ? "house.fill" : store.isDirect ? "globe" : "arrow.triangle.branch")
            .foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.octagon.fill").foregroundStyle(.red)
        case .notConfigured: Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
        }
    }

    private var title: String {
        switch store.status {
        case .connecting: L("Connecting…")
        case .connected: store.isLocal ? L("Connected at home") : store.isDirect ? L("Connected over the internet") : L("Connected via Home Assistant")
        case .failed: L("Not connected")
        case .notConfigured: L("Not set up yet")
        }
    }

    private var detail: String {
        switch store.status {
        case .connecting: L("Trying your home address, then the public address.")
        case .connected(let label): store.isDirect || store.isLocal ? label : L("%@. Some features need a direct connection.", label)
        case .failed(let message): message
        case .notConfigured: L("Enter your Music Assistant address and token below.")
        }
    }
}

/// URL field that checks the address as you type and shows whether it answers.
private struct AddressField: View {
    enum Probe { case musicAssistant, homeAssistant }

    let title: String
    @Binding var text: String
    let prompt: String
    var secret = ""
    var timeout: Double = 1.5
    let unreachableNote: String
    var probe: Probe = .musicAssistant

    private enum Check: Equatable { case idle, checking, ok, invalid, unreachable }
    @ViewState private var check: Check = .idle

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(title) {
                HStack(spacing: 6) {
                    TextField(title, text: $text, prompt: Text(prompt))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.leading)
                    status.frame(width: 16)
                }
            }
            if let note {
                Text(note).font(.caption).foregroundStyle(check == .ok ? .green : .orange)
            }
        }
        .task(id: "\(text)|\(secret)") { await run() }
    }

    @ViewBuilder private var status: some View {
        switch check {
        case .idle: EmptyView()
        case .checking: ProgressView().controlSize(.small)
        case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .invalid, .unreachable: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
        }
    }

    private var note: String? {
        switch check {
        case .ok: L("Reachable")
        case .invalid: L("Enter a full address starting with http:// or https://")
        case .unreachable: unreachableNote
        case .idle, .checking: nil
        }
    }

    private func run() async {
        let value = text.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return check = .idle }
        guard let url = URL(string: value), url.scheme == "http" || url.scheme == "https", url.host() != nil else {
            return check = .invalid
        }
        try? await Task.sleep(for: .milliseconds(600))  // wait for typing to pause
        guard !Task.isCancelled else { return }
        check = .checking
        let reachable: Bool
        switch probe {
        case .musicAssistant:
            if !secret.isEmpty { ProxyGate.configure(publicURL: url, secret: secret) }
            reachable = await NetworkRouter.probe(url, timeout: timeout)
        case .homeAssistant:
            reachable = await Self.homeAssistantAnswers(url, timeout: timeout)
        }
        guard !Task.isCancelled else { return }
        check = reachable ? .ok : .unreachable
    }

    /// Home Assistant's API answers 401 without a token, which still proves the address is right.
    private static func homeAssistantAnswers(_ base: URL, timeout: Double) async -> Bool {
        var req = URLRequest(url: base.appending(path: "api/"))
        req.timeoutInterval = timeout
        guard let (_, resp) = try? await URLSession.shared.data(for: req),
              let code = (resp as? HTTPURLResponse)?.statusCode
        else { return false }
        return code == 200 || code == 401
    }
}

/// Token field with a show/hide toggle.
private struct SecretField: View {
    let title: String
    @Binding var text: String
    let prompt: String
    @ViewState private var revealed = false

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 6) {
                Group {
                    if revealed {
                        TextField(title, text: $text, prompt: Text(prompt))
                    } else {
                        SecureField(title, text: $text, prompt: Text(prompt))
                    }
                }
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                Button { revealed.toggle() } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye").frame(width: 16)
                }
                .buttonStyle(.borderless)
                .help(revealed ? L("Hide") : L("Show"))
            }
        }
    }
}

/// Home Wi-Fi names as removable chips, plus "add the network I'm on".
private struct WiFiList: View {
    @Binding var names: String
    @ViewState private var current: String?
    @ViewState private var locationStatus = CLLocationManager().authorizationStatus
    private let location = CLLocationManager()

    private var list: [String] {
        names.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if list.isEmpty {
                Text(L("No networks added")).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(list, id: \.self) { name in
                        HStack(spacing: 4) {
                            Image(systemName: "wifi").font(.caption)
                            Text(name)
                            Button { remove(name) } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                                .help(L("Remove %@", name))
                        }
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.quaternary, in: Capsule())
                    }
                }
            }
            HStack {
                if let current, !list.contains(current) {
                    Button(L("Add “%@”", current)) { add(current) }
                } else if current == nil, locationStatus != .authorizedAlways {
                    Button(L("Allow Receiver to see the Wi-Fi name")) {
                        location.requestWhenInUseAuthorization()
                    }
                    .help("macOS only shares the Wi-Fi name with apps that have Location access. Without it, Receiver checks the home address instead.")
                }
                Spacer()
            }
        }
        .task {
            // Location permission arrives asynchronously; poll briefly while the pane is open.
            while !Task.isCancelled {
                current = CWWiFiClient.shared().interface()?.ssid()
                locationStatus = location.authorizationStatus
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func add(_ name: String) { names = (list + [name]).joined(separator: ", ") }
    private func remove(_ name: String) { names = list.filter { $0 != name }.joined(separator: ", ") }
}

/// Wraps children onto new lines, like tags.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Speaker

struct SpeakerSettings: View {
    @Environment(Store.self) private var store
    @ViewState private var installed = true
    @ViewState private var copied = false
    @ViewState private var nameApply: Task<Void, Never>?

    private let installCommand = "brew install uv && uv tool install sendspin"

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                Toggle(L("Play on this Mac"), isOn: $settings.localPlayerEnabled)
                    .onChange(of: settings.localPlayerEnabled) { store.updateLocalPlayer() }
                LabeledContent(L("Status")) { statusView }
                TextField(L("Speaker name"), text: $settings.localPlayerName, prompt: Text(L("MacBook")))
                    .onChange(of: settings.localPlayerName) {
                        nameApply?.cancel()
                        nameApply = Task {
                            try? await Task.sleep(for: .seconds(1))
                            guard !Task.isCancelled else { return }
                            store.updateLocalPlayer()
                        }
                    }
            } footer: {
                Text(L("Your Mac shows up as a Music Assistant speaker and plays through the current macOS output: speakers, AirPlay or Bluetooth."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            if !installed {
                Section(L("Install the player")) {
                    Text(L("Receiver uses the official Sendspin player. Install it once in Terminal:"))
                        .font(.callout)
                    HStack {
                        Text(installCommand)
                            .font(.system(.callout, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                        Button(copied ? L("Copied") : L("Copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(installCommand, forType: .string)
                            copied = true
                        }
                    }
                    Button(L("Check again")) { locate() }
                }
            }

            Section(L("Advanced")) {
                LabeledContent(L("Player location")) {
                    HStack {
                        TextField(L("Player location"), text: $settings.sendspinPath)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.leading)
                            .truncationMode(.head)
                        Button(L("Find")) { locate() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear { locate() }
    }

    @ViewBuilder private var statusView: some View {
        let s = store.settings
        HStack(spacing: 6) {
            if !s.localPlayerEnabled {
                Text(L("Off")).foregroundStyle(.secondary)
            } else if let error = store.localPlayerError, store.localPlayerStatus == .stopped {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text(error).foregroundStyle(.secondary)
            } else {
                switch store.localPlayerStatus {
                case .stopped:
                    Text(store.isDirect ? L("Starting…") : L("Waits for a direct Music Assistant connection"))
                        .foregroundStyle(.secondary)
                case .connecting:
                    ProgressView().controlSize(.small)
                    Text(L("Connecting to Music Assistant…"))
                case .connected, .buffering, .playing:
                    Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.green)
                    Text(store.localPlayerStatus == .playing ? L("Playing on %@", store.localOutputDevice ?? L("this Mac"))
                         : L("Ready on %@", store.localOutputDevice ?? L("this Mac")))
                }
            }
        }
        .lineLimit(2)
    }

    /// Uses the configured path if it works, else the first install found in the usual places.
    private func locate() {
        let s = store.settings
        if !FileManager.default.isExecutableFile(atPath: s.sendspinPath), let found = LocalPlayer.findSendspin() {
            s.sendspinPath = found
            store.updateLocalPlayer()
        }
        installed = FileManager.default.isExecutableFile(atPath: s.sendspinPath)
    }
}

// MARK: - Appearance

struct AppearanceSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(Theme.all) { theme in
                        ThemeCard(theme: theme, selected: settings.themeID == theme.id) {
                            settings.themeID = theme.id
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(L("Theme"))
            } footer: {
                Text(themeDescription(settings.themeID)).font(.caption).foregroundStyle(.secondary)
            }
            Section(L("Tooltips")) {
                Picker(L("Tooltips"), selection: $settings.tooltipStyle) {
                    ForEach(TooltipStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                TooltipPreview(style: settings.tooltipStyle)
                    // Tokens come from `Theme.current`; rebuild the preview when the theme changes.
                    .id(settings.themeID)
            }
        }
        .formStyle(.grouped)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.default, value: settings.themeID)
    }

    private func themeDescription(_ id: Theme.ID) -> String {
        switch id {
        case .receiver: L("Graphite faceplate with an amber glowing display.")
        case .mac: L("Native look: system materials and your accent colour. Follows light and dark mode.")
        case .tokyoNight: L("Omarchy's Tokyo Night colours with CaskaydiaMono.")
        case .classicAmp: L("Late-90s desktop player, inspired by classic Winamp: green LCD on gunmetal.")
        }
    }
}
