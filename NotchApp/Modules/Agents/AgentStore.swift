import Foundation
import Observation

/// Claude Code sessions and held permission requests, fed by `HookServer`. Views read it.
@MainActor
@Observable
final class AgentStore {
    /// Most recently active first.
    private(set) var sessions: [AgentSession] = []
    /// Oldest first (answered in arrival order).
    private(set) var pending: [PendingPermission] = []
    /// "Allowed npm test once" etc., shown when nothing is pending.
    private(set) var lastDecision: String?
    /// The account's 5-hour and weekly limits, from the latest status line that reported them.
    private(set) var limits: AgentLimits?
    var selectedSessionID: String?

    /// Hook installation state for the Agents page / Settings.
    var hooksInstalled = false
    /// Installed, but events added since (SubagentStart/Stop) aren't hooked yet.
    var hooksMissing: [String] = []
    /// Turns that ended while the Agents page wasn't showing, newest first.
    private(set) var finishedWhileAway: [FinishedTask] = []
    /// The Agents page is on screen (turns that end then aren't "while you were away").
    @ObservationIgnored private(set) var isViewing = false

    var needsAttention: Bool { !pending.isEmpty }

    /// A session finished a turn: (session, "Done · 3 files"). The module shows the done ears.
    @ObservationIgnored var onDone: ((AgentSession, String) -> Void)?

    /// How long a permission request is held for a decision from the notch before it's handed
    /// back to Claude's own prompt (the bridge waits a little longer, Claude's hook timeout longer
    /// still). Tunable after testing how Claude behaves while a hook holds the request.
    nonisolated static let permissionHold: TimeInterval = 60
    static let maxRecent = 40
    static let maxSubagents = 8
    static let maxFinished = 8

    @ObservationIgnored private var responders: [UUID: HookResponder] = [:]
    @ObservationIgnored private var holdTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    func session(_ id: String) -> AgentSession? { sessions.first { $0.id == id } }

    // MARK: Hook traffic

    /// Routes one bridge request. Everything except PermissionRequest is answered at once with an
    /// empty body (no decision — Claude carries on); the status line gets its text back.
    func handle(_ request: HTTPRequest, responder: HookResponder) {
        if request.query["event"] == "statusline" {
            guard let (id, cwd, usage) = HookDecoding.usage(from: request.body) else { return responder.respond() }
            if let limits = HookDecoding.limits(from: request.body, now: now()) { self.limits = limits }
            if let index = sessions.firstIndex(where: { $0.id == id }) {
                sessions[index].usage.merge(statusLine: usage)
            } else if let cwd {
                upsert(AgentSession(id: id, cwd: cwd, status: .idle, statusText: "Idle", host: nil, startedAt: now(),
                                    lastEventAt: now(), recent: [], usage: usage))
            }
            return responder.respond(body: Data(HookDecoding.statusLine(usage).utf8))
        }
        guard var event = HookDecoding.event(from: request, now: now()) else { return responder.respond() }
        // Resolve Claude's own process while the hook's shell is still alive.
        event.claudePID = AgentHosts.claudeProcess(from: event.claudePID)
        let host = sessions.first { $0.id == event.sessionID }?.host
            ?? AgentHosts.host(forProcess: event.claudePID, termProgram: event.termProgram)
        apply(event, host: host)
        if event.name != .sessionEnd, let path = event.transcriptPath { refreshContext(event.sessionID, transcript: path) }
        // Questions aren't held: no decision lets Claude show its own picker in the terminal.
        guard event.name == .permissionRequest, let request = pending.last, request.sessionID == event.sessionID,
              !request.isQuestion else {
            return responder.respond()
        }
        hold(request, responder: responder)
    }

    /// Reads the session's context use from the end of its transcript, off the main thread. Runs
    /// on hook events (no polling); desktop-app sessions have no status line, so this is their
    /// only source.
    private func refreshContext(_ sessionID: String, transcript path: String) {
        Task { [weak self] in
            let tail = await Task.detached(priority: .utility) { Self.readTail(of: path) }.value
            guard let self, let tail, let found = HookDecoding.contextUsage(transcriptTail: tail) else { return }
            setContext(sessionID, tokens: found.tokens, window: HookDecoding.contextWindow(model: found.model, tokens: found.tokens))
        }
    }

    func setContext(_ sessionID: String, tokens: Int, window: Int) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].usage.contextTokens = tokens
        sessions[index].usage.contextWindow = window
    }

    /// The last `bytes` of a file (the whole file when smaller).
    nonisolated static func readTail(of path: String, bytes: UInt64 = 512 * 1024) -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd() else { return nil }
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        return try? handle.readToEnd()
    }

    /// Applies an event to the session list (and queues a permission request).
    func apply(_ event: HookEvent, host: AgentHost?) {
        pruneDeadSessions()
        let previous = session(event.sessionID)
        guard let updated = Self.reduce(previous, event, host: host) else {
            sessions.removeAll { $0.id == event.sessionID }
            dropPending(forSession: event.sessionID)
            return
        }
        upsert(updated)

        switch event.name {
        case .permissionRequest:
            let suggestions = event.permissionSuggestions ?? []
            pending.append(PendingPermission(
                id: UUID(), sessionID: event.sessionID, toolName: event.toolName ?? "Tool",
                summary: event.toolSummary ?? event.toolName ?? "", cwd: event.cwd,
                suggestions: suggestions, ruleLabel: HookDecoding.ruleLabel(from: suggestions), receivedAt: event.receivedAt,
                detail: event.toolDetail, needsReview: event.needsReview, ruleLabels: HookDecoding.ruleLabels(from: suggestions)))
        case .preToolUse:
            // A question's answer isn't reported back; Claude starting its next tool means it was
            // answered. (Not on Notification: Claude notifies while its picker is still up.)
            pending.removeAll { $0.sessionID == event.sessionID && $0.isQuestion }
        case .userPromptSubmit, .stop, .stopFailure:
            // The turn moved on: a still-held request was answered elsewhere. (Not PreToolUse:
            // with parallel tool calls another tool's PreToolUse can arrive while one is held; an
            // answer in the terminal closes the bridge's connection, which drops it anyway.)
            dropPending(forSession: event.sessionID)
            if event.name == .stop {
                onDone?(updated, updated.status == .asked ? updated.statusText : Self.doneSummary(previous ?? updated))
                // Stop doesn't always carry the reply: read its end from the transcript.
                if updated.status == .done, let path = event.transcriptPath { checkForQuestion(updated, transcript: path) }
            }
            if event.name != .userPromptSubmit, !isViewing {
                noteFinished(updated, previous: previous ?? updated, event: event)
            }
        default:
            break
        }
    }

    /// Pure: the session after `event` (nil = the session ended).
    static func reduce(_ session: AgentSession?, _ event: HookEvent, host: AgentHost?) -> AgentSession? {
        if event.name == .sessionEnd { return nil }
        var s = session ?? AgentSession(id: event.sessionID, cwd: event.cwd, status: .idle, statusText: "Started", host: host,
                                         startedAt: event.receivedAt, lastEventAt: event.receivedAt, recent: [], usage: AgentUsage())
        if !event.cwd.isEmpty { s.cwd = event.cwd }
        if s.host == nil { s.host = host }
        if let pid = event.claudePID { s.processID = pid }
        s.lastEventAt = event.receivedAt

        var activity: String?
        // A subagent's own tool calls update its row, not the main session's status and tail.
        if event.name == .preToolUse, let agentID = event.agentID {
            let tool = event.toolName ?? "Tool"
            if ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(tool), let file = event.toolSummary { s.filesTouched.insert(file) }
            let index = s.subagents.firstIndex { $0.id == agentID } ?? {
                s.subagents.append(AgentSubagent(id: agentID, type: event.agentType ?? "Agent", startedAt: event.receivedAt))
                return s.subagents.count - 1
            }()
            s.subagents[index].lastTool = "\(tool) · \(event.toolSummary ?? tool)"
            s.subagents[index].toolCount += 1
            s.status = .working
            return s
        }
        switch event.name {
        case .sessionStart:
            s.status = .idle
            s.statusText = "Started"
            activity = "Session started"
        case .userPromptSubmit:
            s.status = .working
            s.statusText = "Thinking…"
            s.filesTouched = []
            s.turnStartedAt = event.receivedAt
            s.subagents.removeAll { !$0.isRunning }
            s.queuedTasks = []
            s.question = nil
            activity = "Prompt submitted"
        case .preToolUse:
            let tool = event.toolName ?? "Tool"
            let summary = event.toolSummary ?? tool
            if tool == "Task" || tool == "Agent" { s.queuedTasks.append(summary) }
            // The wrap-up that carries the turn's question isn't work to show.
            if let question = event.question {
                s.question = question
                return s
            }
            s.status = .working
            s.statusText = tool == "Bash" ? "Running \(summary)" : "\(tool) · \(summary)"
            if ["Edit", "MultiEdit", "Write", "NotebookEdit"].contains(tool), let file = event.toolSummary { s.filesTouched.insert(file) }
            s.recent.insert(AgentActivity(id: UUID(), time: event.receivedAt, text: s.statusText, tool: tool, detail: summary), at: 0)
            if s.recent.count > maxRecent { s.recent.removeLast(s.recent.count - maxRecent) }
        case .permissionRequest where event.toolName == "AskUserQuestion":
            s.status = .needsYou
            s.statusText = "Asking you a question"
            activity = "Asked: \(event.toolSummary ?? "a question")"
        case .permissionRequest where event.toolName == "ExitPlanMode":
            s.status = .needsYou
            s.statusText = "Plan ready for review"
            activity = s.statusText
        case .permissionRequest:
            s.status = .needsYou
            s.statusText = "Waiting for permission"
            activity = "Asked to use \(event.toolName ?? "a tool"): \(event.toolSummary ?? "")"
        case .notification:
            switch event.notificationType {
            case "permission_prompt":
                s.status = .needsYou
                s.statusText = "Waiting for permission"
            case "idle_prompt":
                s.status = .idle
                s.statusText = "Waiting for input"
            default:
                break
            }
            activity = event.message
        case .stop:
            // A turn that ends by asking you something is waiting on your reply, not done.
            if let question = s.question ?? HookDecoding.trailingQuestion(event.lastAssistantMessage) {
                s.question = question
                s.status = .asked
                s.statusText = "Asked: \(question)"
                activity = "Asked you: \(question)"
            } else {
                s.status = .done
                s.statusText = doneSummary(s)
                activity = "Finished"
            }
        case .stopFailure:
            s.status = .failed
            s.statusText = "Error" + (event.message.map { ": \($0)" } ?? "")
            activity = s.statusText
        case .subagentStart:
            // Claude's internal helpers (prompt suggestions, /btw) report no agent type.
            guard let agentID = event.agentID, let type = event.agentType else { break }
            let task = s.queuedTasks.isEmpty ? nil : s.queuedTasks.removeFirst()
            s.subagents.removeAll { $0.id == agentID }
            s.subagents.append(AgentSubagent(id: agentID, type: type, task: task, startedAt: event.receivedAt))
            if s.subagents.count > maxSubagents, let old = s.subagents.firstIndex(where: { !$0.isRunning }) { s.subagents.remove(at: old) }
        case .subagentStop:
            guard let agentID = event.agentID, let index = s.subagents.firstIndex(where: { $0.id == agentID }) else { break }
            s.subagents[index].isRunning = false
            s.subagents[index].finishedAt = event.receivedAt
            s.subagents[index].result = event.lastAssistantMessage.map { $0.count > 200 ? String($0.prefix(199)) + "…" : $0 }
        case .sessionEnd:
            break
        }
        if let activity, !activity.isEmpty {
            s.recent.insert(AgentActivity(id: UUID(), time: event.receivedAt, text: activity), at: 0)
            if s.recent.count > maxRecent { s.recent.removeLast(s.recent.count - maxRecent) }
        }
        return s
    }

    static func doneSummary(_ session: AgentSession) -> String {
        let count = session.filesTouched.count
        return count == 0 ? "Done" : "Done · \(count) \(count == 1 ? "file" : "files")"
    }

    /// A finished turn whose last words are a question becomes "asked you" (and says so in the notch).
    private func checkForQuestion(_ session: AgentSession, transcript path: String) {
        let finishedAt = session.lastEventAt
        Task { [weak self] in
            let tail = await Task.detached(priority: .utility) { Self.readTail(of: path) }.value
            guard let self, let tail, let question = HookDecoding.trailingQuestion(HookDecoding.lastAssistantText(transcriptTail: tail, limit: 2000)),
                  let index = sessions.firstIndex(where: { $0.id == session.id }),
                  sessions[index].status == .done, sessions[index].lastEventAt == finishedAt else { return }
            sessions[index].question = question
            sessions[index].status = .asked
            sessions[index].statusText = "Asked: \(question)"
            onDone?(sessions[index], sessions[index].statusText)
        }
    }

    // MARK: While you were away

    func pageAppeared() { isViewing = true }

    /// Limits from the Notch mod's file (the status line sets them directly).
    func setLimits(_ limits: AgentLimits) {
        guard limits.updatedAt >= (self.limits?.updatedAt ?? .distantPast) else { return }
        self.limits = limits
    }

    /// Leaving the Agents page counts as having seen the summary.
    func pageDisappeared() {
        isViewing = false
        finishedWhileAway = []
    }

    func dismissFinished() { finishedWhileAway = [] }

    private func noteFinished(_ session: AgentSession, previous: AgentSession, event: HookEvent) {
        let failed = event.name == .stopFailure
        let task = FinishedTask(
            id: UUID(), sessionID: session.id, sessionName: session.name,
            summary: failed ? session.statusText : Self.doneSummary(previous), failed: failed, finishedAt: event.receivedAt,
            duration: session.turnStartedAt.map { event.receivedAt.timeIntervalSince($0) }, message: nil)
        finishedWhileAway.removeAll { $0.sessionID == session.id }
        finishedWhileAway.insert(task, at: 0)
        if finishedWhileAway.count > Self.maxFinished { finishedWhileAway.removeLast(finishedWhileAway.count - Self.maxFinished) }
        // Claude's final words, read from the transcript off the main thread (read-only).
        guard let path = event.transcriptPath else { return }
        Task { [weak self] in
            let tail = await Task.detached(priority: .utility) { Self.readTail(of: path) }.value
            guard let self, let tail, let text = HookDecoding.lastAssistantText(transcriptTail: tail),
                  let index = finishedWhileAway.firstIndex(where: { $0.id == task.id }) else { return }
            finishedWhileAway[index].message = text
        }
    }

    // MARK: Decisions

    func decide(_ request: PendingPermission, _ decision: PermissionDecision) {
        guard let responder = responders.removeValue(forKey: request.id), responder.isOpen else {
            dropPending(id: request.id)
            return
        }
        responder.respond(body: HookDecoding.permissionResponse(decision, suggestions: request.suggestions))
        holdTasks.removeValue(forKey: request.id)?.cancel()
        pending.removeAll { $0.id == request.id }
        lastDecision = switch decision {
        case .allowOnce: "Allowed \(request.summary) once"
        case .alwaysAllow: "Always allowed \(request.ruleLabels.isEmpty ? request.toolName : request.ruleLabels.joined(separator: ", "))"
        case .deny: "Denied \(request.summary)"
        }
        if let index = sessions.firstIndex(where: { $0.id == request.sessionID }) {
            sessions[index].status = decision == .deny ? .idle : .working
            sessions[index].statusText = decision == .deny ? "Stopped — request denied"
                : request.toolName == "Bash" ? "Running \(request.summary)" : "\(request.toolName) · \(request.summary)"
        }
    }

    func jump(to session: AgentSession) {
        AgentHosts.jump(to: session.id, host: session.host)
    }

    /// A question is answered in Claude's own picker: bring its terminal/IDE forward.
    func answer(_ request: PendingPermission) {
        if let session = session(request.sessionID) { jump(to: session) }
    }

    private func hold(_ request: PendingPermission, responder: HookResponder) {
        responders[request.id] = responder
        // Claude stopped waiting (answered in the terminal, or the session ended).
        responder.onClose = { [weak self] in self?.dropPending(id: request.id) }
        holdTasks[request.id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.permissionHold))
            guard !Task.isCancelled, let self else { return }
            // No decision: an empty reply hands the prompt back to Claude.
            responders.removeValue(forKey: request.id)?.respond()
            dropPending(id: request.id)
        }
    }

    private func dropPending(id: UUID) {
        holdTasks.removeValue(forKey: id)?.cancel()
        if let responder = responders.removeValue(forKey: id) { responder.respond() }
        pending.removeAll { $0.id == id }
    }

    private func dropPending(forSession id: String) {
        for request in pending where request.sessionID == id { dropPending(id: request.id) }
    }

    /// Answers every held request with "no decision" (module disabled / app quitting).
    func releaseAll() {
        for request in pending { dropPending(id: request.id) }
    }

    // MARK: Bookkeeping

    private func upsert(_ session: AgentSession) {
        sessions.removeAll { $0.id == session.id }
        sessions.insert(session, at: 0)
        if selectedSessionID == nil || self.session(selectedSessionID ?? "") == nil { selectedSessionID = session.id }
    }

    /// Sessions whose Claude process is gone (crashed or killed without SessionEnd).
    func pruneDeadSessions() {
        let dead = sessions.filter { session in session.processID.map { !AgentHosts.isAlive($0) } ?? false }
        for session in dead { dropPending(forSession: session.id) }
        sessions.removeAll { s in dead.contains { $0.id == s.id } }
    }
}
