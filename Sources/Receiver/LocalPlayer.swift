import Foundation

/// Runs the official Sendspin player (`sendspin daemon`) so this Mac shows up as a
/// Music Assistant speaker. Audio goes to the current macOS output (incl. AirPlay/Bluetooth).
///
/// The player dials out to MA's Sendspin server instead of waiting for mDNS discovery, so it
/// also works over a VPN (e.g. Tailscale subnet router) where discovery doesn't reach.
@MainActor
final class LocalPlayer {
    /// MA's built-in Sendspin server port.
    static let sendspinPort = 8927

    /// What the player is doing, derived from its log output.
    enum Status: Equatable {
        case stopped, connecting, connected, buffering, playing
    }

    /// A state change found in one line of sendspin's log.
    enum LogEvent: Equatable {
        case connecting, connected, disconnected, buffering, playing, underflow
        case device(String)
    }

    private var process: Process?
    private var runningArgs: [String] = []
    private var runningPath = ""
    private(set) var lastError: String?
    private(set) var status: Status = .stopped
    /// macOS output the player is sending audio to, e.g. "MacBook Pro Speakers".
    private(set) var outputDevice: String?
    var onChange: (() -> Void)?
    private var underflowRecovery: Task<Void, Never>?

    nonisolated static func parse(_ line: String) -> LogEvent? {
        if let r = line.range(of: "Using audio device ") {
            // "Using audio device 1: MacBook Pro Speakers"
            let rest = line[r.upperBound...]
            if let colon = rest.firstIndex(of: ":") {
                return .device(rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces))
            }
        }
        if line.contains("Stream STARTED") { return .playing }
        if line.contains("Audio underflow detected") || line.contains("Cleared audio queue after underflow") {
            return .underflow
        }
        if line.contains("Stream started with codec") { return .buffering }
        if line.contains("Disconnected from server") { return .disconnected }
        if line.contains("daemon:Connected to ") { return .connected }
        if line.contains("Connecting to Sendspin server") || line.contains("Reconnecting to ") { return .connecting }
        return nil
    }

    private func apply(_ event: LogEvent) {
        switch event {
        case .device(let name): outputDevice = name
        case .connecting: status = .connecting
        case .connected: status = .connected
        case .disconnected: status = .connecting
        case .buffering: status = .buffering
        case .playing: status = .playing
        case .underflow:
            status = .buffering
            // sendspin re-anchors without always logging a new start; assume recovery unless
            // another underflow follows.
            underflowRecovery?.cancel()
            underflowRecovery = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self, self.status == .buffering else { return }
                self.status = .playing
                self.onChange?()
            }
        }
        onChange?()
    }

    var isRunning: Bool { process?.isRunning == true }
    var pid: Int32? { isRunning ? process?.processIdentifier : nil }

    private static let supportDir = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appending(path: "Receiver")
    private static let pidFile = supportDir.appending(path: "sendspin.pid")
    static let logFile = FileManager.default
        .urls(for: .libraryDirectory, in: .userDomainMask)[0].appending(path: "Logs/Receiver/sendspin.log")

    /// Stops players left running by a previous app instance (e.g. after a crash), so two
    /// players with the same identity don't fight over the MA connection: the one recorded in
    /// the PID file, plus any orphaned `sendspin daemon … --url` (parent gone, so ppid is 1).
    static func killStale() {
        if let text = try? String(contentsOf: pidFile, encoding: .utf8),
           let pid = Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0, isSendspin(pid) {
            kill(pid, SIGTERM)
        }
        try? FileManager.default.removeItem(at: pidFile)
        for pid in orphanedPlayers() { kill(pid, SIGTERM) }
    }

    private static func orphanedPlayers() -> [pid_t] {
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(getuid())]
        var size = 0
        guard sysctl(&mib, 4, nil, &size, nil, 0) == 0, size > 0 else { return [] }
        var procs = [kinfo_proc](repeating: kinfo_proc(), count: size / MemoryLayout<kinfo_proc>.stride)
        guard sysctl(&mib, 4, &procs, &size, nil, 0) == 0 else { return [] }
        return procs.prefix(size / MemoryLayout<kinfo_proc>.stride)
            .filter { $0.kp_eproc.e_ppid == 1 }
            .map { $0.kp_proc.p_pid }
            .filter { pid in
                let args = arguments(of: pid)
                return args.contains("sendspin") && args.contains(" daemon ") && args.contains("--url")
            }
    }

    private static func arguments(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 4096)
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = buffer.count
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return "" }
        return String(decoding: buffer.prefix(size).map { UInt8(bitPattern: $0 == 0 ? 32 : $0) }, as: UTF8.self)
    }

    private static func isSendspin(_ pid: pid_t) -> Bool { arguments(of: pid).contains("sendspin") }

    static func serverURL(forMA base: URL) -> URL? {
        guard let host = base.host() else { return nil }
        var comps = URLComponents()
        comps.scheme = "ws"
        comps.host = host
        comps.port = sendspinPort
        comps.path = "/sendspin"
        return comps.url
    }

    static func arguments(name: String, server: URL) -> [String] {
        ["daemon", "--name", name, "--url", server.absoluteString]
    }

    func start(path: String, name: String, server: URL) {
        let args = Self.arguments(name: name, server: server)
        if isRunning, args == runningArgs { return }
        launch(path: path, args: args)
    }

    /// Restarts with the same settings, e.g. so it picks up a new macOS output device.
    func restart() {
        guard isRunning else { return }
        launch(path: runningPath, args: runningArgs)
    }

    private func launch(path: String, args: [String]) {
        stop()
        guard FileManager.default.isExecutableFile(atPath: path) else {
            lastError = L("Sendspin isn't installed at %@", path)
            onChange?()
            return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        // Tee output: keep the log file and watch it for status changes.
        let log = Self.openLog()
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        let splitter = LineSplitter()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            log?.write(chunk)
            let events = splitter.feed(chunk).compactMap(LocalPlayer.parse)
            guard !events.isEmpty else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.process === p else { return }
                    events.forEach(self.apply)
                }
            }
        }
        p.terminationHandler = { [weak self] proc in
            Task { @MainActor in
                guard let self, self.process === proc else { return }
                self.process = nil
                self.status = .stopped
                if proc.terminationStatus != 0 { self.lastError = L("The player stopped unexpectedly (exit %d)", Int(proc.terminationStatus)) }
                self.onChange?()
            }
        }
        do {
            try p.run()
            process = p
            runningPath = path
            status = .connecting
            outputDevice = nil
            onChange?()
            try? FileManager.default.createDirectory(at: Self.supportDir, withIntermediateDirectories: true)
            try? String(p.processIdentifier).write(to: Self.pidFile, atomically: true, encoding: .utf8)
            runningArgs = args
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            onChange?()
        }
    }

    /// Where `uv tool install sendspin` and Homebrew put the player.
    static let candidatePaths = [
        "\(NSHomeDirectory())/.local/bin/sendspin",
        "/opt/homebrew/bin/sendspin",
        "/usr/local/bin/sendspin",
    ]

    /// First installed copy of the player, if any.
    static func findSendspin() -> String? {
        candidatePaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Appends to the log, starting fresh once it passes 1 MB.
    private static func openLog() -> FileHandle? {
        let fm = FileManager.default
        try? fm.createDirectory(at: logFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: logFile.path))?[.size] as? Int, size > 1_000_000 {
            try? fm.removeItem(at: logFile)
        }
        if !fm.fileExists(atPath: logFile.path) { fm.createFile(atPath: logFile.path, contents: nil) }
        let handle = try? FileHandle(forWritingTo: logFile)
        _ = try? handle?.seekToEnd()
        return handle
    }

    func stop() {
        if process != nil { try? FileManager.default.removeItem(at: Self.pidFile) }
        process?.terminate()
        process = nil
        underflowRecovery?.cancel()
        if status != .stopped {
            status = .stopped
            onChange?()
        }
    }
}

/// Turns a byte stream into complete lines. Used from one pipe-reading thread at a time.
private final class LineSplitter: @unchecked Sendable {
    private var pending = Data()

    func feed(_ chunk: Data) -> [String] {
        pending.append(chunk)
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            lines.append(String(decoding: pending[pending.startIndex..<newline], as: UTF8.self))
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }
}
