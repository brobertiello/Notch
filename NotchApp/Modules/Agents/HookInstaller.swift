import Foundation

/// Installs Notch's Claude Code hooks: a small bridge script in Notch's Application Support
/// folder, referenced from `~/.claude/settings.json`. Merging is pure (unit-tested); writing
/// always backs the file up first and only happens after the owner approved the diff (CLAUDE.md).
enum HookInstaller {
    /// Events Notch listens to, with the hook timeout Claude should allow (seconds).
    /// PermissionRequest is held open while the owner decides from the notch.
    static let events: [(name: String, timeout: Int, usesMatcher: Bool)] = [
        ("SessionStart", 5, true),
        ("SessionEnd", 2, true),
        ("UserPromptSubmit", 5, false),
        ("PreToolUse", 5, true),
        ("PermissionRequest", Int(AgentStore.permissionHold) + 30, true),
        ("Notification", 5, true),
        ("Stop", 5, false),
        ("StopFailure", 5, true),
    ]

    /// `~/Library/Application Support/Notch/agents`
    static func directory() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Notch/agents", isDirectory: true)
    }

    static func bridgeURL(in directory: URL = directory()) -> URL {
        directory.appendingPathComponent("notch-hook")
    }

    static func settingsURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }

    /// The bridge. Forwards stdin to Notch over localhost and prints only what Notch answers
    /// (a PermissionRequest decision or a status line). ALWAYS exits 0: for command hooks exit
    /// code 2 blocks the tool, and curl can exit with 2 — so its status is never passed on.
    /// If Notch isn't running there's no port file / the connection is refused, and Claude
    /// carries on as if the hook weren't there.
    static func bridgeScript(directory: URL = directory(), permissionWait: Int) -> String {
        """
        #!/bin/sh
        # notch-hook — forwards a Claude Code hook event to the Notch app. Installed by Notch.
        # Never blocks Claude: always exits 0; prints only Notch's reply.
        dir='\(directory.path.replacingOccurrences(of: "'", with: "'\\''"))'
        port=$(cat "$dir/port" 2>/dev/null) || exit 0
        token=$(cat "$dir/token" 2>/dev/null) || exit 0
        case "$1" in
          PermissionRequest) wait=\(permissionWait) ;;
          SessionEnd|statusline) wait=1 ;;
          *) wait=2 ;;
        esac
        /usr/bin/curl -s --max-time "$wait" -X POST "http://127.0.0.1:$port/hook?event=$1" \\
          -H "Authorization: Bearer $token" -H "Content-Type: application/json" \\
          -H "X-Notch-Parent-PID: $PPID" -H "X-Notch-Term: ${TERM_PROGRAM:-}" \\
          --data-binary @- 2>/dev/null
        exit 0

        """
    }

    static func command(for event: String, bridge: URL) -> String {
        "\"\(bridge.path)\" \(event)"
    }

    // MARK: Merge (pure, unit-tested)

    enum MergeError: Error, Equatable { case notAnObject, unreadable }

    /// True if the settings already reference the bridge.
    static func isInstalled(settingsText: String, bridge: URL) -> Bool {
        settingsText.contains(bridge.path)
    }

    /// `settingsText` with Notch's hooks (and optionally the status line) added. Existing
    /// settings are kept; an existing `statusLine` is never replaced. When the file has neither
    /// `hooks` nor (a requested) `statusLine`, the keys are inserted before the closing brace so
    /// the rest of the file is untouched; otherwise the JSON is merged and re-serialized.
    static func merged(settingsText: String, bridge: URL, includeStatusLine: Bool) throws -> String {
        let trimmed = settingsText.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = trimmed.isEmpty ? "{}" : trimmed
        guard let object = try? JSONSerialization.jsonObject(with: Data(source.utf8)),
              var settings = object as? [String: Any] else {
            throw (try? JSONSerialization.jsonObject(with: Data(source.utf8), options: .fragmentsAllowed)) == nil
                ? MergeError.unreadable : MergeError.notAnObject
        }
        // (.withoutEscapingSlashes: otherwise the path would appear as "\/Users\/…" and never match.)
        let hooksText = settings["hooks"].flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .withoutEscapingSlashes) }
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
        let needHooks = !hooksText.contains(bridge.path)
        let addStatusLine = includeStatusLine && settings["statusLine"] == nil
        guard needHooks || addStatusLine else { return settingsText }

        var additions: [(key: String, value: Any)] = []
        if needHooks, settings["hooks"] == nil { additions.append(("hooks", hooksObject(bridge: bridge))) }
        if addStatusLine { additions.append(("statusLine", statusLineObject(bridge: bridge))) }
        let onlyNewKeys = !needHooks || settings["hooks"] == nil
        if onlyNewKeys, let inserted = insertKeys(additions, into: source, wasEmpty: settings.isEmpty) { return inserted }

        // General merge: append our groups to existing event arrays.
        if needHooks {
            var hooks = settings["hooks"] as? [String: Any] ?? [:]
            for (event, groups) in hooksObject(bridge: bridge) {
                hooks[event] = (hooks[event] as? [Any] ?? []) + (groups as? [Any] ?? [])
            }
            settings["hooks"] = hooks
        }
        if addStatusLine { settings["statusLine"] = statusLineObject(bridge: bridge) }
        return try serialize(settings)
    }

    /// `settingsText` without Notch's hook groups and status line (for uninstalling).
    static func removed(settingsText: String, bridge: URL) throws -> String {
        guard var settings = try JSONSerialization.jsonObject(with: Data(settingsText.utf8)) as? [String: Any] else {
            throw MergeError.notAnObject
        }
        if var hooks = settings["hooks"] as? [String: Any] {
            for (event, value) in hooks {
                let kept = (value as? [[String: Any]] ?? []).filter { group in
                    !((group["hooks"] as? [[String: Any]]) ?? []).contains { ($0["command"] as? String)?.contains(bridge.path) == true }
                }
                hooks[event] = kept.isEmpty ? nil : kept
            }
            settings["hooks"] = hooks.isEmpty ? nil : hooks
        }
        if let line = settings["statusLine"] as? [String: Any], (line["command"] as? String)?.contains(bridge.path) == true {
            settings["statusLine"] = nil
        }
        return try serialize(settings)
    }

    static func hooksObject(bridge: URL) -> [String: Any] {
        var hooks: [String: Any] = [:]
        for event in events {
            var group: [String: Any] = [
                "hooks": [["type": "command", "command": command(for: event.name, bridge: bridge), "timeout": event.timeout]],
            ]
            if event.usesMatcher { group["matcher"] = "*" }
            hooks[event.name] = [group]
        }
        return hooks
    }

    static func statusLineObject(bridge: URL) -> [String: Any] {
        ["type": "command", "command": command(for: "statusline", bridge: bridge), "padding": 0]
    }

    private static func serialize(_ object: Any) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return conventionalColons(String(decoding: data, as: UTF8.self)) + "\n"
    }

    /// JSONSerialization writes `"key" : value`; settings files conventionally use `"key": value`.
    static func conventionalColons(_ json: String) -> String {
        json.split(separator: "\n", omittingEmptySubsequences: false)
            .map { line in
                line.replacingOccurrences(of: #"^(\s*"(?:[^"\\]|\\.)*") : "#, with: "$1: ", options: .regularExpression)
            }
            .joined(separator: "\n")
    }

    /// Inserts top-level keys just before the object's final `}`, matching 2-space indentation.
    private static func insertKeys(_ additions: [(key: String, value: Any)], into source: String, wasEmpty: Bool) -> String? {
        guard let close = source.lastIndex(of: "}") else { return nil }
        var body = source[..<close]
        while let last = body.last, last.isWhitespace { body.removeLast() }
        var fragments: [String] = []
        for addition in additions {
            guard let data = try? JSONSerialization.data(withJSONObject: addition.value,
                                                         options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else { return nil }
            let value = conventionalColons(String(decoding: data, as: UTF8.self))
                .split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
                .map { $0.offset == 0 ? String($0.element) : "  " + $0.element }
                .joined(separator: "\n")
            fragments.append("  \"\(addition.key)\": \(value)")
        }
        // A lenient trailing comma ({"a": 1,}) is already a separator.
        let separator = wasEmpty || body.last == "," ? "\n" : ",\n"
        let result = String(body) + separator + fragments.joined(separator: ",\n") + "\n}\n"
        return (try? JSONSerialization.jsonObject(with: Data(result.utf8))) == nil ? nil : result
    }

    // MARK: Files

    /// Writes the bridge script (0755) — refreshed at every launch so it matches this build.
    static func writeBridge(directory: URL = directory()) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = bridgeURL(in: directory)
        try bridgeScript(directory: directory, permissionWait: Int(AgentStore.permissionHold) + 20)
            .write(to: url, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    }

    /// Backs up `settings.json` (if present) next to it, then writes `newText`.
    /// Returns the backup's URL.
    @discardableResult
    static func write(_ newText: String, to settings: URL = settingsURL(), now: Date = Date()) throws -> URL? {
        let fm = FileManager.default
        // Validate first: an invalid write must change nothing (not even leave a backup).
        _ = try JSONSerialization.jsonObject(with: Data(newText.utf8))
        // Write through a symlinked settings.json (dotfiles setups) instead of replacing the link.
        let target = settings.resolvingSymlinksInPath()
        var backup: URL?
        if fm.fileExists(atPath: target.path) {
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let base = "settings.json.notch-backup-\(formatter.string(from: now))"
            var url = settings.deletingLastPathComponent().appendingPathComponent(base)
            var counter = 2
            while fm.fileExists(atPath: url.path) {
                url = settings.deletingLastPathComponent().appendingPathComponent("\(base)-\(counter)")
                counter += 1
            }
            try fm.copyItem(at: target, to: url)
            backup = url
        } else {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        try newText.write(to: target, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
        return backup
    }
}
