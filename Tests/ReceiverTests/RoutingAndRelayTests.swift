import Foundation
import Network
import Testing
@testable import Receiver

struct RouteTests {
    let lan = URL(string: "http://192.168.1.20:8095")!
    let pub = URL(string: "https://ma.example.com")!
    let ha = URL(string: "https://ha.example.com")!

    func config(lan: Bool = true, pub: Bool = true, maToken: String = "ma", haToken: String = "ha") -> RouteConfig {
        RouteConfig(maLocalURL: lan ? self.lan : nil, maPublicURL: pub ? self.pub : nil, maToken: maToken,
                    haURL: ha, haToken: haToken, homeSSIDs: ["HomeWiFi"])
    }

    @Test func homeWifiGoesStraightToLanWithoutProbing() async {
        var probed: [URL] = []
        let route = await config().choose(ssid: "HomeWiFi") { probed.append($0); return false }
        #expect(route == .direct(lan, local: true))
        #expect(probed.isEmpty)
    }

    @Test func reachableLanWinsOnUnknownWifi() async {
        let route = await config().choose(ssid: nil) { $0 == lan }
        #expect(route == .direct(lan, local: true))
    }

    @Test func awayUsesPublicMAURL() async {
        let route = await config().choose(ssid: "Office") { $0 == pub }
        #expect(route == .direct(pub, local: false))
    }

    @Test func fallsBackToHomeAssistantWhenMAUnreachable() async {
        let route = await config().choose(ssid: "Office") { _ in false }
        #expect(route == .homeAssistant(ha))
    }

    @Test func withoutMATokenOnlyHomeAssistantIsUsed() async {
        let route = await config(maToken: "").choose(ssid: "HomeWiFi") { _ in true }
        #expect(route == .homeAssistant(ha))
    }

    @Test func nothingConfiguredIsOffline() async {
        let route = await config(maToken: "", haToken: "").choose(ssid: nil) { _ in true }
        #expect(route == .offline)
    }

    @Test func publicOnlySetupWorks() async {
        let route = await config(lan: false).choose(ssid: nil) { $0 == pub }
        #expect(route == .direct(pub, local: false))
    }
}

@MainActor
struct SendspinRelayTests {
    @Test(arguments: [
        ("https://ma.example.com", "wss://ma.example.com/sendspin"),
        ("https://ma.example.com/", "wss://ma.example.com/sendspin"),
        ("http://192.168.1.20:8095", "ws://192.168.1.20:8095/sendspin"),
        ("https://home.example.com/music", "wss://home.example.com/music/sendspin"),
    ])
    func upstreamURLMatchesSchemeAndPath(base: String, expected: String) {
        #expect(SendspinRelay.upstreamURL(forMA: URL(string: base)!)?.absoluteString == expected)
    }

    @Test func relaysTextAndBinaryAfterAuth() async throws {
        let upstream = try await FakeSendspinProxy.start(token: "secret")
        defer { upstream.stop() }
        let relay = SendspinRelay(upstream: upstream.url, token: "secret")
        try await relay.start()
        defer { relay.stop() }

        let client = URLSession.shared.webSocketTask(with: try #require(relay.localURL))
        client.resume()
        defer { client.cancel() }

        try await client.send(.string(#"{"type":"client/hello"}"#))
        guard case .string(let text) = try await withTimeout(5, { try await client.receive() }) else {
            Issue.record("expected text frame")
            return
        }
        #expect(text == #"{"type":"client/hello"}"#)

        let audio = Data((0..<4096).map { UInt8($0 % 256) })
        try await client.send(.data(audio))
        guard case .data(let echoed) = try await withTimeout(5, { try await client.receive() }) else {
            Issue.record("expected binary frame")
            return
        }
        #expect(echoed == audio)
        #expect(upstream.authTokens == ["secret"])
    }

    @Test func wrongTokenClosesTheClient() async throws {
        let upstream = try await FakeSendspinProxy.start(token: "secret")
        defer { upstream.stop() }
        let relay = SendspinRelay(upstream: upstream.url, token: "wrong")
        try await relay.start()
        defer { relay.stop() }

        let client = URLSession.shared.webSocketTask(with: try #require(relay.localURL))
        client.resume()
        defer { client.cancel() }
        try? await client.send(.string("hello"))
        await #expect(throws: (any Error).self) {
            _ = try await withTimeout(5) { try await client.receive() }
        }
    }
}

/// Stand-in for MA's `/sendspin` proxy: requires `{"type":"auth","token":...}` first,
/// answers `auth_ok`, then echoes every frame back with the same opcode.
@MainActor
final class FakeSendspinProxy {
    private let listener: NWListener
    private let token: String
    private var connections: [NWConnection] = []
    private(set) var authTokens: [String] = []
    var url: URL { URL(string: "ws://127.0.0.1:\(listener.port!.rawValue)/sendspin")! }

    private init(listener: NWListener, token: String) {
        self.listener = listener
        self.token = token
    }

    static func start(token: String) async throws -> FakeSendspinProxy {
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        let params = NWParameters.tcp
        params.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let proxy = FakeSendspinProxy(listener: try NWListener(using: params), token: token)
        proxy.listener.newConnectionHandler = { conn in
            MainActor.assumeIsolated { proxy.accept(conn) }
        }
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            var done = false
            proxy.listener.stateUpdateHandler = { state in
                guard !done else { return }
                if case .ready = state { done = true; c.resume() }
                if case .failed(let e) = state { done = true; c.resume(throwing: e) }
            }
            proxy.listener.start(queue: .main)
        }
        return proxy
    }

    func stop() {
        listener.cancel()
        connections.forEach { $0.cancel() }
    }

    private func accept(_ conn: NWConnection) {
        connections.append(conn)
        conn.start(queue: .main)
        receive(conn, authenticated: false)
    }

    private func receive(_ conn: NWConnection, authenticated: Bool) {
        conn.receiveMessage { data, context, _, error in
            MainActor.assumeIsolated {
                guard error == nil, let data else { return }
                let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata
                guard let opcode = meta?.opcode, opcode == .text || opcode == .binary else { return }
                if !authenticated {
                    let msg = (try? JSONSerialization.jsonObject(with: data)) as? JSONDict
                    let sent = msg?["token"] as? String ?? ""
                    self.authTokens.append(sent)
                    guard msg?["type"] as? String == "auth", sent == self.token else { return conn.cancel() }
                    self.send(conn, Data(#"{"type": "auth_ok"}"#.utf8), opcode: .text)
                    return self.receive(conn, authenticated: true)
                }
                self.send(conn, data, opcode: opcode)
                self.receive(conn, authenticated: true)
            }
        }
    }

    private func send(_ conn: NWConnection, _ data: Data, opcode: NWProtocolWebSocket.Opcode) {
        let context = NWConnection.ContentContext(
            identifier: "fake", metadata: [NWProtocolWebSocket.Metadata(opcode: opcode)]
        )
        conn.send(content: data, contentContext: context, isComplete: true, completion: .idempotent)
    }
}

/// Opt-in check against a real MA server:
/// `LIVE_MA_URL=https://ma.example.com LIVE_MA_TOKEN=... LIVE_MA_GATE=... scripts/test.sh --filter Live`
@MainActor
struct LiveRelayTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_MA_URL"] != nil))
    func sendspinPlayerHandshakesThroughRealProxy() async throws {
        let env = ProcessInfo.processInfo.environment
        let base = try #require(URL(string: env["LIVE_MA_URL"] ?? ""))
        ProxyGate.configure(publicURL: base, secret: env["LIVE_MA_GATE"] ?? "")
        let relay = SendspinRelay(upstream: try #require(SendspinRelay.upstreamURL(forMA: base)),
                                  token: env["LIVE_MA_TOKEN"] ?? "")
        try await relay.start()
        defer { relay.stop() }

        let output = Pipe()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "\(NSHomeDirectory())/.local/bin/sendspin")
        p.arguments = LocalPlayer.arguments(name: "Receiver relay test", server: try #require(relay.localURL))
        p.standardError = output
        p.standardOutput = output
        try p.run()
        try await Task.sleep(for: .seconds(8))
        p.terminate()
        let log = String(decoding: output.fileHandleForReading.availableData, as: UTF8.self)
        // "Server set delay" only arrives after the server processed the client hello.
        #expect(log.contains("Server set delay"), "sendspin log:\n\(log)")
    }
}

@MainActor
struct LiveAPITests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_MA_URL"] != nil))
    func connectsAndListsPlayersOverRealServer() async throws {
        let env = ProcessInfo.processInfo.environment
        let base = try #require(URL(string: env["LIVE_MA_URL"] ?? ""))
        ProxyGate.configure(publicURL: base, secret: env["LIVE_MA_GATE"] ?? "")
        #expect(await NetworkRouter.probe(base, timeout: 8))
        let backend = MABackend(baseURL: base, token: env["LIVE_MA_TOKEN"] ?? "")
        try await backend.connect()
        defer { backend.disconnect() }
        #expect(!backend.players.isEmpty)
        let radios = try await backend.library(.radio)
        print("live: \(radios.count) radio stations; players: " + backend.players.map { "\($0.name)[\($0.available ? "online" : "offline")]" }.joined(separator: ", "))
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE_MA_URL"] != nil))
    func timesTypicalCalls() async throws {
        let env = ProcessInfo.processInfo.environment
        let base = try #require(URL(string: env["LIVE_MA_URL"] ?? ""))
        ProxyGate.configure(publicURL: base, secret: env["LIVE_MA_GATE"] ?? "")
        let backend = MABackend(baseURL: base, token: env["LIVE_MA_TOKEN"] ?? "")
        let clock = ContinuousClock()
        func time(_ label: String, _ op: () async throws -> Int) async rethrows {
            let start = clock.now
            let n = try await op()
            print("timing: \(label): \((clock.now - start).formatted(.units(allowed: [.milliseconds]))) (\(n) items)")
        }
        try await time("connect") { try await backend.connect(); return backend.players.count }
        defer { backend.disconnect() }
        try await time("liked") { try await backend.library(.liked).count }
        try await time("liked again") { try await backend.library(.liked).count }
        try await time("playlists") { try await backend.library(.playlists).count }
        try await time("radio") { try await backend.library(.radio).count }
        try await time("search") { try await backend.search("struts").count }
        if let mac = backend.players.first(where: { $0.name == "MacBook" }) ?? backend.players.first {
            try await time("queue") { try await backend.queueItems(player: mac.id).count }
        }
    }
}
