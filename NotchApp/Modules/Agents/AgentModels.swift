import Foundation

/// One hook event from Claude Code, as forwarded by the `notch-hook` bridge.
/// Payload field names follow the hooks docs (code.claude.com/docs/en/hooks).
struct HookEvent: Sendable {
    enum Name: String, Sendable, CaseIterable {
        case sessionStart = "SessionStart", sessionEnd = "SessionEnd", userPromptSubmit = "UserPromptSubmit"
        case preToolUse = "PreToolUse", permissionRequest = "PermissionRequest", notification = "Notification"
        case stop = "Stop", stopFailure = "StopFailure"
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
    case needsYou, working, done, idle, failed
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
}

/// Gauges from the optional status-line forwarder.
struct AgentUsage: Equatable, Sendable {
    var contextUsedPercent: Double?
    var fiveHourUsedPercent: Double?
    var costUSD: Double?
    var model: String?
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
    /// Claude's process (or its hook shell), to notice sessions that died without SessionEnd.
    var processID: Int32?

    /// Folder name of the project (SPEC: "name (project folder)").
    var name: String { (cwd as NSString).lastPathComponent.isEmpty ? cwd : (cwd as NSString).lastPathComponent }
}

/// How Notch answers a held permission request.
enum PermissionDecision: Equatable, Sendable {
    case allowOnce, alwaysAllow, deny
}
