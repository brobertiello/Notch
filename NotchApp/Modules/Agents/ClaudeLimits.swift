import Foundation
import os

/// The account's 5-hour and weekly limits for every session, desktop included. Claude Code has
/// the readings (`$.session.usage()`), but only terminal sessions pass them to a status line, so
/// Notch writes a tiny Claude Code mod that saves them to `limits.json` whenever they move, and
/// watches that file. No sign-in, Keychain or network involved; the mod reads nothing else and
/// changes nothing.
enum ClaudeLimitsMod {
    static let name = "notch-limits"

    /// `~/Library/Application Support/Notch/claude-mod/notch-limits` — named in
    /// `CLAUDE_CODE_PLUGIN_DIRS` so every Claude Code session loads it.
    static func directory() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Notch/claude-mod/\(name)", isDirectory: true)
    }

    /// Where the mod writes and Notch reads.
    static func limitsFile() -> URL {
        HookInstaller.directory().appendingPathComponent("limits.json")
    }

    /// The mod's files, path → contents.
    static func files(limitsFile: URL = limitsFile()) -> [String: String] {
        let path = limitsFile.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return [
            ".claude-plugin/plugin.json": """
            { "name": "\(name)", "version": "0.1.0", "description": "Passes the 5-hour and weekly plan limits to the Notch app." }

            """,
            "hooks/hooks.json": """
            { "modules": ["./register.ts"] }

            """,
            "hooks/register.ts": """
            import type { EngineInterface, Register } from 'claude-code'

            // Written by the Notch app. Saves Claude Code's plan-limit readings (5-hour, weekly) to a
            // file Notch watches, whenever they move. Reads nothing else and changes nothing.
            const FILE = "\(path)"

            type Limit = { kind: string; percentUsed: number; resetsAt?: string }

            async function save($: EngineInterface, limits: Limit[]) {
              if (limits.length === 0) return
              const windows: Record<string, { percentUsed: number; resetsAt: string | null }> = {}
              for (const limit of limits) windows[limit.kind] = { percentUsed: limit.percentUsed, resetsAt: limit.resetsAt ?? null }
              try {
                await $.fs.write(FILE, JSON.stringify({ updatedAt: await $.clock.now(), windows }))
              } catch {
                // Notch isn't installed any more, or the folder is gone: nothing to tell.
              }
            }

            export const register: Register = on => {
              on('session.start', async ($, e, next) => {
                const started = await next(e)
                try {
                  await save($, (await $.session.usage()).rateLimits)
                } catch {}
                return started
              })
              on('session.measure', async ($, e, next) => {
                if (e.changed.includes('rateLimits')) await save($, e.rateLimits)
                return next(e)
              })
            }

            """,
        ]
    }

    /// Writes the mod — only files whose contents changed, so a running session isn't reloaded for nothing.
    static func write(to directory: URL = directory()) throws {
        let fm = FileManager.default
        for (relative, contents) in files() {
            let url = directory.appendingPathComponent(relative)
            if (try? String(contentsOf: url, encoding: .utf8)) == contents { continue }
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try contents.write(to: url, atomically: true, encoding: .utf8)
        }
    }
}

/// `limits.json` → `AgentLimits`. Pure — tested.
enum ClaudeLimitsFile {
    /// `{"updatedAt": 1800000000000, "windows": {"five_hour": {"percentUsed": 23.5, "resetsAt": "…"}, "seven_day": {…}}}`
    static func limits(from data: Data) -> AgentLimits? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let windows = object["windows"] as? [String: Any] else { return nil }
        func window(_ kind: String) -> (Double?, Date?) {
            let entry = windows[kind] as? [String: Any]
            return ((entry?["percentUsed"] as? NSNumber)?.doubleValue, (entry?["resetsAt"] as? String).flatMap(date))
        }
        let (fiveHour, fiveHourResets) = window("five_hour")
        let (sevenDay, sevenDayResets) = window("seven_day")
        guard fiveHour != nil || sevenDay != nil else { return nil }
        let updated = (object["updatedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } ?? Date()
        return AgentLimits(fiveHourPercent: fiveHour, fiveHourResetsAt: fiveHourResets,
                           sevenDayPercent: sevenDay, sevenDayResetsAt: sevenDayResets, updatedAt: updated)
    }

    static func date(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

/// Watches `limits.json` (event-driven, a dispatch source on the file and its folder) and reports
/// each new reading.
@MainActor
final class ClaudeLimitsWatcher {
    var onLimits: ((AgentLimits) -> Void)?

    private let file: URL
    private var folderSource: DispatchSourceFileSystemObject?
    private var fileSource: DispatchSourceFileSystemObject?

    init(file: URL = ClaudeLimitsMod.limitsFile()) {
        self.file = file
    }

    func start() {
        guard folderSource == nil else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The folder: the file being created, replaced or removed. The file: written in place.
        folderSource = source(for: file.deletingLastPathComponent(), events: .write)
        watchFile()
        read()
    }

    func stop() {
        folderSource?.cancel()
        fileSource?.cancel()
        folderSource = nil
        fileSource = nil
    }

    private func watchFile() {
        fileSource?.cancel()
        fileSource = source(for: file, events: [.write, .extend, .delete, .rename])
    }

    private func source(for url: URL, events: DispatchSource.FileSystemEvent) -> DispatchSourceFileSystemObject? {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: events, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Replaced or removed: watch whatever is at the path now.
                if url == self.file, source.data.contains(.delete) || source.data.contains(.rename) { self.watchFile() }
                if url != self.file, self.fileSource == nil { self.watchFile() }
                self.read()
            }
        }
        source.setCancelHandler { close(fd) }
        source.activate()
        return source
    }

    private func read() {
        guard let data = try? Data(contentsOf: file), let limits = ClaudeLimitsFile.limits(from: data) else { return }
        onLimits?(limits)
    }
}

/// Which limit warnings are due. Pure — tested.
enum LimitWarnings {
    enum Window: String, Sendable { case fiveHour, weekly }
    static let thresholds: [Double] = [80, 95]

    struct Warning: Equatable, Sendable {
        var window: Window
        var threshold: Double
        var percent: Double
        var resetsAt: Date?
        /// One warning per threshold per limit window.
        var key: String { "\(window.rawValue)-\(Int(threshold))-\(resetsAt.map { Int($0.timeIntervalSince1970 / 60) } ?? 0)" }
    }

    /// The highest threshold crossed in each window that hasn't been announced.
    static func due(_ limits: AgentLimits, announced: Set<String>) -> [Warning] {
        let windows: [(Window, Double?, Date?)] = [(.fiveHour, limits.fiveHourPercent, limits.fiveHourResetsAt),
                                                   (.weekly, limits.sevenDayPercent, limits.sevenDayResetsAt)]
        return windows.compactMap { window, percent, resets in
            guard let percent, let threshold = thresholds.last(where: { percent >= $0 }) else { return nil }
            let warning = Warning(window: window, threshold: threshold, percent: percent, resetsAt: resets)
            return announced.contains(warning.key) ? nil : warning
        }
    }
}
