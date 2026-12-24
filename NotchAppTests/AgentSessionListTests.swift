import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents — the session list groups sessions by state under a heading. A
/// session keeps one identity in the list whichever group it is in, so its row follows its
/// status instead of being rebuilt (rows used to keep their old status on screen when a
/// session moved to another group while the page was open).
@Suite("Agent session list rows")
struct AgentSessionListTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ id: String, _ status: AgentStatus) -> AgentSession {
        AgentSession(id: id, cwd: "/x/\(id)", status: status, statusText: "", host: nil, startedAt: t0, lastEventAt: t0,
                     recent: [], usage: AgentUsage())
    }

    @Test("Each group's heading comes before its sessions, groups in order")
    func headingsThenSessions() {
        let rows = AgentSessionGroups.rows([session("a", .idle), session("b", .needsYou), session("c", .idle)])
        #expect(rows.map(\.id) == ["heading-NEEDS YOU", "b", "heading-IDLE", "a", "c"])
    }

    @Test("A session's row keeps its identity when it moves to another group")
    func identityFollowsTheSession() {
        let before = AgentSessionGroups.rows([session("a", .idle)])
        let after = AgentSessionGroups.rows([session("a", .needsYou)])
        #expect(before.last?.id == "a")
        #expect(after.last?.id == "a")
        #expect(after.last == .session(session("a", .needsYou)))
    }

    @Test("No sessions, no rows")
    func empty() {
        #expect(AgentSessionGroups.rows([]).isEmpty)
    }
}
