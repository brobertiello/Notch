import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents — the selected session's card carries its figures in one strip
/// (context, cost, files this turn, tool calls, subagents), and the account's plan limits sit
/// under the session list as one line each. A figure nobody has reported yet is left out
/// rather than shown as a dash.
@MainActor
@Suite("Agent session stats and compact limits")
struct AgentSessionStatsTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let utc = TimeZone(identifier: "UTC")!
    private let us = Locale(identifier: "en_US")

    private func session(usage: AgentUsage = AgentUsage(), files: Set<String> = [], tools: Int = 0, subagents: Int = 0,
                         age: TimeInterval = 0) -> AgentSession {
        var s = AgentSession(id: "s", cwd: "/x/app", status: .working, statusText: "", host: nil, startedAt: t0, lastEventAt: t0.addingTimeInterval(age),
                             recent: [], usage: usage)
        s.filesTouched = files
        s.recent = (0..<tools).map { _ in AgentActivity(id: UUID(), time: t0.addingTimeInterval(age), text: "Bash", tool: "Bash", detail: nil) }
            + [AgentActivity(id: UUID(), time: t0, text: "Prompt submitted", tool: nil, detail: nil)]
        s.subagents = (0..<subagents).map { AgentSubagent(id: "a\($0)", type: "Explore", startedAt: t0) }
        return s
    }

    // MARK: - Stat strip

    @Test("Counts are always there; context and cost only once reported")
    func countsOnly() {
        let stats = AgentStats.make(session())
        #expect(stats.map(\.value) == ["0", "0", "0"])
        #expect(stats.map(\.label) == ["files", "tool calls", "subagents"])
    }

    @Test("Context leads, as a share of the window; cost follows it")
    func contextAndCost() {
        var usage = AgentUsage()
        usage.contextUsedPercent = 38.4
        usage.costUSD = 1.236
        let stats = AgentStats.make(session(usage: usage, files: ["a", "b", "c"], tools: 14, subagents: 2))
        #expect(stats.map(\.value) == ["38%", "$1.24", "3", "14", "2"])
        #expect(stats.map(\.label) == ["context", "cost", "files", "tool calls", "subagents"])
        #expect(stats[0].fraction == 0.384)
        #expect(stats.dropFirst().allSatisfy { $0.fraction == nil })
    }

    @Test("One of something is singular")
    func singulars() {
        #expect(AgentStats.make(session(files: ["a"], tools: 1, subagents: 1)).map(\.label) == ["file", "tool call", "subagent"])
    }

    @Test("Only tool calls count as tool calls")
    func toolCallsOnly() {
        // The helper adds a "Prompt submitted" line, which is not a tool call.
        #expect(AgentStats.make(session(tools: 2))[1].value == "2")
    }

    // MARK: - Compact limits

    private func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test("A limit reads as its share and when it resets")
    func limitToday() {
        #expect(AgentText.limitDetail(percent: 42.3, resetsAt: date(24, 16, 10), now: date(24, 12, 0), locale: us, timeZone: utc) == "42% · 4:10")
    }

    @Test("A reset on another day names the day")
    func limitLaterThisWeek() {
        #expect(AgentText.limitDetail(percent: 18, resetsAt: date(28, 9, 0), now: date(24, 12, 0), locale: us, timeZone: utc) == "18% · Mon")
    }

    @Test("No reset time, or one in the past, leaves just the share")
    func limitWithoutReset() {
        #expect(AgentText.limitDetail(percent: 42, resetsAt: nil, now: date(24, 12, 0), locale: us, timeZone: utc) == "42%")
        #expect(AgentText.limitDetail(percent: 42, resetsAt: date(24, 11, 0), now: date(24, 12, 0), locale: us, timeZone: utc) == "42%")
    }

    @Test("No reading yet is a dash")
    func limitUnknown() {
        #expect(AgentText.limitDetail(percent: nil, resetsAt: nil, now: date(24, 12, 0), locale: us, timeZone: utc) == "—")
    }

    // MARK: - Timeline window

    @Test("A young session's timeline covers two minutes, so its first bars aren't crammed at the edge")
    func youngSessionWindow() {
        let timeline = AgentTimeline.build(session(tools: 1, age: 20), now: t0.addingTimeInterval(40))
        #expect(timeline.end.timeIntervalSince(timeline.start) == 120)
    }

    @Test("The window grows with the session")
    func windowGrows() {
        let timeline = AgentTimeline.build(session(tools: 1, age: 390), now: t0.addingTimeInterval(400))
        #expect(timeline.end.timeIntervalSince(timeline.start) == 430) // its history and half a minute before it
    }
}
