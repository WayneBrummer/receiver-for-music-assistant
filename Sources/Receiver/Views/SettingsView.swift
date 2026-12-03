import CoreLocation
import SwiftUI

struct SettingsView: View {
    @Environment(Store.self) private var store
    @ViewState private var launchAtLogin = false
    @ViewState private var probeResult: String?
    @ViewState private var publicProbeResult: String?
    @ViewState private var secretCopied = false
    private let location = CLLocationManager()

    var body: some View {
        @Bindable var settings = store.settings
        Form {
            Section("Home (direct Music Assistant)") {
                TextField("MA URL", text: $settings.maURL, prompt: Text("http://192.168.1.10:8095"))
                SecureField("MA token", text: $settings.maToken, prompt: Text("MA → Settings → Profile → Tokens"))
                TextField("Home Wi-Fi SSIDs", text: $settings.homeSSIDs, prompt: Text("MyWifi, MyWifi-5G"))
                HStack {
                    Button("Test") {
                        Task {
                            guard let url = URL(string: settings.maURL) else { return probeResult = "Invalid URL" }
                            probeResult = await NetworkRouter.probe(url) ? "✓ Reachable" : "✗ Not reachable from here"
                        }
                    }
                    Button("Allow Wi-Fi name detection") { location.requestWhenInUseAuthorization() }
                        .help("macOS only reveals the Wi-Fi name to apps with Location access. Without it, the app falls back to probing the MA URL.")
                    if let probeResult { Text(probeResult).font(.caption) }
                }
            }
            Section("Away (Music Assistant public URL)") {
                TextField("MA public URL", text: $settings.maPublicURL, prompt: Text("https://ma.example.com"))
                Text("Used when you're not at home. Gives the full feature set and lets this Mac play away from home. Uses the MA token above.")
                    .font(.caption).foregroundStyle(.secondary)
                SecureField("Proxy header secret", text: $settings.maGateSecret, prompt: Text("Sent as \(ProxyGate.headerName)"))
                HStack {
                    Button(settings.maGateSecret.isEmpty ? "Generate secret" : "Copy secret") {
                        if settings.maGateSecret.isEmpty { settings.maGateSecret = ProxyGate.generateSecret() }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(settings.maGateSecret, forType: .string)
                        secretCopied = true
                    }
                    if secretCopied {
                        Text("Copied. Paste it as the \(ProxyGate.headerName) value in your proxy's header auth.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button("Test public URL") {
                        Task {
                            guard let url = URL(string: settings.maPublicURL) else { return publicProbeResult = "Invalid URL" }
                            ProxyGate.configure(publicURL: url, secret: settings.maGateSecret)
                            publicProbeResult = await NetworkRouter.probe(url, timeout: 4) ? "✓ Reachable" : "✗ Not reachable"
                        }
                    }
                    if let publicProbeResult { Text(publicProbeResult).font(.caption) }
                }
            }
            Section("Fallback (via Home Assistant)") {
                TextField("HA URL", text: $settings.haURL, prompt: Text("https://ha.example.com"))
                SecureField("HA long-lived token", text: $settings.haToken, prompt: Text("HA → Profile → Security"))
                if !settings.haToken.isEmpty, settings.haToken == settings.maToken {
                    Text("This is the same as the MA token. Home Assistant needs its own long-lived token.")
                        .font(.caption).foregroundStyle(.red)
                }
            }
            Section("This Mac as a speaker") {
                Toggle("Play on this Mac (Sendspin)", isOn: $settings.localPlayerEnabled)
                TextField("Speaker name", text: $settings.localPlayerName)
                TextField("sendspin path", text: $settings.sendspinPath)
                if let err = store.localPlayerError { Text(err).font(.caption).foregroundStyle(.red) }
            }
            Section("Appearance") {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(Theme.all) { theme in
                        ThemeCard(theme: theme, selected: settings.themeID == theme.id) {
                            settings.themeID = theme.id
                        }
                    }
                }
                .padding(.vertical, 4)
                Text(themeDescription(settings.themeID)).font(.caption).foregroundStyle(.secondary)
                Picker("Tooltips", selection: $settings.tooltipStyle) {
                    ForEach(TooltipStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TooltipPreview(style: settings.tooltipStyle)
                    // Tokens come from `Theme.current`; rebuild the preview when the theme changes.
                    .id(settings.themeID)
            }
            Section("Keyboard shortcuts") {
                Toggle("Global shortcuts (work in any app)", isOn: $settings.hotKeysEnabled)
                    .onChange(of: settings.hotKeysEnabled) { store.updateHotKeys() }
                if settings.hotKeysEnabled {
                    ForEach(store.hotKeyBindings, id: \.label) { b in
                        Text("\(HotKeys.modifierSymbols) \(b.label)").font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                Text("Media keys (⏯ ⏭ ⏮) also work while MA is the Now Playing app.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Launch at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { settings.launchAtLogin = launchAtLogin }
                HStack {
                    Button("Save & reconnect") {
                        store.updateLocalPlayer()
                        store.reconnect(force: true)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(store.status == .connecting)
                    ConnectionStatusView(status: store.status)
                }
            }
        }
        .formStyle(.grouped)
        .animation(.default, value: settings.themeID)
        .frame(width: 480)
        .onAppear { launchAtLogin = settings.launchAtLogin }
    }

    private func themeDescription(_ id: Theme.ID) -> String {
        switch id {
        case .receiver: "Graphite faceplate with an amber glowing display."
        case .mac: "Native look: system materials and your accent colour. Follows light and dark mode."
        case .tokyoNight: "Omarchy's Tokyo Night colours with CaskaydiaMono."
        case .classicAmp: "Late-90s desktop player, inspired by classic Winamp: green LCD on gunmetal."
        }
    }
}

struct ConnectionStatusView: View {
    let status: Store.Status

    var body: some View {
        HStack(spacing: 6) {
            switch status {
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Connecting…").foregroundStyle(.secondary)
            case .connected(let label):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Connected · \(label)")
            case .failed(let message):
                Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                Text(message).foregroundStyle(.red)
            case .notConfigured:
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Text("Enter an MA or HA token")
            }
        }
        .font(.caption)
        .lineLimit(2)
        .textSelection(.enabled)
    }
}
