import Foundation
import ServiceManagement

/// Non-secret settings live in UserDefaults; tokens live in a user-only credentials file.
@MainActor
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard

    var maURL: String { didSet { defaults.set(maURL, forKey: "maURL") } }
    /// MA reachable from the internet (e.g. via a reverse proxy); used when not at home.
    var maPublicURL: String { didSet { defaults.set(maPublicURL, forKey: "maPublicURL") } }
    var haURL: String { didSet { defaults.set(haURL, forKey: "haURL") } }
    /// Comma-separated SSIDs treated as "home" (direct connection).
    var homeSSIDs: String { didSet { defaults.set(homeSSIDs, forKey: "homeSSIDs") } }
    var selectedPlayerId: String? { didSet { defaults.set(selectedPlayerId, forKey: "selectedPlayerId") } }
    var localPlayerEnabled: Bool { didSet { defaults.set(localPlayerEnabled, forKey: "localPlayerEnabled") } }
    var localPlayerName: String { didSet { defaults.set(localPlayerName, forKey: "localPlayerName") } }
    var sendspinPath: String { didSet { defaults.set(sendspinPath, forKey: "sendspinPath") } }
    var hotKeysEnabled: Bool { didSet { defaults.set(hotKeysEnabled, forKey: "hotKeysEnabled") } }
    var themeID: Theme.ID {
        didSet {
            defaults.set(themeID.rawValue, forKey: "theme")
            Theme.current = Theme.with(themeID)
        Localizer.use(language)
        }
    }
    /// Display language; `.system` follows macOS. Applied immediately (no relaunch needed).
    var language: AppLanguage {
        didSet {
            defaults.set(language.code, forKey: "language")
            Localizer.use(language)
        }
    }
    var tooltipStyle: TooltipStyle { didSet { defaults.set(tooltipStyle.rawValue, forKey: "tooltipStyle") } }

    private let credentials = Credentials()
    var maToken: String { didSet { saveTokens() } }
    var haToken: String { didSet { saveTokens() } }
    /// Value for `ProxyGate.headerName` on requests to `maPublicURL`.
    var maGateSecret: String { didSet { saveTokens() } }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Launch at login: \(error)")
            }
        }
    }

    var homeSSIDList: [String] {
        homeSSIDs.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    init() {
        maURL = defaults.string(forKey: "maURL") ?? ""
        maPublicURL = defaults.string(forKey: "maPublicURL") ?? ""
        haURL = defaults.string(forKey: "haURL") ?? ""
        homeSSIDs = defaults.string(forKey: "homeSSIDs") ?? ""
        selectedPlayerId = defaults.string(forKey: "selectedPlayerId")
        localPlayerEnabled = defaults.bool(forKey: "localPlayerEnabled")
        localPlayerName = defaults.string(forKey: "localPlayerName") ?? (Host.current().localizedName ?? "Mac")
        sendspinPath = defaults.string(forKey: "sendspinPath") ?? "\(NSHomeDirectory())/.local/bin/sendspin"
        hotKeysEnabled = defaults.object(forKey: "hotKeysEnabled") as? Bool ?? true
        themeID = Theme.ID(rawValue: defaults.string(forKey: "theme") ?? "") ?? .receiver
        tooltipStyle = TooltipStyle(rawValue: defaults.string(forKey: "tooltipStyle") ?? "") ?? .system
        language = AppLanguage(code: defaults.string(forKey: "language") ?? AppLanguage.system.code)
        let tokens = credentials.load()
        maToken = tokens?["maToken"] ?? ""
        haToken = tokens?["haToken"] ?? ""
        maGateSecret = tokens?["maGate"] ?? ""
        Theme.current = Theme.with(themeID)
        Localizer.use(language)
    }

    private func saveTokens() {
        do {
            try credentials.save(["maToken": maToken, "haToken": haToken, "maGate": maGateSecret])
        } catch {
            NSLog("Saving credentials failed: \(error)")
        }
    }
}

/// Tokens stored as JSON readable only by the current user (dir 0700, file 0600).
/// Not the Keychain: ad-hoc signed builds change their code signature on every rebuild,
/// which makes the Keychain prompt for access each time.
struct Credentials {
    let fileURL: URL

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Receiver/credentials.json")
    }

    /// nil when no credentials file exists yet.
    func load() -> [String: String]? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }

    func save(_ values: [String: String]) throws {
        let fm = FileManager.default
        let dir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(values).write(to: fileURL, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
