import Foundation
import Testing
@testable import Receiver

@MainActor
struct DiagnosticsTests {
    @Test func latencyStatsIgnoreFailedCalls() {
        let d = Diagnostics()
        for ms in [10.0, 20, 30, 40, 1000] { d.call("ok", milliseconds: ms, ok: true) }
        d.call("broken", milliseconds: 5000, ok: false)
        #expect(d.calls == 6)
        #expect(d.failedCalls == 1)
        #expect(d.averageLatency == 220)
        #expect(d.p95Latency == 1000)
        #expect(d.latencies.first == 1000)  // newest first
        #expect(d.slowest?.command == "broken")  // slowest overall, including failures
    }

    @Test func recentCallLogIsBounded() {
        let d = Diagnostics()
        for i in 0..<100 { d.call("c\(i)", milliseconds: 1, ok: true) }
        #expect(d.recent.count == 40)
        #expect(d.recent.first?.command == "c99")
    }

    @Test func connectionLifecycle() {
        let d = Diagnostics()
        d.connected(server: ["Version": "2.10.14"])
        #expect(d.connects == 1)
        #expect(d.connectedSince != nil)
        d.disconnected("Connection lost")
        #expect(d.connectedSince == nil)
        #expect(d.lastError == "Connection lost")
        d.connected(server: [:])
        #expect(d.lastError == nil)
        #expect(d.connects == 2)
    }

    @Test func memoryIsReported() {
        #expect(Diagnostics.residentMemory > 0)
    }
}
