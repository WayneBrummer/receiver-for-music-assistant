import Foundation
@testable import Receiver

/// In-memory stand-in for the websocket: records what the backend sends and lets a
/// test play the server side via `onOpen` / `responder`.
@MainActor
final class FakeTransport: Transport {
    var onMessage: ((JSONDict) -> Void)?
    var onClose: ((Error?) -> Void)?

    private(set) var openedURL: URL?
    private(set) var sent: [JSONDict] = []
    private(set) var closed = false

    /// Messages the "server" pushes right after the socket opens.
    var onOpen: () -> [JSONDict] = { [] }
    /// Replies the "server" sends for each message the client sends.
    var responder: (JSONDict) -> [JSONDict] = { _ in [] }

    func open(_ url: URL) {
        openedURL = url
        deliver(onOpen())
    }

    func send(_ message: JSONDict) async throws {
        sent.append(message)
        deliver(responder(message))
    }

    func close() { closed = true }

    /// Push a server message synchronously (e.g. an event).
    func push(_ message: JSONDict) { onMessage?(message) }

    /// Simulate the server dropping the connection.
    func drop(_ error: Error? = nil) { onClose?(error) }

    private func deliver(_ messages: [JSONDict]) {
        guard !messages.isEmpty else { return }
        Task { @MainActor in
            for m in messages { self.onMessage?(m) }
        }
    }

    // MARK: Query helpers

    /// Last MA command message with the given name.
    func command(_ name: String) -> JSONDict? {
        sent.last { $0["command"] as? String == name }
    }

    func args(_ name: String) -> JSONDict? {
        command(name)?["args"] as? JSONDict
    }

    /// Last HA message of the given type (optionally a service call to domain.service).
    func haMessage(type: String, service: String? = nil) -> JSONDict? {
        sent.last { msg in
            guard msg["type"] as? String == type else { return false }
            guard let service else { return true }
            return "\(msg["domain"] as? String ?? "").\(msg["service"] as? String ?? "")" == service
        }
    }
}

// MARK: - Fake servers

/// Scripted Music Assistant server: answers `auth` and replies to commands from `results`.
/// A result that is a `[[Any]]` under key `"<command>#chunks"` is sent as partial messages.
@MainActor
func maServer(_ transport: FakeTransport, results: [String: Any] = [:], errors: [String: String] = [:]) {
    transport.onOpen = {
        [["server_id": "test-server", "server_version": "2.11.0", "schema_version": 112, "min_supported_schema_version": 1]]
    }
    transport.responder = { msg in
        guard let id = msg["message_id"] as? String, let command = msg["command"] as? String else { return [] }
        if let details = errors[command] {
            return [["message_id": id, "error_code": 20, "details": details]]
        }
        if command == "auth" {
            return [["message_id": id, "result": ["authenticated": true]]]
        }
        if let chunks = results["\(command)#chunks"] as? [[Any]], let last = chunks.last {
            return chunks.dropLast().map { ["message_id": id, "result": $0, "partial": true] as JSONDict }
                + [["message_id": id, "result": last]]
        }
        return [["message_id": id, "result": results[command] ?? NSNull()]]
    }
}

/// Scripted Home Assistant server: auth handshake + replies keyed by message type
/// (or `call_service:<domain>.<service>` for service calls).
@MainActor
func haServer(_ transport: FakeTransport, token: String = "ha-token", results: [String: Any] = [:]) {
    transport.onOpen = { [["type": "auth_required", "ha_version": "2026.12.0"]] }
    transport.responder = { msg in
        let type = msg["type"] as? String ?? ""
        if type == "auth" {
            return msg["access_token"] as? String == token
                ? [["type": "auth_ok"]]
                : [["type": "auth_invalid", "message": "Invalid access token"]]
        }
        guard let id = msg["id"] as? Int else { return [] }
        var key = type
        if type == "call_service" {
            key = "call_service:\(msg["domain"] as? String ?? "").\(msg["service"] as? String ?? "")"
        }
        return [["id": id, "type": "result", "success": true, "result": results[key] ?? NSNull()]]
    }
}
