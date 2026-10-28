import Foundation
import os

/// Runs the bundled mediaremote-adapter through `/usr/bin/perl` (the system binary is entitled
/// to use MediaRemote; see ThirdParty/mediaremote-adapter/VENDORED.md).
///
/// `startStream()` keeps one long-lived `stream` process alive, restarting it with backoff if it
/// exits; after repeated quick failures it gives up and calls `onGiveUp` so the controller can
/// fall back to player notifications. Commands spawn short-lived processes.
@MainActor
final class AdapterRunner {
    struct Paths: Sendable {
        let script: URL
        let framework: URL
        let testClient: URL

        /// `Notch.app/Contents/Resources/MediaRemoteAdapter/…`
        static func bundled(in bundle: Bundle = .main) -> Paths? {
            guard let dir = bundle.resourceURL?.appendingPathComponent("MediaRemoteAdapter", isDirectory: true) else { return nil }
            let paths = Paths(script: dir.appendingPathComponent("mediaremote-adapter.pl"),
                              framework: dir.appendingPathComponent("MediaRemoteAdapter.framework", isDirectory: true),
                              testClient: dir.appendingPathComponent("MediaRemoteAdapterTestClient"))
            let fm = FileManager.default
            guard fm.fileExists(atPath: paths.script.path), fm.fileExists(atPath: paths.framework.path),
                  fm.fileExists(atPath: paths.testClient.path) else { return nil }
            return paths
        }

        func arguments(_ command: [String]) -> [String] {
            [script.path, framework.path, testClient.path] + command
        }
    }

    /// MediaRemote command IDs accepted by `send` (adapter README).
    enum Command: Int {
        case play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5
    }

    nonisolated static let perl = URL(fileURLWithPath: "/usr/bin/perl")

    /// One complete stdout line of the stream, delivered on the main actor in order.
    var onLine: ((Data) -> Void)?
    var onGiveUp: (() -> Void)?

    nonisolated private let paths: Paths
    private var streamProcess: Process?
    private var wantsStream = false
    private var restartTask: Task<Void, Never>?
    private var recentFailures = 0
    private var streamStartedAt = Date.distantPast

    private static let maxQuickFailures = 5
    /// A stream that ran at least this long counts as healthy and resets the failure count.
    private static let healthyRunTime: TimeInterval = 60

    init(paths: Paths) {
        self.paths = paths
    }

    // MARK: Self-test

    /// `test` exits 0 when MediaRemote access works. False on failure, timeout or cancellation
    /// (cancelling the calling task kills the test, so a disabled module leaves nothing running).
    nonisolated func runTest(timeout: Duration = .seconds(5)) async -> Bool {
        await Self.run(paths.arguments(["test"]), timeout: timeout) == 0
    }

    /// Runs `perl <args>` to completion and returns its exit status; nil if it couldn't start,
    /// timed out, or the task was cancelled. A process that ignores SIGTERM is SIGKILLed.
    nonisolated private static func run(_ arguments: [String], timeout: Duration) async -> Int32? {
        let process = Process()
        process.executableURL = perl
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let once = OnceFlag()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                process.terminationHandler = { process in
                    if once.claim() { continuation.resume(returning: process.terminationStatus) }
                }
                do {
                    try process.run()
                } catch {
                    if once.claim() { continuation.resume(returning: nil) }
                    return
                }
                Task.detached {
                    try? await Task.sleep(for: timeout)
                    if once.claim() {
                        terminate(process)
                        continuation.resume(returning: nil)
                    }
                }
            }
        } onCancel: {
            terminate(process)
        }
    }

    /// SIGTERM, then SIGKILL if the process is still alive a second later.
    nonisolated private static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        Task.detached {
            try? await Task.sleep(for: .seconds(1))
            if process.isRunning { Darwin.kill(pid, SIGKILL) }
        }
    }

    // MARK: Stream

    func startStream() {
        wantsStream = true
        recentFailures = 0
        launchStream()
    }

    func stopStream() {
        wantsStream = false
        restartTask?.cancel()
        restartTask = nil
        if let process = streamProcess {
            streamProcess = nil
            (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
            Self.closeWatchdog(of: process)
        }
    }

    /// Runs the stream under `sh`, which also watches its stdin: the write end of that pipe is
    /// held only by Notch, so if Notch exits for any reason (quit, crash, SIGKILL) the kernel
    /// closes it, `read` returns, and Perl is killed instead of being orphaned.
    private static let watchdogScript = """
    "$@" &
    child=$!
    trap 'kill "$child" 2>/dev/null' EXIT HUP INT TERM
    ( read -r _ ; kill "$child" 2>/dev/null ) <&0 &
    wait "$child"
    """

    /// Closing the watchdog pipe ends the `read` subshell once the stream is done.
    private static func closeWatchdog(of process: Process) {
        try? (process.standardInput as? Pipe)?.fileHandleForWriting.close()
    }

    private func launchStream() {
        guard wantsStream, streamProcess == nil else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.watchdogScript, "sh", Self.perl.path]
            + paths.arguments(["stream", "--micros", "--debounce=100"])
        process.standardInput = Pipe()
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice

        let splitter = LineSplitter()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let lines = splitter.append(chunk)
            guard !lines.isEmpty else { return }
            // DispatchQueue.main (not Task) keeps lines in order.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.streamProcess === process else { return }
                    lines.forEach { self.onLine?($0) }
                }
            }
        }
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.streamDidExit(process, status: status) }
            }
        }

        do {
            try process.run()
            streamProcess = process
            streamStartedAt = Date()
        } catch {
            Logger.media.error("Adapter stream failed to launch: \(error.localizedDescription)")
            streamDidExit(process, status: -1)
        }
    }

    private func streamDidExit(_ process: Process, status: Int32) {
        Self.closeWatchdog(of: process)
        guard wantsStream else { return }
        if streamProcess === process { streamProcess = nil }
        (process.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil

        if Date().timeIntervalSince(streamStartedAt) >= Self.healthyRunTime { recentFailures = 0 }
        recentFailures += 1
        Logger.media.error("Adapter stream exited (status \(status)), failure \(self.recentFailures)")
        guard recentFailures < Self.maxQuickFailures else {
            wantsStream = false
            onGiveUp?()
            return
        }
        let delay = min(pow(2, Double(recentFailures - 1)), 30)
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.launchStream()
        }
    }

    // MARK: Commands

    /// Sends a MediaRemote command and returns once it has been delivered (3 s timeout).
    nonisolated func send(_ command: Command) async {
        if await Self.run(paths.arguments(["send", String(command.rawValue)]), timeout: Self.commandTimeout) != 0 {
            Logger.media.error("Adapter send \(command.rawValue) failed")
        }
    }

    nonisolated func seek(to seconds: TimeInterval) async {
        let micros = String(Int64(max(0, seconds) * 1_000_000))
        if await Self.run(paths.arguments(["seek", micros]), timeout: Self.commandTimeout) != 0 {
            Logger.media.error("Adapter seek failed")
        }
    }

    nonisolated private static let commandTimeout: Duration = .seconds(3)
}

/// Splits a byte stream into newline-terminated lines. Only used from one pipe's readability
/// handler, which the system calls serially.
private final class LineSplitter: @unchecked Sendable {
    private var buffer = Data()

    func append(_ chunk: Data) -> [Data] {
        buffer.append(chunk)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            if !line.isEmpty { lines.append(Data(line)) }
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        return lines
    }
}

/// Resumes a continuation exactly once across racing callbacks.
private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}

extension Logger {
    static let media = Logger(subsystem: "com.brobertiello.notch", category: "media")
}
