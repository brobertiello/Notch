import Foundation
import Testing
@testable import Notch

/// Spec: Agents — plan limits from the usage endpoint with 80 / 95 % warnings, subagents under
/// their session, and hook updates that add only the missing events.

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let bridge = URL(fileURLWithPath: "/tmp/NotchTests/Application Support/Notch/agents/notch-hook")

struct ClaudeLimitsTests {
    @Test func readsTheModsFile() throws {
        let body = #"{"updatedAt":1800000000000,"windows":{"five_hour":{"percentUsed":37,"resetsAt":"2026-10-30T20:59:59.943Z"},"seven_day":{"percentUsed":12.5,"resetsAt":null}}}"#
        let limits = try #require(ClaudeLimitsFile.limits(from: Data(body.utf8)))
        #expect(limits.fiveHourPercent == 37)
        #expect(limits.sevenDayPercent == 12.5)
        #expect(limits.fiveHourResetsAt == ClaudeLimitsFile.date("2026-10-30T20:59:59.943Z"))
        #expect(limits.sevenDayResetsAt == nil)
        #expect(limits.updatedAt == t0)
        #expect(ClaudeLimitsFile.limits(from: Data(#"{"windows":{"spend_limit":{"percentUsed":3}}}"#.utf8)) == nil)
    }

    @Test func modWritesToTheWatchedFile() throws {
        let file = URL(fileURLWithPath: "/tmp/Notch Tests/limits.json")
        let files = ClaudeLimitsMod.files(limitsFile: file)
        #expect(Set(files.keys) == [".claude-plugin/plugin.json", "hooks/hooks.json", "hooks/register.ts"])
        let module = try #require(files["hooks/register.ts"])
        #expect(module.contains(#"const FILE = "/tmp/Notch Tests/limits.json""#))
        #expect(module.contains("'session.measure'"))
        // The manifest and module list are valid JSON.
        for name in [".claude-plugin/plugin.json", "hooks/hooks.json"] {
            #expect((try? JSONSerialization.jsonObject(with: Data(files[name]!.utf8))) != nil, "\(name)")
        }
    }

    @Test func installerNamesTheModFolderOnce() throws {
        let mod = URL(fileURLWithPath: "/tmp/NotchTests/claude-mod/notch-limits")
        let other = #"{"env":{"CLAUDE_CODE_PLUGIN_DIRS":"/opt/mods"}}"#
        let merged = try HookInstaller.merged(settingsText: other, bridge: bridge, includeStatusLine: false, modDirectory: mod)
        let env = try #require((try JSONSerialization.jsonObject(with: Data(merged.utf8)) as? [String: Any])?["env"] as? [String: Any])
        #expect(env["CLAUDE_CODE_PLUGIN_DIRS"] as? String == "/opt/mods:\(mod.path)")
        #expect(!HookInstaller.pluginDirMissing(settingsText: merged, directory: mod))
        #expect(try HookInstaller.merged(settingsText: merged, bridge: bridge, includeStatusLine: false, modDirectory: mod) == merged)
        // Uninstalling takes only Notch's folder out.
        let removed = try HookInstaller.removed(settingsText: merged, bridge: bridge, modDirectory: mod)
        let left = (try JSONSerialization.jsonObject(with: Data(removed.utf8)) as? [String: Any])?["env"] as? [String: Any]
        #expect(left?["CLAUDE_CODE_PLUGIN_DIRS"] as? String == "/opt/mods")
    }
}

struct LimitWarningTests {
    @Test func warningsOncePerThresholdAndWindow() {
        let resets = t0.addingTimeInterval(3600)
        var limits = AgentLimits(fiveHourPercent: 82, fiveHourResetsAt: resets, sevenDayPercent: 40, sevenDayResetsAt: nil, updatedAt: t0)
        let first = LimitWarnings.due(limits, announced: [])
        #expect(first.map(\.threshold) == [80])
        #expect(LimitWarnings.due(limits, announced: Set(first.map(\.key))).isEmpty)
        limits.fiveHourPercent = 96
        limits.sevenDayPercent = 81
        let next = LimitWarnings.due(limits, announced: Set(first.map(\.key)))
        #expect(next.map(\.threshold) == [95, 80])
        // A new 5-hour window warns again.
        limits.fiveHourPercent = 85
        limits.fiveHourResetsAt = resets.addingTimeInterval(5 * 3600)
        #expect(LimitWarnings.due(limits, announced: Set((first + next).map(\.key))).map(\.window) == [.fiveHour])
    }
}

struct SubagentTests {
    private func event(_ name: HookEvent.Name, tool: String? = nil, summary: String? = nil, agent: String? = nil,
                       type: String? = nil, message: String? = nil, time: TimeInterval = 0) -> HookEvent {
        HookEvent(name: name, sessionID: "s1", cwd: "/x/api", toolName: tool, toolSummary: summary, message: nil,
                  notificationType: nil, permissionSuggestions: nil, receivedAt: t0.addingTimeInterval(time),
                  claudePID: nil, termProgram: nil, agentID: agent, agentType: type, lastAssistantMessage: message)
    }

    @Test @MainActor func subagentLifecycle() throws {
        var s = AgentStore.reduce(nil, event(.userPromptSubmit), host: nil)
        s = AgentStore.reduce(s, event(.preToolUse, tool: "Task", summary: "Find the decoder", time: 1), host: nil)
        s = AgentStore.reduce(s, event(.subagentStart, agent: "a1", type: "Explore", time: 2), host: nil)
        let statusBefore = s?.statusText
        s = AgentStore.reduce(s, event(.preToolUse, tool: "Grep", summary: "HookEvent", agent: "a1", type: "Explore", time: 3), host: nil)
        var agent = try #require(s?.subagents.first)
        #expect(agent.type == "Explore")
        #expect(agent.task == "Find the decoder")
        #expect(agent.lastTool == "Grep · HookEvent")
        #expect(agent.isRunning)
        // The subagent's tool call doesn't take over the main session's status or tail.
        #expect(s?.statusText == statusBefore)
        #expect(s?.recent.contains { $0.tool == "Grep" } == false)

        s = AgentStore.reduce(s, event(.subagentStop, agent: "a1", type: "Explore", message: "Found it in HookDecoding.swift", time: 9), host: nil)
        agent = try #require(s?.subagents.first)
        #expect(!agent.isRunning)
        #expect(agent.result == "Found it in HookDecoding.swift")
        #expect(AgentText.elapsed(from: agent.startedAt, to: agent.finishedAt!) == "7s")

        // The next prompt clears finished subagents.
        s = AgentStore.reduce(s, event(.userPromptSubmit, time: 20), host: nil)
        #expect(s?.subagents.isEmpty == true)
    }

    @Test @MainActor func internalHelpersAreIgnored() {
        let s = AgentStore.reduce(nil, event(.subagentStart, agent: "x", type: nil), host: nil)
        #expect(s?.subagents.isEmpty == true)
    }
}

struct HookUpdateTests {
    @Test func addsOnlyMissingEvents() throws {
        let full = try HookInstaller.merged(settingsText: "{}", bridge: bridge, includeStatusLine: false)
        #expect(HookInstaller.missingEvents(settingsText: full, bridge: bridge).isEmpty)
        // An older install without the subagent hooks.
        var object = try #require(try JSONSerialization.jsonObject(with: Data(full.utf8)) as? [String: Any])
        var hooks = try #require(object["hooks"] as? [String: Any])
        hooks["SubagentStart"] = nil
        hooks["SubagentStop"] = nil
        object["hooks"] = hooks
        let old = String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
        #expect(HookInstaller.missingEvents(settingsText: old, bridge: bridge) == ["SubagentStart", "SubagentStop"])
        let updated = try HookInstaller.merged(settingsText: old, bridge: bridge, includeStatusLine: false)
        #expect(HookInstaller.missingEvents(settingsText: updated, bridge: bridge).isEmpty)
        // Existing events aren't doubled.
        #expect(updated.components(separatedBy: "notch-hook\\\" PreToolUse").count == 2)
    }
}

struct AskedStateTests {
    private func event(_ name: HookEvent.Name, tool: String? = nil, message: String? = nil, question: String? = nil,
                       time: TimeInterval = 0) -> HookEvent {
        HookEvent(name: name, sessionID: "s1", cwd: "/x/api", toolName: tool, toolSummary: tool, message: nil,
                  notificationType: nil, permissionSuggestions: nil, receivedAt: t0.addingTimeInterval(time),
                  claudePID: nil, termProgram: nil, lastAssistantMessage: message, question: question)
    }

    @Test func trailingQuestions() {
        #expect(HookDecoding.trailingQuestion("Done.\n\nWant me to commit and push?") == "Want me to commit and push?")
        #expect(HookDecoding.trailingQuestion("Tests pass. Should I install it?") == "Should I install it?")
        #expect(HookDecoding.trailingQuestion("**Ready to merge?**") == "Ready to merge?")
        #expect(HookDecoding.trailingQuestion("Is it fixed? Yes, all 658 tests pass.") == nil)
        #expect(HookDecoding.trailingQuestion(nil) == nil)
    }

    @Test @MainActor func wrapUpQuestionMakesTheTurnAsked() {
        var s = AgentStore.reduce(nil, event(.userPromptSubmit), host: nil)
        s = AgentStore.reduce(s, event(.preToolUse, tool: "mcp__ccd_turn__wrap_up", question: "Commit and push this batch?", time: 1), host: nil)
        #expect(s?.recent.contains { $0.tool == "mcp__ccd_turn__wrap_up" } == false)
        s = AgentStore.reduce(s, event(.stop, time: 2), host: nil)
        #expect(s?.status == .asked)
        #expect(s?.statusText == "Asked: Commit and push this batch?")
        // The next prompt answers it.
        s = AgentStore.reduce(s, event(.userPromptSubmit, time: 3), host: nil)
        s = AgentStore.reduce(s, event(.stop, message: "All done.", time: 4), host: nil)
        #expect(s?.status == .done)
    }

    @Test @MainActor func replyEndingInAQuestionIsAsked() {
        let s = AgentStore.reduce(nil, event(.stop, message: "I found two options.\nWhich one do you prefer?"), host: nil)
        #expect(s?.status == .asked)
        #expect(AgentSessionGroups.group([s!]).map(\.title) == ["YOUR TURN"])
    }

    @Test func decodesTheWrapUpQuestion() throws {
        let body = #"{"hook_event_name":"PreToolUse","session_id":"s","cwd":"/x","tool_name":"mcp__ccd_turn__wrap_up","tool_input":{"recap":"…","ask":"Commit?"}}"#
        let request = HTTPRequest(method: "POST", path: "/hook", query: ["event": "PreToolUse"], headers: [:], body: Data(body.utf8))
        #expect(HookDecoding.event(from: request, now: t0)?.question == "Commit?")
    }
}

struct DesktopJumpTests {
    @Test func desktopLinkOpensTheSession() {
        #expect(AgentHosts.desktopURL(sessionID: "local_0b5e6d1c-2f0a-4c3e-9a51-7d2c1b9e4f10")?.absoluteString
                == "claude://code/continue?session=local_0b5e6d1c-2f0a-4c3e-9a51-7d2c1b9e4f10")
        #expect(AgentHosts.desktopURL(sessionID: "") == nil)
        let desktop = AgentHost(name: "Claude", bundleID: AgentHosts.claudeDesktopBundleID, pid: nil)
        #expect(AgentHosts.jumpLabel(desktop) == "Jump to chat")
        #expect(AgentHosts.jumpLabel(AgentHost(name: "Terminal", bundleID: "com.apple.Terminal", pid: nil)) == "Jump to terminal")
        #expect(AgentHosts.jumpLabel(nil) == "Jump to terminal")
    }
}

struct AgentTimelineTests {
    private func activity(_ seconds: TimeInterval, _ tool: String? = nil, _ text: String = "x") -> AgentActivity {
        AgentActivity(id: UUID(), time: t0.addingTimeInterval(seconds), text: text, tool: tool, detail: tool.map { "\($0) detail" })
    }

    private func session(status: AgentStatus, recent: [AgentActivity], subagents: [AgentSubagent] = [], question: String? = nil,
                         last: TimeInterval) -> AgentSession {
        var s = AgentSession(id: "s", cwd: "/x/notch", status: status, statusText: "", host: nil, startedAt: t0,
                             lastEventAt: t0.addingTimeInterval(last), recent: recent, usage: AgentUsage())
        s.subagents = subagents
        s.question = question
        return s
    }

    @Test func lanesSpansAndMarkers() throws {
        let recent = [activity(0, nil, "Prompt submitted"), activity(20, "Bash"), activity(60, "Edit"),
                      activity(400, nil, "Asked to use Bash: npm test"), activity(410, "Bash"), activity(500, "Read")]
        let sub = AgentSubagent(id: "a1", type: "Explore", task: "Find it", isRunning: false, startedAt: t0.addingTimeInterval(30),
                                finishedAt: t0.addingTimeInterval(120))
        let s = session(status: .asked, recent: recent, subagents: [sub], question: "Commit?", last: 510)
        let timeline = AgentTimeline.build(s, now: t0.addingTimeInterval(600))
        #expect(timeline.lanes.map(\.title) == ["Main agent", "Explore", "Bash"])
        // A pause longer than 90 s splits the agent's work into two spans.
        #expect(timeline.lanes[0].segments.count == 2)
        #expect(timeline.lanes[0].markers.map(\.kind) == [.permission, .question])
        #expect(timeline.lanes[1].segments.first?.tone == .done)
        // Each Bash run lasts until the next event.
        let bash = timeline.lanes[2].segments
        #expect(bash.count == 2)
        #expect(bash[0].end == t0.addingTimeInterval(60))
        // Narrowing the activity to a span.
        let first = try #require(timeline.lanes[0].segments.first)
        #expect(AgentTimeline.activity(s, in: first).count == 3)
        #expect(AgentTimeline.activity(s, in: nil).count == recent.count)
    }

    @Test func windowIsAtMostHalfAnHour() {
        let s = session(status: .working, recent: [activity(0, "Bash"), activity(3600, "Edit")], last: 3600)
        let timeline = AgentTimeline.build(s, now: t0.addingTimeInterval(3700))
        #expect(timeline.end.timeIntervalSince(timeline.start) == AgentTimeline.maxSpan)
        #expect(timeline.fraction(timeline.end) == 1)
        #expect(timeline.fraction(t0) == 0)
        // The old Bash run is outside the window; the working span runs to now.
        #expect(timeline.lanes.first?.segments.last?.end == t0.addingTimeInterval(3700))
    }
}

struct DesktopSessionLookupTests {
    @Test func findsTheAppsIDForAClaudeCodeSession() throws {
        let record = Data(#"{"sessionId":"local_abc-123","cliSessionId":"9f1e","cwd":"/x","enabledMcpTools":{"a:b":true}}"#.utf8)
        #expect(AgentHosts.desktopRecordID(record, matching: "9f1e") == "local_abc-123")
        #expect(AgentHosts.desktopRecordID(record, matching: "other") == nil)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("DesktopSessions-\(UUID().uuidString)/acct/org")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent().deletingLastPathComponent()) }
        try record.write(to: root.appendingPathComponent("local_abc-123.json"))
        try Data("{}".utf8).write(to: root.appendingPathComponent("local_other.json"))
        let top = root.deletingLastPathComponent().deletingLastPathComponent()
        #expect(AgentHosts.desktopSessionID(forCLISession: "9f1e", in: top) == "local_abc-123")
        #expect(AgentHosts.desktopSessionID(forCLISession: "missing", in: top) == nil)
    }
}
