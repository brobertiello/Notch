import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents + CLAUDE.md ("never write to ~/.claude/settings.json without showing the
/// diff and getting confirmation; back it up first"). `HookInstaller.merged/removed` are pure;
/// `write` is only ever pointed at a temporary directory here — never the real ~/.claude.

// MARK: - Helpers

private let bridge = URL(fileURLWithPath: "/tmp/NotchTests/Application Support/Notch/agents/notch-hook")

private func parse(_ text: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
}

private func merge(_ text: String, statusLine: Bool = true) throws -> String {
    try HookInstaller.merged(settingsText: text, bridge: bridge, includeStatusLine: statusLine)
}

private func groups(_ settings: [String: Any], _ event: String) -> [[String: Any]] {
    (settings["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
}

private func commands(_ group: [String: Any]) -> [String] {
    (group["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String }
}

private func isOurs(_ group: [String: Any]) -> Bool {
    commands(group).contains { $0.contains(bridge.path) }
}

/// Every event Notch listens to has exactly one group of ours with the right command/timeout.
private func expectAllOurHooks(_ settings: [String: Any], sourceLocation: SourceLocation = #_sourceLocation) {
    for event in HookInstaller.events {
        let ours = groups(settings, event.name).filter(isOurs)
        #expect(ours.count == 1, "\(event.name)", sourceLocation: sourceLocation)
        guard let group = ours.first, let hook = (group["hooks"] as? [[String: Any]])?.first else { continue }
        #expect(hook["type"] as? String == "command", sourceLocation: sourceLocation)
        #expect(hook["command"] as? String == HookInstaller.command(for: event.name, bridge: bridge), sourceLocation: sourceLocation)
        #expect(hook["timeout"] as? Int == event.timeout, sourceLocation: sourceLocation)
        #expect((group["matcher"] as? String) == (event.usesMatcher ? "*" : nil), sourceLocation: sourceLocation)
    }
}

/// 2-space indentation and `"key": value` (not JSONSerialization's `"key" : value`).
private func expectConventionalStyle(_ text: String, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(!text.contains("\" : "), sourceLocation: sourceLocation)
    #expect(!text.contains("\t"), sourceLocation: sourceLocation)
    for line in text.split(separator: "\n") {
        let indent = line.prefix { $0 == " " }.count
        #expect(indent % 2 == 0, "odd indent: \(line)", sourceLocation: sourceLocation)
    }
}

private let realistic = """
{
  "$schema": "https://json.schemastore.org/claude-code-settings.json",
  "model": "opus",
  "permissions": {
    "allow": [
      "Bash(npm test)",
      "Read(~/.zshrc)"
    ],
    "deny": [],
    "defaultMode": "default"
  },
  "env": {
    "CLAUDE_CODE_ENABLE_TELEMETRY": "0"
  },
  "includeCoAuthoredBy": false,
  "enabledPlugins": {
    "github@claude-plugins": true
  }
}

"""

private let withHooks = """
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [{ "type": "command", "command": "~/bin/audit.sh", "timeout": 10 }]
      }
    ],
    "PostToolUse": [
      { "matcher": "*", "hooks": [{ "type": "command", "command": "echo done" }] }
    ]
  },
  "model": "opus"
}
"""

private let userStatusLine = #"{"type":"command","command":"~/.claude/statusline.sh"}"#

private func makeTempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("NotchHookInstallerTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func posixMode(_ url: URL) throws -> Int {
    try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
}

// MARK: - Hook table

@Suite("HookInstaller.events / hooksObject")
struct HookInstallerTableTests {
    @Test func eventsMatchWhatTheDecoderUnderstands() {
        let installed = Set(HookInstaller.events.map(\.name))
        #expect(installed.count == HookInstaller.events.count)
        #expect(installed == Set(HookEvent.Name.allCases.map(\.rawValue)))
    }

    @Test func everyEventHasAPositiveTimeout() {
        for event in HookInstaller.events { #expect(event.timeout > 0, "\(event.name)") }
    }

    @Test func permissionRequestOutlastsTheHold() throws {
        let permission = try #require(HookInstaller.events.first { $0.name == "PermissionRequest" })
        #expect(TimeInterval(permission.timeout) > AgentStore.permissionHold)
    }

    @Test func hooksObjectHasEveryEvent() {
        let object = HookInstaller.hooksObject(bridge: bridge)
        #expect(Set(object.keys) == Set(HookInstaller.events.map(\.name)))
        expectAllOurHooks(["hooks": object])
    }

    @Test func commandQuotesThePath() {
        #expect(HookInstaller.command(for: "Stop", bridge: bridge) == "\"\(bridge.path)\" Stop")
        let line = HookInstaller.statusLineObject(bridge: bridge)
        #expect(line["command"] as? String == "\"\(bridge.path)\" statusline")
        #expect(line["type"] as? String == "command")
    }

    @Test func conventionalColons() {
        let input = "{\n  \"a\" : 1,\n  \"b\\\" : x\" : \"c : d\",\n  \"e\" : {\n    \"f\" : [\n      \"g\"\n    ]\n  }\n}"
        let expected = "{\n  \"a\": 1,\n  \"b\\\" : x\": \"c : d\",\n  \"e\": {\n    \"f\": [\n      \"g\"\n    ]\n  }\n}"
        #expect(HookInstaller.conventionalColons(input) == expected)
        #expect(HookInstaller.conventionalColons(expected) == expected)
    }
}

// MARK: - merged

@Suite("HookInstaller.merged")
struct HookInstallerMergeTests {
    @Test(arguments: ["", "  \n", "{}", "{ }", "{\n}\n"])
    func intoEmptySettings(_ text: String) throws {
        let out = try merge(text)
        let settings = try parse(out)
        #expect(Set(settings.keys) == ["hooks", "statusLine"])
        expectAllOurHooks(settings)
        let line = try #require(settings["statusLine"] as? [String: Any])
        #expect(line["command"] as? String == HookInstaller.command(for: "statusline", bridge: bridge))
        #expect(line["padding"] as? Int == 0)
        expectConventionalStyle(out)
        #expect(out.hasPrefix("{\n  \""))
        #expect(out.hasSuffix("}\n"))
        #expect(HookInstaller.isInstalled(settingsText: out, bridge: bridge))
    }

    @Test func intoRealisticSettingsWithoutHooks() throws {
        let out = try merge(realistic)
        let before = try parse(realistic)
        let after = try parse(out)

        // Every existing key kept with the same value; only ours added.
        #expect(Set(after.keys) == Set(before.keys).union(["hooks", "statusLine"]))
        for (key, value) in before {
            #expect(NSDictionary(dictionary: [key: value]).isEqual(to: [key: after[key] as Any]), "\(key)")
        }
        expectAllOurHooks(after)

        // The original text up to the insertion point is byte-identical.
        let close = try #require(realistic.lastIndex(of: "}"))
        var head = realistic[..<close]
        while head.last?.isWhitespace == true { head.removeLast() }
        #expect(out.hasPrefix(head + ",\n  \"hooks\": {\n"))
        #expect(Data(out.utf8).prefix(head.utf8.count) == Data(head.utf8))
        expectConventionalStyle(out)
        #expect(out.contains("\n    \"PermissionRequest\": [\n"))
        #expect(out.hasSuffix("\n}\n"))
    }

    @Test func singleLineObject() throws {
        let out = try merge(#"{"model":"opus"}"#, statusLine: false)
        let settings = try parse(out)
        #expect(settings["model"] as? String == "opus")
        expectAllOurHooks(settings)
        #expect(out.hasPrefix(#"{"model":"opus","#))
    }

    @Test func intoExistingHooks() throws {
        let out = try merge(withHooks)
        let settings = try parse(out)
        #expect(settings["model"] as? String == "opus")
        expectAllOurHooks(settings)

        let pre = groups(settings, "PreToolUse")
        #expect(pre.count == 2)
        #expect(pre.first.map(commands) == ["~/bin/audit.sh"])
        #expect(pre.first?["matcher"] as? String == "Bash")
        #expect(pre.last.map(isOurs) == true) // appended after the user's group

        let post = groups(settings, "PostToolUse")
        #expect(post.count == 1)
        #expect(post.first.map(commands) == ["echo done"])
        expectConventionalStyle(out)
    }

    @Test func existingStatusLineNeverReplaced() throws {
        for text in [#"{"statusLine":\#(userStatusLine)}"#,
                     #"{"statusLine":\#(userStatusLine),"hooks":{"Stop":[]}}"#] {
            let settings = try parse(try merge(text, statusLine: true))
            let line = try #require(settings["statusLine"] as? [String: Any])
            #expect(line["command"] as? String == "~/.claude/statusline.sh")
            expectAllOurHooks(settings)
        }
    }

    @Test func withoutStatusLine() throws {
        for text in ["{}", realistic, withHooks] {
            let settings = try parse(try merge(text, statusLine: false))
            #expect(settings["statusLine"] == nil)
            expectAllOurHooks(settings)
        }
    }

    @Test func idempotent() throws {
        for text in ["", "{}", realistic, withHooks] {
            let once = try merge(text)
            #expect(try merge(once) == once)
            #expect(try merge(once, statusLine: false) == once)
        }
    }

    @Test(arguments: ["{", "not json", #"{"a":}"#, "{\"a\":1 /* comment */}"])
    func invalidJSONThrows(_ text: String) {
        #expect(throws: HookInstaller.MergeError.unreadable) { try merge(text) }
    }

    /// Newer Foundation's JSONSerialization accepts a trailing comma; the insertion must not add
    /// a second one (`,,`).
    @Test func trailingCommaInputStillYieldsValidJSON() throws {
        let out = try merge("{\"model\":\"opus\",}")
        #expect(throws: Never.self) { _ = try parse(out) }
        #expect(!out.contains(",,"))
    }

    @Test func statusLineCanBeAddedAfterHooks() throws {
        let hooksOnly = try merge("{}", statusLine: false)
        let both = try merge(hooksOnly, statusLine: true)
        let object = try #require(try parse(both) as? [String: Any])
        #expect(object["statusLine"] != nil)
        #expect(try merge(both, statusLine: true) == both)
    }

    @Test(arguments: ["[]", #"[{"hooks":{}}]"#, #""settings""#, "42", "null"])
    func nonObjectThrowsNotAnObject(_ text: String) {
        #expect(throws: HookInstaller.MergeError.notAnObject) { try merge(text) }
    }
}

// MARK: - removed / isInstalled

@Suite("HookInstaller.removed")
struct HookInstallerRemoveTests {
    @Test func stripsOnlyOurGroups() throws {
        let installed = try merge(withHooks)
        let out = try HookInstaller.removed(settingsText: installed, bridge: bridge)
        let settings = try parse(out)
        #expect(!HookInstaller.isInstalled(settingsText: out, bridge: bridge))
        #expect(settings["model"] as? String == "opus")
        #expect(settings["statusLine"] == nil)
        let hooks = try #require(settings["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == ["PreToolUse", "PostToolUse"])
        #expect(groups(settings, "PreToolUse").map(commands) == [["~/bin/audit.sh"]])
        #expect(groups(settings, "PostToolUse").map(commands) == [["echo done"]])
        expectConventionalStyle(out)
    }

    @Test func roundTripsRealisticSettings() throws {
        let out = try HookInstaller.removed(settingsText: try merge(realistic), bridge: bridge)
        #expect(NSDictionary(dictionary: try parse(out)).isEqual(to: try parse(realistic)))
    }

    @Test func emptyAfterRemoval() throws {
        let out = try HookInstaller.removed(settingsText: try merge("{}"), bridge: bridge)
        #expect(try parse(out).isEmpty)
    }

    @Test func keepsSomeoneElsesStatusLine() throws {
        let installed = try merge(#"{"statusLine":\#(userStatusLine)}"#)
        let settings = try parse(try HookInstaller.removed(settingsText: installed, bridge: bridge))
        #expect((settings["statusLine"] as? [String: Any])?["command"] as? String == "~/.claude/statusline.sh")
        #expect(settings["hooks"] == nil)
    }

    @Test func mixedGroupWithOurCommandIsRemovedWhole() throws {
        let text = """
        {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"\\"\(bridge.path)\\" Stop"},\
        {"type":"command","command":"say done"}]},{"hooks":[{"type":"command","command":"afplay x.aiff"}]}]}}
        """
        let settings = try parse(try HookInstaller.removed(settingsText: text, bridge: bridge))
        #expect(groups(settings, "Stop").map(commands) == [["afplay x.aiff"]])
    }

    @Test func nothingToRemove() throws {
        let settings = try parse(try HookInstaller.removed(settingsText: realistic, bridge: bridge))
        #expect(NSDictionary(dictionary: settings).isEqual(to: try parse(realistic)))
    }

    @Test func nonObjectThrows() {
        #expect(throws: HookInstaller.MergeError.notAnObject) {
            try HookInstaller.removed(settingsText: "[]", bridge: bridge)
        }
        #expect(throws: (any Error).self) { try HookInstaller.removed(settingsText: "{", bridge: bridge) }
    }

    @Test func isInstalled() throws {
        #expect(!HookInstaller.isInstalled(settingsText: realistic, bridge: bridge))
        #expect(!HookInstaller.isInstalled(settingsText: withHooks, bridge: bridge))
        #expect(HookInstaller.isInstalled(settingsText: try merge(realistic), bridge: bridge))
        let other = URL(fileURLWithPath: "/tmp/Elsewhere/notch-hook")
        #expect(!HookInstaller.isInstalled(settingsText: try merge(realistic), bridge: other))
    }
}

// MARK: - Files (temporary directories only)

@Suite("HookInstaller files")
struct HookInstallerFileTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func backupName(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "settings.json.notch-backup-\(formatter.string(from: date))"
    }

    @Test func writeBacksUpThenWrites() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appendingPathComponent("settings.json")
        try realistic.write(to: settings, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: settings.path)

        let newText = try merge(realistic)
        let backup = try #require(try HookInstaller.write(newText, to: settings, now: now))
        #expect(backup.deletingLastPathComponent().standardizedFileURL == dir.standardizedFileURL)
        #expect(backup.lastPathComponent == backupName(now))
        #expect(try Data(contentsOf: backup) == Data(realistic.utf8))
        #expect(try String(contentsOf: settings, encoding: .utf8) == newText)
        #expect(try posixMode(settings) == 0o600)
    }

    @Test func writeWithoutExistingFileCreatesIt() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appendingPathComponent("nested/.claude/settings.json")
        let backup = try HookInstaller.write("{}\n", to: settings, now: now)
        #expect(backup == nil)
        #expect(try String(contentsOf: settings, encoding: .utf8) == "{}\n")
        #expect(try posixMode(settings) == 0o600)
    }

    @Test func invalidNewJSONIsRefused() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appendingPathComponent("settings.json")
        try realistic.write(to: settings, atomically: true, encoding: .utf8)
        #expect(throws: (any Error).self) { try HookInstaller.write("{ \"hooks\": ", to: settings, now: now) }
        #expect(try String(contentsOf: settings, encoding: .utf8) == realistic)
    }

    @Test func successiveWritesKeepEachBackup() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = dir.appendingPathComponent("settings.json")
        try "{}".write(to: settings, atomically: true, encoding: .utf8)
        let installed = try merge("{}")
        let first = try #require(try HookInstaller.write(installed, to: settings, now: now))
        let second = try #require(try HookInstaller.write(try HookInstaller.removed(settingsText: installed, bridge: bridge),
                                                          to: settings, now: now.addingTimeInterval(60)))
        #expect(first != second)
        #expect(try String(contentsOf: first, encoding: .utf8) == "{}")
        #expect(try String(contentsOf: second, encoding: .utf8) == installed)
    }

    @Test func writeBridgeIsExecutableAndWaitsLessThanTheHookTimeout() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try HookInstaller.writeBridge(directory: dir)
        let url = HookInstaller.bridgeURL(in: dir)
        #expect(try posixMode(url) == 0o755)
        let script = try String(contentsOf: url, encoding: .utf8)
        #expect(script.hasPrefix("#!/bin/sh\n"))
        #expect(script.contains("dir='\(dir.path)'"))

        let permission = try #require(HookInstaller.events.first { $0.name == "PermissionRequest" })
        let wait = try #require(script.firstMatch(of: /PermissionRequest\) wait=(\d+)/).flatMap { Int($0.output.1) })
        #expect(TimeInterval(wait) > AgentStore.permissionHold)
        #expect(wait < permission.timeout)
    }

    @Test func bridgeScriptAlwaysExitsZero() {
        let script = HookInstaller.bridgeScript(directory: URL(fileURLWithPath: "/tmp/x"), permissionWait: 7)
        #expect(script.contains("PermissionRequest) wait=7 ;;"))
        #expect(script.contains("|| exit 0"))
        #expect(script.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("exit 0"))
        #expect(script.contains("http://127.0.0.1:$port/hook?event=$1"))
    }
}
