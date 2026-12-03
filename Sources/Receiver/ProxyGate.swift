import Foundation

/// Shared-secret header for MA's public URL. The reverse proxy (NetBird header auth) rejects
/// requests without it and strips it before forwarding, so MA itself never sees it.
/// Only requests to the configured public host carry the header.
enum ProxyGate {
    static let headerName = "X-MA-Gate"

    private static let lock = NSLock()
    nonisolated(unsafe) private static var host: String?
    nonisolated(unsafe) private static var secret: String?

    static func configure(publicURL: URL?, secret newSecret: String) {
        lock.withLock {
            host = publicURL?.host()?.lowercased()
            secret = newSecret.isEmpty ? nil : newSecret
        }
    }

    /// A request for `url`, carrying the gate header when it targets the public MA host.
    static func request(_ url: URL, timeout: TimeInterval? = nil) -> URLRequest {
        var req = URLRequest(url: url)
        if let timeout { req.timeoutInterval = timeout }
        let (host, secret) = lock.withLock { (self.host, self.secret) }
        if let host, let secret, url.host()?.lowercased() == host {
            req.setValue(secret, forHTTPHeaderField: headerName)
        }
        return req
    }

    /// 32 random bytes, URL-safe base64 — suitable as a header value.
    static func generateSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
