import Foundation

/// JSON message channel used by the backends; swapped for a fake in tests.
@MainActor
protocol Transport: AnyObject {
    var onMessage: ((JSONDict) -> Void)? { get set }
    var onClose: ((Error?) -> Void)? { get set }
    func open(_ url: URL)
    func send(_ message: JSONDict) async throws
    func close()
}

/// Minimal JSON-over-websocket transport shared by the MA and HA backends.
@MainActor
final class WebSocket: Transport {
    private var task: URLSessionWebSocketTask?
    var onMessage: ((JSONDict) -> Void)?
    var onClose: ((Error?) -> Void)?

    func open(_ url: URL) {
        close()
        let task = URLSession.shared.webSocketTask(with: ProxyGate.request(url))
        task.maximumMessageSize = 64 * 1024 * 1024
        self.task = task
        task.resume()
        Task { await receiveLoop(task) }
    }

    func send(_ message: JSONDict) async throws {
        guard let task else { throw BackendError(L("Not connected")) }
        let data = try JSONSerialization.data(withJSONObject: message)
        Diagnostics.shared.sent(bytes: data.count)
        try await task.send(.string(String(decoding: data, as: UTF8.self)))
    }

    func close() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func receiveLoop(_ task: URLSessionWebSocketTask) async {
        while self.task === task {
            do {
                let data: Data
                switch try await task.receive() {
                case .string(let s): data = Data(s.utf8)
                case .data(let d): data = d
                @unknown default: continue
                }
                Diagnostics.shared.received(bytes: data.count)
                if let obj = try? JSONSerialization.jsonObject(with: data) as? JSONDict {
                    onMessage?(obj)
                }
            } catch {
                if self.task === task {
                    self.task = nil
                    onClose?(error)
                }
                return
            }
        }
    }
}

func withTimeout<T: Sendable>(_ seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await op() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw BackendError(L("Timed out"))
        }
        let result = try await group.next()!
        group.cancelAll()
        return result
    }
}
