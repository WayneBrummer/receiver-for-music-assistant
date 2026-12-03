import CoreWLAN
import Foundation
import Network

enum Route: Equatable {
    /// Straight to MA. `local` is true on the home network, false via its public URL.
    case direct(URL, local: Bool)
    case homeAssistant(URL)
    case offline
}

/// Inputs for picking a route; kept separate from `AppSettings` so the logic is testable.
struct RouteConfig {
    var maLocalURL: URL?
    var maPublicURL: URL?
    var maToken: String
    var haURL: URL?
    var haToken: String
    var homeSSIDs: [String]

    @MainActor
    init(_ settings: AppSettings) {
        func url(_ s: String) -> URL? {
            let t = s.trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? nil : URL(string: t)
        }
        maLocalURL = url(settings.maURL)
        maPublicURL = url(settings.maPublicURL)
        maToken = settings.maToken
        haURL = url(settings.haURL)
        haToken = settings.haToken
        homeSSIDs = settings.homeSSIDList
    }

    init(maLocalURL: URL? = nil, maPublicURL: URL? = nil, maToken: String = "",
         haURL: URL? = nil, haToken: String = "", homeSSIDs: [String] = []) {
        self.maLocalURL = maLocalURL
        self.maPublicURL = maPublicURL
        self.maToken = maToken
        self.haURL = haURL
        self.haToken = haToken
        self.homeSSIDs = homeSSIDs
    }

    /// Home LAN first, then MA's public URL, then Home Assistant.
    func choose(ssid: String?, probe: (URL) async -> Bool) async -> Route {
        if !maToken.isEmpty {
            if let lan = maLocalURL {
                if let ssid, homeSSIDs.contains(ssid) { return .direct(lan, local: true) }
                if await probe(lan) { return .direct(lan, local: true) }
            }
            if let pub = maPublicURL, await probe(pub) { return .direct(pub, local: false) }
        }
        if let haURL, !haToken.isEmpty { return .homeAssistant(haURL) }
        return .offline
    }
}

/// Watches network changes and decides whether MA is reachable directly (home Wi-Fi / LAN)
/// or only through Home Assistant.
@MainActor
final class NetworkRouter {
    private let monitor = NWPathMonitor()
    private var debounce: Task<Void, Never>?
    var onChange: (() -> Void)?

    init() {
        monitor.pathUpdateHandler = { [weak self] _ in
            Task { @MainActor in self?.scheduleChange() }
        }
        monitor.start(queue: .main)
    }

    private func scheduleChange() {
        debounce?.cancel()
        debounce = Task {
            // Let DHCP/DNS settle after switching networks.
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            onChange?()
        }
    }

    /// Current Wi-Fi SSID. Returns nil unless the app has Location permission (macOS 14+).
    var currentSSID: String? {
        CWWiFiClient.shared().interface()?.ssid()
    }

    func resolve(settings: AppSettings) async -> Route {
        guard monitor.currentPath.status == .satisfied else { return .offline }
        return await RouteConfig(settings).choose(ssid: currentSSID) { url in
            // LAN answers fast or not at all; the public URL may need a TLS handshake.
            await Self.probe(url, timeout: url.scheme == "https" ? 4 : 1.5)
        }
    }

    /// MA answers `GET /info` without auth; a reply means it's reachable at that URL.
    static func probe(_ base: URL, timeout: Double = 1.5) async -> Bool {
        let req = ProxyGate.request(base.appending(path: "info"), timeout: timeout)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.waitsForConnectivity = false
        guard let (data, resp) = try? await URLSession(configuration: config).data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200
        else { return false }
        return (try? JSONSerialization.jsonObject(with: data) as? JSONDict)?["server_id"] != nil
    }
}
