import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents — session list (name, status line, host, age; amber needs you, blue
/// working, green done, grey idle), permission card (Allow once / Always allow `<rule>` / Deny,
/// "No pending requests" + last decision), recent activity. `AgentStore.reduce` is the pure
/// session state machine; the store queues permission requests and fires the "done" ears.

// MARK: - Helpers

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let cwd = "/Users/me/Developer/Notch"
private let terminal = AgentHost(name: "Terminal", bundleID: "com.apple.Terminal", pid: 501)

private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private func suggestion(_ rule: String) -> JSONValue {
    .object([
        "type": .string("addRules"),
        "rules": .array([.object(["toolName": .string("Bash"), "ruleContent": .string(rule)])]),
        "behavior": .string("allow"),
        "destination": .string("localSettings"),
    ])
}

private func event(
    _ name: HookEvent.Name, session: String = "s1", cwd: String = cwd, tool: String? = nil, summary: String? = nil,
    message: String? = nil, notificationType: String? = nil, suggestions: [JSONValue]? = nil,
    time: TimeInterval = 0, pid: Int32? = nil, term: String? = nil
) -> HookEvent {
    HookEvent(name: name, sessionID: session, cwd: cwd, toolName: tool, toolSummary: summary, message: message,
              notificationType: notificationType, permissionSuggestions: suggestions, receivedAt: at(time),
              claudePID: pid, termProgram: term)
}

private func bash(_ command: String, time: TimeInterval = 0, session: String = "s1") -> HookEvent {
    event(.preToolUse, session: session, tool: "Bash", summary: command, time: time)
}

private func edit(_ file: String, tool: String = "Edit", time: TimeInterval = 0) -> HookEvent {
    event(.preToolUse, tool: tool, summary: file, time: time)
}

/// Folds events through the pure reducer.
@MainActor
private func run(_ events: [HookEvent], host: AgentHost? = terminal, from start: AgentSession? = nil) -> AgentSession? {
    events.reduce(start) { AgentStore.reduce($0, $1, host: host) }
}

// MARK: - reduce

@MainActor
@Suite("AgentStore.reduce")
struct AgentReduceTests {
    @Test func sessionStartCreatesSession() throws {
        let s = try #require(AgentStore.reduce(nil, event(.sessionStart, time: 5), host: terminal))
        #expect(s.id == "s1")
        #expect(s.cwd == cwd)
        #expect(s.name == "Notch")
        #expect(s.status == .idle)
        #expect(s.statusText == "Started")
        #expect(s.host == terminal)
        #expect(s.startedAt == at(5))
        #expect(s.lastEventAt == at(5))
        #expect(s.recent.map(\.text) == ["Session started"])
        #expect(s.filesTouched.isEmpty)
        #expect(s.usage == AgentUsage())
    }

    @Test func anyEventCreatesAMissingSession() throws {
        let s = try #require(AgentStore.reduce(nil, bash("ls"), host: nil))
        #expect(s.status == .working)
        #expect(s.host == nil)
    }

    @Test func userPromptSubmitWorksAndClearsFiles() throws {
        let edited = try #require(run([event(.sessionStart), edit("Sources/App.swift")]))
        #expect(edited.filesTouched == ["Sources/App.swift"])
        let s = try #require(run([event(.userPromptSubmit, time: 1)], from: edited))
        #expect(s.status == .working)
        #expect(s.statusText == "Thinking…")
        #expect(s.filesTouched.isEmpty)
        #expect(s.recent.first?.text == "Prompt submitted")
    }

    @Test func preToolUseBash() throws {
        let s = try #require(run([event(.sessionStart), bash("npm test", time: 2)]))
        #expect(s.status == .working)
        #expect(s.statusText == "Running npm test")
        #expect(s.filesTouched.isEmpty)
        #expect(s.recent.first?.text == "Running npm test")
        #expect(s.recent.first?.time == at(2))
        #expect(s.lastEventAt == at(2))
    }

    @Test func preToolUseEditTracksFile() throws {
        let s = try #require(run([event(.sessionStart), edit("Sources/App.swift")]))
        #expect(s.statusText == "Edit · Sources/App.swift")
        #expect(s.filesTouched == ["Sources/App.swift"])
    }

    @Test(arguments: ["Edit", "MultiEdit", "Write", "NotebookEdit"])
    func writingToolsTrackFiles(_ tool: String) throws {
        let s = try #require(run([edit("a/b.swift", tool: tool)]))
        #expect(s.filesTouched == ["a/b.swift"])
        #expect(s.statusText == "\(tool) · a/b.swift")
    }

    @Test func readAndOtherToolsDoNotTrackFiles() throws {
        let s = try #require(run([edit("a/b.swift", tool: "Read"), event(.preToolUse, tool: "Grep", summary: "TODO")]))
        #expect(s.filesTouched.isEmpty)
        #expect(s.statusText == "Grep · TODO")
    }

    @Test func preToolUseWithoutSummaryUsesToolName() throws {
        let s = try #require(run([event(.preToolUse, tool: "mcp__x__y")]))
        #expect(s.statusText == "mcp__x__y · mcp__x__y")
        let unnamed = try #require(run([event(.preToolUse)]))
        #expect(unnamed.statusText == "Tool · Tool")
    }

    @Test func sameFileCountedOnce() throws {
        let s = try #require(run([edit("Sources/App.swift"), edit("Sources/App.swift", tool: "Write")]))
        #expect(s.filesTouched.count == 1)
    }

    @Test func permissionRequestNeedsYou() throws {
        let s = try #require(run([event(.sessionStart),
                                  event(.permissionRequest, tool: "Bash", summary: "rm -rf node_modules")]))
        #expect(s.status == .needsYou)
        #expect(s.statusText == "Waiting for permission")
        #expect(s.recent.first?.text == "Asked to use Bash: rm -rf node_modules")
    }

    @Test func notificationIdlePrompt() throws {
        let s = try #require(run([bash("ls"),
                                  event(.notification, message: "Claude is waiting for your input", notificationType: "idle_prompt")]))
        #expect(s.status == .idle)
        #expect(s.statusText == "Waiting for input")
        #expect(s.recent.first?.text == "Claude is waiting for your input")
    }

    @Test func notificationPermissionPrompt() throws {
        let s = try #require(run([bash("ls"),
                                  event(.notification, message: "Claude needs your permission to use Bash",
                                        notificationType: "permission_prompt")]))
        #expect(s.status == .needsYou)
        #expect(s.statusText == "Waiting for permission")
    }

    @Test func otherNotificationKeepsStatusButLogsActivity() throws {
        let s = try #require(run([bash("npm test"),
                                  event(.notification, message: "Auth refreshed", notificationType: "auth_success", time: 3)]))
        #expect(s.status == .working)
        #expect(s.statusText == "Running npm test")
        #expect(s.recent.map(\.text) == ["Auth refreshed", "Running npm test"])
        #expect(s.lastEventAt == at(3))
    }

    @Test func notificationWithoutMessageLogsNothing() throws {
        let s = try #require(run([bash("ls"), event(.notification, notificationType: "auth_success")]))
        #expect(s.recent.map(\.text) == ["Running ls"])
    }

    @Test func stopWithFilesIsDoneWithCount() throws {
        let s = try #require(run([event(.userPromptSubmit), edit("Sources/App.swift"), edit("Sources/View.swift", tool: "Write"),
                                  event(.stop)]))
        #expect(s.status == .done)
        #expect(s.statusText == "Done · 2 files")
        #expect(s.recent.first?.text == "Finished")
    }

    @Test func stopWithOneOrNoFiles() throws {
        #expect(run([edit("a.swift"), event(.stop)])?.statusText == "Done · 1 file")
        #expect(run([bash("ls"), event(.stop)])?.statusText == "Done")
    }

    @Test func doneSummary() throws {
        var s = try #require(run([event(.sessionStart)]))
        #expect(AgentStore.doneSummary(s) == "Done")
        s.filesTouched = ["a", "b", "c"]
        #expect(AgentStore.doneSummary(s) == "Done · 3 files")
    }

    @Test func stopFailureFails() throws {
        let s = try #require(run([bash("ls"), event(.stopFailure, message: "rate_limit")]))
        #expect(s.status == .failed)
        #expect(s.statusText == "Error: rate_limit")
        #expect(s.recent.first?.text == "Error: rate_limit")
        #expect(run([event(.stopFailure)])?.statusText == "Error")
    }

    @Test func sessionEndRemoves() {
        #expect(run([event(.sessionStart), event(.sessionEnd)]) == nil)
        #expect(AgentStore.reduce(nil, event(.sessionEnd), host: terminal) == nil)
    }

    @Test func recentIsCappedNewestFirst() throws {
        let events = (0..<30).map { bash("cmd \($0)", time: TimeInterval($0)) }
        let s = try #require(run(events))
        #expect(s.recent.count == AgentStore.maxRecent)
        #expect(AgentStore.maxRecent == 20)
        #expect(s.recent.first?.text == "Running cmd 29")
        #expect(s.recent.last?.text == "Running cmd 10")
        #expect(s.recent.map(\.time) == s.recent.map(\.time).sorted(by: >))
    }

    @Test func hostAndPidCaptured() throws {
        let s = try #require(run([event(.sessionStart, pid: 777)], host: terminal))
        #expect(s.host == terminal)
        #expect(s.processID == 777)
        // The first known host sticks; a later event without a pid keeps the old one.
        let other = AgentHost(name: "VS Code", bundleID: "com.microsoft.VSCode", pid: 9)
        let later = try #require(AgentStore.reduce(s, bash("ls"), host: other))
        #expect(later.host == terminal)
        #expect(later.processID == 777)
        let newPID = try #require(AgentStore.reduce(s, event(.stop, pid: 888), host: nil))
        #expect(newPID.processID == 888)
    }

    @Test func hostFilledInLater() throws {
        let s = try #require(run([event(.sessionStart)], host: nil))
        #expect(s.host == nil)
        #expect(AgentStore.reduce(s, bash("ls"), host: terminal)?.host == terminal)
    }

    @Test func cwdUpdates() throws {
        let s = try #require(run([event(.sessionStart), event(.preToolUse, cwd: "/Users/me/Developer/Other", tool: "Bash", summary: "ls")]))
        #expect(s.cwd == "/Users/me/Developer/Other")
        #expect(s.name == "Other")
        // An event without a cwd keeps the old one.
        #expect(AgentStore.reduce(s, event(.stop, cwd: ""), host: nil)?.cwd == "/Users/me/Developer/Other")
    }

    @Test func startedAtKeptAcrossEvents() throws {
        let s = try #require(run([event(.sessionStart, time: 1), bash("ls", time: 50)]))
        #expect(s.startedAt == at(1))
        #expect(s.lastEventAt == at(50))
    }
}

// MARK: - Store

@MainActor
@Suite("AgentStore")
struct AgentStoreBehaviorTests {
    private func store() -> AgentStore { AgentStore(now: { t0 }) }

    private func permission(_ command: String, session: String = "s1", suggestions: [JSONValue]? = nil) -> HookEvent {
        event(.permissionRequest, session: session, tool: "Bash", summary: command,
              suggestions: suggestions ?? [suggestion(command)])
    }

    @Test func applyCreatesAndOrdersSessions() {
        let store = store()
        store.apply(event(.sessionStart, session: "a"), host: terminal)
        store.apply(event(.sessionStart, session: "b"), host: nil)
        #expect(store.sessions.map(\.id) == ["b", "a"])
        #expect(store.selectedSessionID == "a")
        store.apply(bash("ls", session: "a"), host: nil)
        #expect(store.sessions.map(\.id) == ["a", "b"])
        #expect(store.session("a")?.host == terminal)
        #expect(store.session("a")?.statusText == "Running ls")
        #expect(!store.needsAttention)
    }

    @Test func permissionRequestQueuesPending() throws {
        let store = store()
        store.apply(event(.sessionStart), host: terminal)
        store.apply(permission("rm -rf node_modules"), host: terminal)
        let request = try #require(store.pending.first)
        #expect(store.pending.count == 1)
        #expect(store.needsAttention)
        #expect(request.sessionID == "s1")
        #expect(request.toolName == "Bash")
        #expect(request.summary == "rm -rf node_modules")
        #expect(request.cwd == cwd)
        #expect(request.ruleLabel == "Bash(rm -rf node_modules)")
        #expect(request.suggestions == [suggestion("rm -rf node_modules")])
        #expect(request.receivedAt == t0)
        #expect(store.session("s1")?.status == .needsYou)
    }

    @Test func permissionWithoutSuggestions() throws {
        let store = store()
        store.apply(event(.permissionRequest, tool: "Write", summary: "a/b.txt"), host: nil)
        let request = try #require(store.pending.first)
        #expect(request.suggestions.isEmpty)
        #expect(request.ruleLabel == nil)
        store.apply(event(.permissionRequest, session: "s2"), host: nil)
        #expect(store.pending.last?.toolName == "Tool")
        #expect(store.pending.last?.summary == "")
    }

    @Test func pendingIsOldestFirst() {
        let store = store()
        store.apply(permission("one", session: "a"), host: nil)
        store.apply(permission("two", session: "b"), host: nil)
        #expect(store.pending.map(\.summary) == ["one", "two"])
    }

    /// Parallel tool calls: another tool's PreToolUse can arrive while one request is held, so it
    /// must not cancel it (an answer in the terminal closes the bridge connection instead).
    @Test func laterPreToolUseKeepsPending() {
        let store = store()
        store.apply(permission("rm -rf node_modules", session: "a"), host: nil)
        store.apply(permission("git push", session: "b"), host: nil)
        store.apply(bash("ls", session: "a"), host: nil)
        #expect(store.pending.map(\.sessionID) == ["a", "b"])
        #expect(store.lastDecision == nil)
    }

    @Test(arguments: [HookEvent.Name.userPromptSubmit, .stop, .stopFailure])
    func otherProgressEventsDropPending(_ name: HookEvent.Name) {
        let store = store()
        store.apply(permission("ls"), host: nil)
        store.apply(event(name), host: nil)
        #expect(store.pending.isEmpty)
    }

    @Test func notificationKeepsPending() {
        let store = store()
        store.apply(permission("ls"), host: nil)
        store.apply(event(.notification, message: "Claude needs your permission to use Bash", notificationType: "permission_prompt"),
                    host: nil)
        #expect(store.pending.count == 1)
    }

    @Test func sessionEndRemovesSessionAndPending() {
        let store = store()
        store.apply(event(.sessionStart, session: "a"), host: nil)
        store.apply(permission("ls", session: "a"), host: nil)
        store.apply(permission("pwd", session: "b"), host: nil)
        store.apply(event(.sessionEnd, session: "a"), host: nil)
        #expect(store.session("a") == nil)
        #expect(store.sessions.map(\.id) == ["b"])
        #expect(store.pending.map(\.sessionID) == ["b"])
    }

    @Test func onDoneFiresOnStopWithSummary() {
        let store = store()
        var fired: [(String, String, AgentStatus)] = []
        store.onDone = { session, summary in fired.append((session.id, summary, session.status)) }
        store.apply(event(.userPromptSubmit), host: nil)
        store.apply(edit("Sources/App.swift"), host: nil)
        store.apply(edit("Sources/View.swift"), host: nil)
        #expect(fired.isEmpty)
        store.apply(event(.stop), host: nil)
        #expect(fired.count == 1)
        #expect(fired.first?.0 == "s1")
        #expect(fired.first?.1 == "Done · 2 files")
        #expect(fired.first?.2 == .done)
        store.apply(event(.stopFailure, message: "x"), host: nil)
        #expect(fired.count == 1)
    }

    @Test func onDoneWithoutFiles() {
        let store = store()
        var summaries: [String] = []
        store.onDone = { _, summary in summaries.append(summary) }
        store.apply(event(.stop), host: nil)
        #expect(summaries == ["Done"])
    }

    @Test func decideWithoutResponderJustDrops() throws {
        let store = store()
        store.apply(permission("rm -rf node_modules"), host: nil)
        let request = try #require(store.pending.first)
        store.decide(request, .allowOnce)
        #expect(store.pending.isEmpty)
        // No responder (Claude no longer waiting): nothing was answered, so nothing is recorded
        // and the session keeps its state.
        #expect(store.lastDecision == nil)
        #expect(store.session("s1")?.status == .needsYou)
    }

    @Test(arguments: [PermissionDecision.allowOnce, .alwaysAllow, .deny])
    func decideOnlyDropsThatRequest(_ decision: PermissionDecision) throws {
        let store = store()
        store.apply(permission("one", session: "a"), host: nil)
        store.apply(permission("two", session: "b"), host: nil)
        let first = try #require(store.pending.first)
        store.decide(first, decision)
        #expect(store.pending.map(\.summary) == ["two"])
        #expect(store.lastDecision == nil)
    }

    @Test func releaseAllClearsPending() {
        let store = store()
        store.apply(permission("one", session: "a"), host: nil)
        store.apply(permission("two", session: "b"), host: nil)
        store.releaseAll()
        #expect(store.pending.isEmpty)
        #expect(store.sessions.count == 2)
    }

    @Test func liveProcessIsNotPruned() {
        let store = store()
        store.apply(event(.sessionStart, pid: ProcessInfo.processInfo.processIdentifier), host: nil)
        store.apply(event(.sessionStart, session: "s2"), host: nil)
        #expect(store.sessions.count == 2)
        store.pruneDeadSessions()
        #expect(store.sessions.count == 2)
    }
}

/// AskUserQuestion / ExitPlanMode arrive as PermissionRequests but are questions: no Allow/Deny,
/// answered in Claude's own picker (the store doesn't hold them).
@MainActor
@Suite("AgentStore questions")
struct AgentStoreQuestionTests {
    private func question(_ text: String, session: String = "s1") -> HookEvent {
        event(.permissionRequest, session: session, tool: "AskUserQuestion", summary: text)
    }

    @Test func questionIsQueuedAsQuestion() throws {
        let store = AgentStore(now: { t0 })
        store.apply(event(.preToolUse, tool: "AskUserQuestion", summary: "Which layout?"), host: terminal)
        store.apply(question("Which layout?"), host: terminal)
        let request = try #require(store.pending.first)
        #expect(request.isQuestion)
        #expect(request.summary == "Which layout?")
        #expect(store.session("s1")?.status == .needsYou)
        #expect(store.session("s1")?.statusText == "Asking you a question")
        #expect(AgentText.title(for: request) == "Claude has a question")
        #expect(AgentText.shortAction(for: request) == "Which layout?")
    }

    @Test func planApprovalIsAQuestion() throws {
        let store = AgentStore(now: { t0 })
        store.apply(event(.permissionRequest, tool: "ExitPlanMode", summary: "Plan ready for review"), host: nil)
        #expect(try #require(store.pending.first).isQuestion)
        #expect(store.session("s1")?.statusText == "Plan ready for review")
    }

    @Test func nextToolClearsTheQuestionButNotPermissions() {
        let store = AgentStore(now: { t0 })
        store.apply(question("Which layout?", session: "a"), host: nil)
        store.apply(event(.permissionRequest, session: "b", tool: "Bash", summary: "ls"), host: nil)
        store.apply(event(.notification, session: "a", message: "Claude is waiting for your input"), host: nil)
        #expect(store.pending.count == 2)                       // picker still up
        store.apply(bash("swift build", session: "a"), host: nil)
        #expect(store.pending.map(\.toolName) == ["Bash"])
    }

    @Test func permissionsAreNotQuestions() {
        #expect(PendingPermission.questionTools == ["AskUserQuestion", "ExitPlanMode"])
    }
}
