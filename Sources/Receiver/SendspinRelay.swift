import Foundation
import Network
import os

/// Local websocket relay that lets the `sendspin` player reach MA over the internet.
///
/// MA exposes its Sendspin server publicly only through the authenticated `/sendspin`
/// proxy on its webserver, which expects `{"type": "auth", "token": ...}` as the first
/// message. The sendspin CLI can't send that, so it connects to this relay on 127.0.0.1;
/// the relay signs in upstream and then pipes text/binary frames both ways.
@MainActor
final class SendspinRelay {
    let upstream: URL
    private let token: String
    private var listener: NWListener?
    private var sessions: [ObjectIdentifier: Session] = [:]

    /// Port the relay listens on once started.
    private(set) var port: UInt16?
    var localURL: URL? { port.map { URL(string: "ws://127.0.0.1:\($0)/sendspin")! } }

    init(upstream: URL, token: String) {
        self.upstream = upstream
        self.token = token
    }

    /// `<base>/sendspin` with ws/wss matching the base scheme.
    static func upstreamURL(forMA base: URL) -> URL? {
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        comps?.scheme = base.scheme == "https" ? "wss" : "ws"
        let path = comps?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
        comps?.path = path.isEmpty ? "/sendspin" : "/\(path)/sendspin"
        return comps?.url
    }

    func start() async throws {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 16 * 1024 * 1024
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)

        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            MainActor.assumeIsolated { self?.accept(conn) }
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            // State updates keep arriving after start; resume the continuation exactly once.
            let resumed = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ result: Result<Void, Error>) {
                guard resumed.withLock({ done in defer { done = true }; return !done }) else { return }
                c.resume(with: result)
            }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.success(()))
                case .failed(let e): finish(.failure(e))
                case .cancelled: finish(.failure(BackendError(L("Relay cancelled"))))
                default: break
                }
            }
            listener.start(queue: .main)
        }
        port = listener.port?.rawValue
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        for s in sessions.values { s.close() }
        sessions = [:]
    }

    private func accept(_ conn: NWConnection) {
        let session = Session(client: conn, upstream: upstream, token: token)
        let id = ObjectIdentifier(session)
        sessions[id] = session
        session.onClose = { [weak self] in self?.sessions[id] = nil }
        session.start()
    }

    /// One sendspin client <-> MA proxy pairing.
    @MainActor
    final class Session {
        private let client: NWConnection
        private let upstreamTask: URLSessionWebSocketTask
        private let token: String
        private var closed = false
        var onClose: (() -> Void)?

        init(client: NWConnection, upstream: URL, token: String) {
            self.client = client
            self.token = token
            upstreamTask = URLSession.shared.webSocketTask(with: ProxyGate.request(upstream))
            upstreamTask.maximumMessageSize = 16 * 1024 * 1024
        }

        func start() {
            upstreamTask.resume()
            Task { [self] in
                do {
                    let auth = try JSONSerialization.data(withJSONObject: ["type": "auth", "token": token])
                    try await upstreamTask.send(.string(String(decoding: auth, as: UTF8.self)))
                    guard case .string(let reply) = try await upstreamTask.receive(),
                          (try? JSONSerialization.jsonObject(with: Data(reply.utf8)) as? JSONDict)?.str("type") == "auth_ok"
                    else { throw BackendError(L("Sendspin proxy rejected the token")) }
                } catch {
                    NSLog("Sendspin relay: \(error.localizedDescription)")
                    return close()
                }
                // Only start reading the client once upstream is ready; NWConnection buffers meanwhile.
                client.stateUpdateHandler = { [weak self] state in
                    MainActor.assumeIsolated {
                        if case .failed = state { self?.close() }
                        if case .cancelled = state { self?.close() }
                    }
                }
                client.start(queue: .main)
                receiveFromClient()
                await pumpFromUpstream()
            }
        }

        private func receiveFromClient() {
            client.receiveMessage { [weak self] data, context, _, error in
                MainActor.assumeIsolated {
                    guard let self, !self.closed else { return }
                    if error != nil { return self.close() }
                    let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                    switch meta?.opcode {
                    case .close?: return self.close()
                    case .text?:
                        let text = String(decoding: data ?? Data(), as: UTF8.self)
                        Task { try? await self.upstreamTask.send(.string(text)) }
                    case .binary?:
                        let bytes = data ?? Data()
                        Task { try? await self.upstreamTask.send(.data(bytes)) }
                    default:
                        break
                    }
                    self.receiveFromClient()
                }
            }
        }

        private func pumpFromUpstream() async {
            while !closed {
                do {
                    let message = try await upstreamTask.receive()
                    let opcode: NWProtocolWebSocket.Opcode
                    let data: Data
                    switch message {
                    case .string(let s): opcode = .text; data = Data(s.utf8)
                    case .data(let d): opcode = .binary; data = d
                    @unknown default: continue
                    }
                    let meta = NWProtocolWebSocket.Metadata(opcode: opcode)
                    let context = NWConnection.ContentContext(identifier: "relay", metadata: [meta])
                    client.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
                } catch {
                    return close()
                }
            }
        }

        func close() {
            guard !closed else { return }
            closed = true
            upstreamTask.cancel(with: .goingAway, reason: nil)
            client.cancel()
            onClose?()
        }
    }
}
