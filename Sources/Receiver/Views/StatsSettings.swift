import AppKit
import SwiftUI

/// Settings → Stats: live numbers for debugging connection, speed and caching problems.
/// "Copy report" puts a plain-text summary on the clipboard; it never includes tokens or secrets.
struct StatsSettings: View {
    @Environment(Store.self) private var store
    @ViewState private var copied = false
    private let diagnostics = Diagnostics.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            Form {
                ForEach(sections(now: context.date), id: \.title) { section in
                    Section(L(section.title)) {
                        ForEach(section.rows, id: \.0) { row in
                            LabeledContent(L(row.0)) {
                                Text(row.1).monospacedDigit().textSelection(.enabled).lineLimit(2)
                            }
                        }
                    }
                }
                Section(L("Recent calls")) {
                    if diagnostics.recent.isEmpty {
                        Text(L("No calls yet")).foregroundStyle(.secondary)
                    }
                    ForEach(diagnostics.recent.prefix(12)) { call in
                        HStack(spacing: 8) {
                            Circle().fill(call.ok ? Color.green : Color.red).frame(width: 6, height: 6)
                            Text(call.command).font(.system(.caption, design: .monospaced)).lineLimit(1)
                            Spacer()
                            Text(ms(call.milliseconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            Text(call.at, format: .dateTime.hour().minute().second())
                                .font(.caption.monospacedDigit()).foregroundStyle(.tertiary)
                        }
                    }
                }
                Section {
                    HStack {
                        Button(copied ? L("Copied") : L("Copy report")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(report(now: .now), forType: .string)
                            copied = true
                        }
                        Button(L("Open player log")) { NSWorkspace.shared.open(LocalPlayer.logFile) }
                            .disabled(!FileManager.default.fileExists(atPath: LocalPlayer.logFile.path))
                        Spacer()
                    }
                } footer: {
                    Text(L("The report contains no tokens or secrets.")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .frame(height: 620)
    }

    // MARK: Data

    struct StatSection {
        let title: String
        let rows: [(String, String)]
    }

    private func sections(now: Date) -> [StatSection] {
        let d = diagnostics
        let player = store.selectedPlayer
        let queue = store.queueState
        let lists = store.library.lists.sorted { $0.key.title < $1.key.title }
        return [
            StatSection(title: "Connection", rows: [
                ("Status", statusText),
                ("Route", store.routeDescription),
                ("Connected for", d.connectedSince.map { duration(now.timeIntervalSince($0)) } ?? "—"),
                ("Connections this session", "\(d.connects)"),
                ("Last error", d.lastError ?? L("None")),
            ] + d.server.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }),
            StatSection(title: "Network", rows: [
                ("API calls", L("%d (%d failed)", d.calls, d.failedCalls)),
                ("Latency, last", d.latencies.first.map(ms) ?? "—"),
                ("Latency, average", d.averageLatency.map(ms) ?? "—"),
                ("Latency, p95", d.p95Latency.map(ms) ?? "—"),
                ("Slowest recent", d.slowest.map { "\($0.command) · \(ms($0.milliseconds))" } ?? "—"),
                ("Messages in / out", "\(d.messagesIn) / \(d.messagesOut)"),
                ("Data in / out", "\(bytes(d.bytesIn)) / \(bytes(d.bytesOut))"),
                ("Events received", "\(d.events)"),
            ]),
            StatSection(title: "Playback", rows: [
                ("Speakers", L("%d (%d online)", store.players.count, store.players.filter(\.available).count)),
                ("Selected", player.map { "\($0.name) · \($0.state.rawValue)" } ?? "—"),
                ("Player ID", player?.id ?? "—"),
                ("Volume", player?.volumeLevel.map { "\($0)%" } ?? "—"),
                ("Queue", queue.map { L("%@ · item %d", $0.queueId, ($0.currentIndex ?? -1) + 1) } ?? "—"),
                ("Queue items loaded", store.queueEntries.map { "\($0.count)" } ?? "—"),
                ("Instant updates waiting", "\(store.pendingPredictions)"),
            ]),
            StatSection(title: "Library cache", rows: lists.isEmpty ? [("Lists", L("None cached yet"))] : lists.map { key, state in
                (key.title, L("%d items", state.items?.count ?? 0) + (state.refreshing ? L(" · refreshing") : "")
                    + (state.error.map { " · \($0)" } ?? ""))
            }),
            StatSection(title: "Mac speaker", rows: [
                ("Enabled", store.settings.localPlayerEnabled ? L("Yes") : L("No")),
                ("Status", "\(store.localPlayerStatus)"),
                ("Output", store.localOutputDevice ?? "—"),
                ("Player process", store.localPlayerPID.map { "PID \($0)" } ?? L("Not running")),
                ("Relay", store.relayPort.map { "127.0.0.1:\($0)" } ?? L("Not used")),
                ("Last error", store.localPlayerError ?? L("None")),
            ]),
            StatSection(title: "App", rows: [
                ("Version", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"),
                ("macOS", ProcessInfo.processInfo.operatingSystemVersionString),
                ("Memory", bytes(Int(Diagnostics.residentMemory))),
                ("Uptime", duration(now.timeIntervalSince(d.launchedAt))),
                ("Theme", store.settings.themeID.title),
            ]),
        ]
    }

    private var statusText: String {
        switch store.status {
        case .connecting: L("Connecting")
        case .connected(let label): L("Connected · %@", label)
        case .failed(let message): L("Failed · %@", message)
        case .notConfigured: L("Not set up")
        }
    }

    /// Plain-text version of every section plus recent calls.
    private func report(now: Date) -> String {
        var lines = ["Receiver diagnostics · \(now.formatted(.iso8601))"]
        for section in sections(now: now) {
            lines.append("\n[\(section.title)]")
            lines += section.rows.map { "\($0.0): \($0.1)" }
        }
        lines.append("\n[Recent calls]")
        lines += diagnostics.recent.map { "\($0.ok ? "ok  " : "FAIL") \(ms($0.milliseconds))  \($0.command)" }
        return lines.joined(separator: "\n")
    }

    // MARK: Formatting

    private func ms(_ value: Double) -> String { value < 10 ? String(format: "%.1f ms", value) : "\(Int(value.rounded())) ms" }
    private func bytes(_ value: Int) -> String {
        value == 0 ? "0 B" : ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }
    private func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(Int(seconds)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .abbreviated))
    }
}
