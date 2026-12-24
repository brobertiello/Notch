import Foundation

/// One hook event from Claude Code, as forwarded by the `notch-hook` bridge.
/// Payload field names follow the hooks docs (code.claude.com/docs/en/hooks).
struct HookEvent: Sendable {
    enum Name: String, Sendable, CaseIterable {
        case sessionStart = "SessionStart", sessionEnd = "SessionEnd", userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse", permissionRequest = "PermissionRequest", notification = "Notification"
        case stop = "Stop", stopFailure = "StopFailure"
        case subagentStart = "SubagentStart", subagentStop = "SubagentStop"
    }

    let name: Name
    let sessionID: String
    let cwd: String
    let toolName: String?
    /// One-line summary of the tool input ("npm test", "Sources/App.swift").
    let toolSummary: String?
    let message: String?
    let notificationType: String?
    /// Raw `permission_suggestions` (re-sent verbatim for "Always allow").
    let permissionSuggestions: [JSONValue]?
    let receivedAt: Date
    /// From the bridge: Claude's process id (to find the hosting terminal/IDE) and TERM_PROGRAM.
    var claudePID: Int32?
    let termProgram: String?
    /// The session's JSONL transcript (context use is read from its tail).
    var transcriptPath: String?
    /// Set when the event fired inside a subagent (its tool calls), and on SubagentStart/Stop.
    var agentID: String?
    var agentType: String?
    /// SubagentStop (and Stop, where Claude Code sends it): the final reply.
    var lastAssistantMessage: String?
    /// PreToolUse of a tool that puts a question to you at the end of a turn (the desktop app's
    /// wrap-up `ask`).
    var question: String?
    /// Everything the tool call will run or touch, uncut (the whole command, path or input).
    var toolDetail: String?
    /// `toolSummary` leaves out something worth seeing before approving.
    var needsReview = false
}

/// Minimal JSON value (Sendable) for passing parts of payloads through untouched.
enum JSONValue: Sendable, Equatable, Codable {
    case string(String), number(Double), bool(Bool), null
    case array([JSONValue]), object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .string(let s): try c.encode(s)
        case .number(let n): try c.encode(n)
        case .bool(let b): try c.encode(b)
        case .null: try c.encodeNil()
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    subscript(index: Int) -> JSONValue? {
        if case .array(let a) = self, a.indices.contains(index) { return a[index] }
        return nil
    }

    var string: String? {
        if case .string(let s) = self { return s }
        return nil
    }
}

/// SPEC §2.2 Agents status dot: amber needs you, blue working, green done, grey idle.
enum AgentStatus: Equatable, Sendable {
    /// `asked`: the turn ended with a question for you (a reply, not a permission prompt).
    case needsYou, asked, working, done, idle, failed
}

/// Where a session runs, from walking Claude's parent processes.
struct AgentHost: Equatable, Sendable {
    let name: String          // "Terminal", "VS Code", "Claude"
    let bundleID: String?
    let pid: Int32?
}

/// A permission prompt held open until the user decides (or it times out).
struct PendingPermission: Identifiable, Equatable, Sendable {
    let id: UUID
    let sessionID: String
    let toolName: String
    /// What it wants to run/touch ("npm test", "rm -rf node_modules").
    let summary: String
    let cwd: String
    /// Claude's own suggested rule(s) for "Always allow", if any.
    let suggestions: [JSONValue]
    /// Human-readable rule for the "Always allow …" button ("Bash(npm test)").
    let ruleLabel: String?
    let receivedAt: Date
    /// Everything it wants to run or touch, uncut; nil when `summary` already is.
    var detail: String?
    /// `summary` hides something worth seeing (more lines, a path outside the project, a tool
    /// with no summary): the closed notch offers "Review" instead of a one-click "Allow".
    var needsReview = false
    /// Every rule "Always allow" would save.
    var ruleLabels: [String] = []

    /// What the request card shows in full.
    var fullText: String { detail ?? summary }

    /// The one-click answer the compact surfaces (closed notch, peek, Home card) may offer.
    enum QuickAction: Equatable, Sendable { case allow, review, answer }
    var quickAction: QuickAction { isQuestion ? .answer : needsReview ? .review : .allow }

    /// Tools whose "permission" is really a question for the user — pick an answer, approve a
    /// plan. Allow/Deny can't answer those: Claude shows its own picker and the notch points
    /// there.
    static let questionTools: Set<String> = ["AskUserQuestion", "ExitPlanMode"]
    var isQuestion: Bool { Self.questionTools.contains(toolName) }
}

struct AgentActivity: Identifiable, Equatable, Sendable {
    let id: UUID
    let time: Date
    let text: String
    /// Set for tool calls: the tool ("Bash", "Edit") and what it ran or touched.
    var tool: String?
    var detail: String?
}

/// A turn that ended while the Agents page wasn't on screen, for the "while you were away"
/// summary.
struct FinishedTask: Identifiable, Equatable, Sendable {
    let id: UUID
    let sessionID: String
    let sessionName: String
    /// "Done · 3 files", or the error.
    let summary: String
    let failed: Bool
    let finishedAt: Date
    /// From the prompt to the end of the turn.
    let duration: TimeInterval?
    /// The start of Claude's final reply (from the transcript).
    var message: String?
}

/// A session's gauges. The status line (terminal `claude` only) reports context %, limits and
/// cost; the transcript (every session, including the desktop app) gives the context tokens.
struct AgentUsage: Equatable, Sendable {
    var contextUsedPercent: Double?
    var fiveHourUsedPercent: Double?
    var costUSD: Double?
    var model: String?
    var sevenDayUsedPercent: Double?
    /// From the transcript: tokens in context after the latest reply, and the model's window.
    var contextTokens: Int?
    var contextWindow: Int?

    /// The status line's figure when there is one, else tokens ÷ window.
    var contextPercent: Double? {
        if let contextUsedPercent { return contextUsedPercent }
        guard let contextTokens, let contextWindow, contextWindow > 0 else { return nil }
        return Double(contextTokens) / Double(contextWindow) * 100
    }

    /// Takes a status line's figures, keeping what came from the transcript.
    mutating func merge(statusLine other: AgentUsage) {
        contextUsedPercent = other.contextUsedPercent
        fiveHourUsedPercent = other.fiveHourUsedPercent
        sevenDayUsedPercent = other.sevenDayUsedPercent
        costUSD = other.costUSD
        model = other.model ?? model
    }
}

/// The account's plan limits. They're account-wide, so the latest report from any session's
/// status line applies to every session.
struct AgentLimits: Equatable, Sendable {
    var fiveHourPercent: Double?
    var fiveHourResetsAt: Date?
    var sevenDayPercent: Double?
    var sevenDayResetsAt: Date?
    var updatedAt: Date
}

struct AgentSession: Identifiable, Equatable, Sendable {
    let id: String            // session_id
    var cwd: String
    var status: AgentStatus
    /// "Waiting for permission", "Running npm test", "Done", "Idle".
    var statusText: String
    var host: AgentHost?
    var startedAt: Date
    var lastEventAt: Date
    var recent: [AgentActivity]
    var usage: AgentUsage
    /// Files edited/written since the last prompt ("Done · 3 files").
    var filesTouched: Set<String> = []
    /// When the current (or last) turn's prompt was submitted.
    var turnStartedAt: Date?
    /// Claude's process (or its hook shell), to notice sessions that died without SessionEnd.
    var processID: Int32?
    /// Subagents of the current turn (running ones, and finished ones until the next prompt).
    var subagents: [AgentSubagent] = []
    /// Task/Agent tool descriptions waiting for their SubagentStart, oldest first.
    var queuedTasks: [String] = []
    /// The question this turn is ending with, once known.
    var question: String?

    /// Folder name of the project (SPEC: "name (project folder)").
    var name: String { (cwd as NSString).lastPathComponent.isEmpty ? cwd : (cwd as NSString).lastPathComponent }
}

/// A subagent started by a session (SubagentStart … SubagentStop hooks).
struct AgentSubagent: Identifiable, Equatable, Sendable {
    let id: String
    /// "Explore", "general-purpose", a custom agent's name.
    var type: String
    /// The Task/Agent tool's description ("Find the hook decoder").
    var task: String?
    var isRunning = true
    var startedAt: Date
    var finishedAt: Date?
    /// Its latest tool call ("Grep · HookEvent").
    var lastTool: String?
    var toolCount = 0
    /// The start of its final reply.
    var result: String?
}

/// How Notch answers a held permission request.
enum PermissionDecision: Equatable, Sendable {
    case allowOnce, alwaysAllow, deny
}
