import Darwin
import Foundation

/// Counters and timings for the Settings → Stats tab. Cheap to update: SwiftUI only observes
/// these while the Stats tab is on screen. Never records tokens, secrets or message contents.
@MainActor
@Observable
final class Diagnostics {
    static let shared = Diagnostics()

    init() {}

    struct Call: Identifiable {
        let id = UUID()
        let command: String
        let milliseconds: Double
        let ok: Bool
        let at: Date
    }

    let launchedAt = Date()
    private(set) var connectedSince: Date?
    private(set) var connects = 0
    private(set) var lastError: String?
    /// Server details reported on connect (MA server info), e.g. version and schema.
    private(set) var server: [String: String] = [:]

    private(set) var messagesIn = 0
    private(set) var messagesOut = 0
    private(set) var bytesIn = 0
    private(set) var bytesOut = 0
    private(set) var events = 0
    private(set) var calls = 0
    private(set) var failedCalls = 0
    /// Most recent calls, newest first.
    private(set) var recent: [Call] = []
    private let recentLimit = 40

    // MARK: Recording

    func received(bytes: Int) {
        messagesIn += 1
        bytesIn += bytes
    }

    func sent(bytes: Int) {
        messagesOut += 1
        bytesOut += bytes
    }

    func event() { events += 1 }

    func call(_ command: String, milliseconds: Double, ok: Bool) {
        calls += 1
        if !ok { failedCalls += 1 }
        recent.insert(Call(command: command, milliseconds: milliseconds, ok: ok, at: .now), at: 0)
        if recent.count > recentLimit { recent.removeLast() }
    }

    func connected(server info: [String: String]) {
        connects += 1
        connectedSince = .now
        server = info
        lastError = nil
    }

    func disconnected(_ error: String?) {
        connectedSince = nil
        if let error { lastError = error }
    }

    // MARK: Derived

    var latencies: [Double] { recent.filter(\.ok).map(\.milliseconds) }
    var averageLatency: Double? { latencies.isEmpty ? nil : latencies.reduce(0, +) / Double(latencies.count) }
    var p95Latency: Double? {
        let sorted = latencies.sorted()
        return sorted.isEmpty ? nil : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
    }
    var slowest: Call? { recent.max { $0.milliseconds < $1.milliseconds } }

    /// Resident memory of this process, in bytes.
    nonisolated static var residentMemory: UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.resident_size : 0
    }
}

extension ContinuousClock.Instant {
    /// Milliseconds elapsed since this instant.
    var milliseconds: Double {
        let d = ContinuousClock.now - self
        return Double(d.components.seconds) * 1000 + Double(d.components.attoseconds) / 1e15
    }
}
