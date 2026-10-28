import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents. The `notch-hook` bridge POSTs Claude Code hook payloads to
/// `HookServer`; `HTTPRequest.parse` frames them and `HookDecoding` turns them into `HookEvent`s,
/// permission replies (hooks contract: `hookSpecificOutput.decision`) and status-line gauges.
/// Payload shapes follow the Claude Code hooks / statusline docs.

// MARK: - Helpers

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

private func bytes(_ text: String) -> Data { Data(text.utf8) }

/// A request as the bridge would send it, with `body` as the payload.
private func hookRequest(_ body: String, event: String? = nil, headers: [String: String] = [:]) -> HTTPRequest {
    HTTPRequest(method: "POST", path: "/hook", query: event.map { ["event": $0] } ?? [:],
                headers: headers, body: bytes(body))
}

private func decode(_ body: String, event: String? = nil, headers: [String: String] = [:]) -> HookEvent? {
    HookDecoding.event(from: hookRequest(body, event: event, headers: headers), now: t0)
}

private func json(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: bytes(text))
}

/// Common fields every hook payload carries.
private func payload(_ event: String, _ extra: String = "") -> String {
    """
    {"session_id":"abc123","transcript_path":"/Users/me/.claude/projects/x/abc123.jsonl",\
    "cwd":"/Users/me/Developer/Notch","permission_mode":"default","hook_event_name":"\(event)"\
    \(extra.isEmpty ? "" : "," + extra)}
    """
}

private let rmSuggestion = """
{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"rm -rf node_modules"}],\
"behavior":"allow","destination":"localSettings"}
"""

// MARK: - HTTPRequest.parse

@Suite("HTTPRequest.parse")
struct HTTPRequestParseTests {
    private func complete(_ result: HTTPRequest.ParseResult) -> HTTPRequest? {
        if case .complete(let request) = result { return request }
        return nil
    }

    @Test func completeRequestWithBody() throws {
        let body = #"{"session_id":"s1"}"#
        let raw = "POST /hook HTTP/1.1\r\nHost: 127.0.0.1:5000\r\nContent-Type: application/json\r\n"
            + "Content-Length: \(body.utf8.count)\r\n\r\n" + body
        let request = try #require(complete(HTTPRequest.parse(bytes(raw))))
        #expect(request.method == "POST")
        #expect(request.path == "/hook")
        #expect(request.query.isEmpty)
        #expect(request.headers["host"] == "127.0.0.1:5000")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.body == bytes(body))
    }

    @Test func incompleteHeaderIsIncomplete() {
        #expect(HTTPRequest.parse(bytes("POST /hook HTTP/1.1\r\nContent-Le")) == .incomplete)
        #expect(HTTPRequest.parse(Data()) == .incomplete)
    }

    @Test func incompleteBodyIsIncomplete() {
        let raw = "POST /hook HTTP/1.1\r\nContent-Length: 20\r\n\r\n{\"session_id\""
        #expect(HTTPRequest.parse(bytes(raw)) == .incomplete)
    }

    @Test func bodyArrivingInPiecesCompletes() throws {
        let body = #"{"a":1}"#
        let head = "POST /hook HTTP/1.1\r\nContent-Length: \(body.utf8.count)\r\n\r\n"
        #expect(HTTPRequest.parse(bytes(head + "{\"a\"")) == .incomplete)
        let request = try #require(complete(HTTPRequest.parse(bytes(head + body))))
        #expect(request.body == bytes(body))
    }

    @Test func extraBytesAfterBodyAreIgnored() throws {
        let raw = "POST /hook HTTP/1.1\r\nContent-Length: 2\r\n\r\n{}garbage"
        let request = try #require(complete(HTTPRequest.parse(bytes(raw))))
        #expect(request.body == bytes("{}"))
    }

    @Test func headerOnlyRequestHasEmptyBody() throws {
        let request = try #require(complete(HTTPRequest.parse(bytes("GET /hook HTTP/1.1\r\nHost: localhost\r\n\r\n"))))
        #expect(request.method == "GET")
        #expect(request.body.isEmpty)
        #expect(request.headers["content-length"] == nil)
    }

    @Test func parsesQuery() throws {
        let raw = "POST /hook?event=PreToolUse&flag HTTP/1.1\r\nContent-Length: 0\r\n\r\n"
        let request = try #require(complete(HTTPRequest.parse(bytes(raw))))
        #expect(request.path == "/hook")
        #expect(request.query["event"] == "PreToolUse")
        #expect(request.query["flag"] == "")
    }

    @Test func headerNamesAreLowercasedAndValuesTrimmed() throws {
        let raw = "POST /hook HTTP/1.1\r\nAUTHORIZATION:   Bearer abc  \r\nX-Notch-Parent-PID: 42\r\ncontent-length: 0\r\n\r\n"
        let request = try #require(complete(HTTPRequest.parse(bytes(raw))))
        #expect(request.headers["authorization"] == "Bearer abc")
        #expect(request.headers["x-notch-parent-pid"] == "42")
        #expect(request.headers["AUTHORIZATION"] == nil)
    }

    @Test(arguments: [
        "POST /hook\r\n\r\n",                         // missing version
        "POST /hook HTTP/1.1 extra\r\n\r\n",          // too many parts
        "POST /hook SPDY/3\r\n\r\n",                  // not HTTP/1.x
        "\r\n\r\n",                                   // empty request line
        "POST /hook HTTP/1.1\r\nNoColonHere\r\n\r\n", // malformed header
    ])
    func badRequestLineOrHeaderIsInvalid(_ raw: String) {
        #expect(HTTPRequest.parse(bytes(raw)) == .invalid)
    }

    @Test func oversizeContentLengthIsInvalid() {
        let raw = "POST /hook HTTP/1.1\r\nContent-Length: \(HTTPRequest.maxBytes + 1)\r\n\r\n"
        #expect(HTTPRequest.parse(bytes(raw)) == .invalid)
    }

    @Test(arguments: ["abc", "-1", "12x", "1.5"])
    func nonNumericOrNegativeContentLengthIsInvalid(_ value: String) {
        let raw = "POST /hook HTTP/1.1\r\nContent-Length: \(value)\r\n\r\n{}"
        #expect(HTTPRequest.parse(bytes(raw)) == .invalid)
    }

    @Test func endlessHeaderIsInvalid() {
        let raw = "POST /hook HTTP/1.1\r\nX-Junk: " + String(repeating: "a", count: 20_000)
        #expect(HTTPRequest.parse(bytes(raw)) == .invalid)
    }

    @Test func constantTimeEqual() {
        #expect(HookServer.constantTimeEqual("Bearer abc", "Bearer abc"))
        #expect(HookServer.constantTimeEqual("", ""))
        #expect(!HookServer.constantTimeEqual("Bearer abc", "Bearer abd"))
        #expect(!HookServer.constantTimeEqual("Bearer ab", "Bearer abc"))
        #expect(!HookServer.constantTimeEqual("", "Bearer abc"))
    }
}

// MARK: - HookDecoding.event

@Suite("HookDecoding.event")
struct HookDecodingEventTests {
    @Test func sessionStart() throws {
        let event = try #require(decode(payload("SessionStart", #""source":"startup","model":"claude-opus""#)))
        #expect(event.name == .sessionStart)
        #expect(event.sessionID == "abc123")
        #expect(event.cwd == "/Users/me/Developer/Notch")
        #expect(event.toolName == nil)
        #expect(event.toolSummary == nil)
        #expect(event.receivedAt == t0)
    }

    @Test func userPromptSubmit() throws {
        let event = try #require(decode(payload("UserPromptSubmit", #""prompt":"fix the tests""#)))
        #expect(event.name == .userPromptSubmit)
        #expect(event.message == nil)
    }

    @Test func preToolUseBash() throws {
        let extra = #""tool_name":"Bash","tool_input":{"command":"npm test","description":"Run tests"},"tool_use_id":"toolu_01""#
        let event = try #require(decode(payload("PreToolUse", extra)))
        #expect(event.name == .preToolUse)
        #expect(event.toolName == "Bash")
        #expect(event.toolSummary == "npm test")
        #expect(event.permissionSuggestions == nil)
    }

    @Test func preToolUseEdit() throws {
        let extra = #""tool_name":"Edit","tool_input":{"file_path":"/Users/me/Developer/Notch/Sources/App.swift","old_string":"a","new_string":"b"},"tool_use_id":"toolu_02""#
        let event = try #require(decode(payload("PreToolUse", extra)))
        #expect(event.toolName == "Edit")
        #expect(event.toolSummary == "Sources/App.swift")
    }

    @Test func permissionRequestKeepsSuggestionsVerbatim() throws {
        let extra = #""tool_name":"Bash","tool_input":{"command":"rm -rf node_modules","description":"Clean"},"permission_suggestions":["#
            + rmSuggestion + "]"
        let event = try #require(decode(payload("PermissionRequest", extra)))
        #expect(event.name == .permissionRequest)
        #expect(event.toolName == "Bash")
        #expect(event.toolSummary == "rm -rf node_modules")
        #expect(event.permissionSuggestions == [try json(rmSuggestion)])
    }

    @Test func permissionRequestWithoutSuggestions() throws {
        let extra = #""tool_name":"Write","tool_input":{"file_path":"/tmp/x/out.txt","content":"hi"}"#
        let event = try #require(decode(payload("PermissionRequest", extra)))
        #expect(event.permissionSuggestions == nil)
        #expect(event.toolSummary == "x/out.txt")
    }

    @Test func notification() throws {
        let extra = #""message":"Claude needs your permission to use Bash","title":"Claude Code","notification_type":"permission_prompt""#
        let event = try #require(decode(payload("Notification", extra)))
        #expect(event.name == .notification)
        #expect(event.message == "Claude needs your permission to use Bash")
        #expect(event.notificationType == "permission_prompt")
    }

    @Test func stop() throws {
        let extra = #""stop_hook_active":false,"last_assistant_message":"All tests pass.""#
        let event = try #require(decode(payload("Stop", extra)))
        #expect(event.name == .stop)
        #expect(event.message == nil)
    }

    @Test func stopFailureCarriesError() throws {
        let event = try #require(decode(payload("StopFailure", #""error":"rate_limit""#)))
        #expect(event.name == .stopFailure)
        #expect(event.message == "rate_limit")
    }

    @Test func sessionEnd() throws {
        let event = try #require(decode(payload("SessionEnd", #""reason":"prompt_input_exit""#)))
        #expect(event.name == .sessionEnd)
    }

    @Test func hookEventNameWinsOverQuery() throws {
        let event = try #require(decode(payload("Stop"), event: "PreToolUse"))
        #expect(event.name == .stop)
    }

    @Test func queryEventUsedWhenPayloadHasNoName() throws {
        let event = try #require(decode(#"{"session_id":"s1","cwd":"/p"}"#, event: "SessionStart"))
        #expect(event.name == .sessionStart)
    }

    @Test func unknownEventIsNil() {
        #expect(decode(payload("PostToolUse")) == nil)
        #expect(decode(#"{"session_id":"s1"}"#) == nil)
        #expect(decode(#"{"session_id":"s1"}"#, event: "statusline") == nil)
    }

    @Test func missingSessionIDIsNil() {
        #expect(decode(#"{"hook_event_name":"Stop","cwd":"/p"}"#) == nil)
        #expect(decode(#"{"hook_event_name":"Stop","session_id":42}"#) == nil)
    }

    @Test(arguments: ["", "not json", "[1,2]", #""Stop""#, "{"])
    func nonJSONOrNonObjectIsNil(_ body: String) {
        #expect(decode(body, event: "Stop") == nil)
    }

    @Test func missingCwdIsEmpty() throws {
        let event = try #require(decode(#"{"hook_event_name":"Stop","session_id":"s1"}"#))
        #expect(event.cwd == "")
    }

    @Test func bridgeHeaders() throws {
        let event = try #require(decode(payload("Stop"), headers: ["x-notch-parent-pid": "4321", "x-notch-term": "iTerm.app"]))
        #expect(event.claudePID == 4321)
        #expect(event.termProgram == "iTerm.app")
    }

    @Test func emptyOrBadBridgeHeadersAreNil() throws {
        let event = try #require(decode(payload("Stop"), headers: ["x-notch-parent-pid": "abc", "x-notch-term": ""]))
        #expect(event.claudePID == nil)
        #expect(event.termProgram == nil)
        let bare = try #require(decode(payload("Stop")))
        #expect(bare.claudePID == nil)
        #expect(bare.termProgram == nil)
    }
}

// MARK: - toolSummary / ruleLabel

@Suite("HookDecoding.toolSummary")
struct ToolSummaryTests {
    private func summary(_ tool: String, _ input: String?) throws -> String {
        HookDecoding.toolSummary(tool: tool, input: try input.map(json))
    }

    @Test func bash() throws {
        #expect(try summary("Bash", #"{"command":"npm test","description":"Run tests"}"#) == "npm test")
    }

    @Test func multiLineBashUsesFirstLine() throws {
        #expect(try summary("Bash", #"{"command":"git add -A\ngit commit -m wip\ngit push"}"#) == "git add -A")
    }

    @Test func longCommandIsTruncated() throws {
        let long = String(repeating: "x", count: 200)
        let text = try summary("Bash", #"{"command":"\#(long)"}"#)
        #expect(text.count == 120)
        #expect(text.hasSuffix("…"))
        #expect(text.hasPrefix(String(repeating: "x", count: 119)))
        let exact = String(repeating: "y", count: 120)
        #expect(try summary("Bash", #"{"command":"\#(exact)"}"#) == exact)
    }

    @Test(arguments: ["Edit", "MultiEdit", "Write", "Read"])
    func filePathShowsLastTwoComponents(_ tool: String) throws {
        #expect(try summary(tool, #"{"file_path":"/Users/me/Developer/Notch/Sources/App.swift"}"#) == "Sources/App.swift")
    }

    @Test func shortPaths() throws {
        #expect(try summary("Read", #"{"file_path":"/README.md"}"#) == "README.md")
        #expect(try summary("Read", #"{"file_path":"Package.swift"}"#) == "Package.swift")
    }

    @Test func notebookPath() throws {
        #expect(try summary("NotebookEdit", #"{"notebook_path":"/a/b/c/analysis.ipynb"}"#) == "c/analysis.ipynb")
    }

    @Test func webFetchShowsHost() throws {
        #expect(try summary("WebFetch", #"{"url":"https://docs.swift.org/swift-book/index.html","prompt":"x"}"#) == "docs.swift.org")
    }

    @Test func otherTools() throws {
        #expect(try summary("Grep", #"{"pattern":"TODO","path":"."}"#) == "TODO")
        #expect(try summary("Glob", #"{"pattern":"**/*.swift"}"#) == "**/*.swift")
        #expect(try summary("WebSearch", #"{"query":"swift testing"}"#) == "swift testing")
        #expect(try summary("Task", #"{"description":"Explore repo","prompt":"…"}"#) == "Explore repo")
    }

    @Test func unknownToolOrMissingInputFallsBackToToolName() throws {
        #expect(try summary("mcp__github__create_issue", #"{"title":"Bug"}"#) == "mcp__github__create_issue")
        #expect(try summary("Bash", nil) == "Bash")
        #expect(try summary("Bash", #"{"command":""}"#) == "Bash")
        #expect(try summary("Edit", #"{"file_path":42}"#) == "Edit")
    }
}

@Suite("HookDecoding.ruleLabel")
struct RuleLabelTests {
    @Test func withRuleContent() throws {
        #expect(HookDecoding.ruleLabel(from: [try json(rmSuggestion)]) == "Bash(rm -rf node_modules)")
    }

    @Test func withoutRuleContent() throws {
        let suggestion = try json(#"{"type":"addRules","rules":[{"toolName":"WebSearch"}],"behavior":"allow","destination":"localSettings"}"#)
        #expect(HookDecoding.ruleLabel(from: [suggestion]) == "WebSearch")
        let empty = try json(#"{"type":"addRules","rules":[{"toolName":"Read","ruleContent":""}],"behavior":"allow"}"#)
        #expect(HookDecoding.ruleLabel(from: [empty]) == "Read")
    }

    @Test func nonAddRulesIgnored() throws {
        let mode = try json(#"{"type":"setMode","mode":"acceptEdits","destination":"session"}"#)
        let dirs = try json(#"{"type":"addDirectories","directories":["/tmp"],"destination":"session"}"#)
        #expect(HookDecoding.ruleLabel(from: [mode, dirs]) == nil)
        #expect(HookDecoding.ruleLabel(from: [mode, try json(rmSuggestion)]) == "Bash(rm -rf node_modules)")
    }

    @Test func noneOrEmpty() throws {
        #expect(HookDecoding.ruleLabel(from: nil) == nil)
        #expect(HookDecoding.ruleLabel(from: []) == nil)
        let noRules = try json(#"{"type":"addRules","rules":[],"behavior":"allow"}"#)
        #expect(HookDecoding.ruleLabel(from: [noRules]) == nil)
    }
}

// MARK: - permissionResponse

@Suite("HookDecoding.permissionResponse")
struct PermissionResponseTests {
    private func reply(_ decision: PermissionDecision, _ suggestions: [JSONValue]) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: HookDecoding.permissionResponse(decision, suggestions: suggestions))
    }

    @Test func allowOnce() throws {
        let expected = try json(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#)
        #expect(try reply(.allowOnce, [try json(rmSuggestion)]) == expected)
        #expect(try reply(.allowOnce, []) == expected)
    }

    @Test func alwaysAllowReturnsAddRulesSuggestions() throws {
        let mode = try json(#"{"type":"setMode","mode":"acceptEdits","destination":"session"}"#)
        let expected = try json("""
            {"hookSpecificOutput":{"hookEventName":"PermissionRequest",\
            "decision":{"behavior":"allow","updatedPermissions":[\(rmSuggestion)]}}}
            """)
        #expect(try reply(.alwaysAllow, [mode, try json(rmSuggestion)]) == expected)
    }

    @Test func alwaysAllowWithoutSuggestionsIsPlainAllow() throws {
        let expected = try json(#"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#)
        #expect(try reply(.alwaysAllow, []) == expected)
        let mode = try json(#"{"type":"setMode","mode":"acceptEdits","destination":"session"}"#)
        #expect(try reply(.alwaysAllow, [mode]) == expected)
    }

    @Test func deny() throws {
        let value = try reply(.deny, [try json(rmSuggestion)])
        let decision = try #require(value["hookSpecificOutput"]?["decision"])
        #expect(value["hookSpecificOutput"]?["hookEventName"] == .string("PermissionRequest"))
        #expect(decision["behavior"] == .string("deny"))
        #expect(decision["message"]?.string?.isEmpty == false)
        #expect(decision["updatedPermissions"] == nil)
        if case .object(let fields) = decision { #expect(Set(fields.keys) == ["behavior", "message"]) }
    }
}

// MARK: - Status line

@Suite("HookDecoding.usage / statusLine")
struct UsageTests {
    private let full = """
    {"hook_event_name":"Status","session_id":"abc123","cwd":"/Users/me/Developer/Notch",
     "model":{"id":"claude-opus-4-1","display_name":"Opus"},
     "workspace":{"current_dir":"/Users/me/Developer/Notch","project_dir":"/Users/me/Developer/Notch"},
     "cost":{"total_cost_usd":0.4213,"total_duration_ms":45000},
     "context_window":{"used_percentage":8.4,"remaining_percentage":91.6},
     "rate_limits":{"five_hour":{"used_percentage":23.6,"resets_at":"2026-10-27T20:00:00Z"}}}
    """

    @Test func fullPayload() throws {
        let result = try #require(HookDecoding.usage(from: bytes(full)))
        #expect(result.sessionID == "abc123")
        #expect(result.cwd == "/Users/me/Developer/Notch")
        #expect(result.usage == AgentUsage(contextUsedPercent: 8.4, fiveHourUsedPercent: 23.6, costUSD: 0.4213, model: "Opus"))
        #expect(HookDecoding.statusLine(result.usage) == "Opus · 8% context · 5h 24%")
    }

    @Test func integerPercentages() throws {
        let body = #"{"session_id":"s","context_window":{"used_percentage":1},"rate_limits":{"five_hour":{"used_percentage":0}},"cost":{"total_cost_usd":0}}"#
        let usage = try #require(HookDecoding.usage(from: bytes(body))).usage
        #expect(usage.contextUsedPercent == 1)
        #expect(usage.fiveHourUsedPercent == 0)
        #expect(usage.costUSD == 0)
        #expect(HookDecoding.statusLine(usage) == "1% context · 5h 0%")
    }

    @Test func missingFields() throws {
        let result = try #require(HookDecoding.usage(from: bytes(#"{"session_id":"s","workspace":{"current_dir":"/w"}}"#)))
        #expect(result.cwd == "/w")
        #expect(result.usage == AgentUsage())
        #expect(HookDecoding.statusLine(result.usage) == "")

        let bare = try #require(HookDecoding.usage(from: bytes(#"{"session_id":"s"}"#)))
        #expect(bare.cwd == nil)
    }

    @Test func wrongTypesAreIgnored() throws {
        let body = #"{"session_id":"s","context_window":{"used_percentage":"8%"},"model":{"display_name":7}}"#
        let usage = try #require(HookDecoding.usage(from: bytes(body))).usage
        #expect(usage == AgentUsage())
    }

    @Test func invalidPayloadIsNil() {
        #expect(HookDecoding.usage(from: bytes("nope")) == nil)
        #expect(HookDecoding.usage(from: bytes(#"{"model":{"display_name":"Opus"}}"#)) == nil)
    }

    @Test func statusLinePartial() {
        #expect(HookDecoding.statusLine(AgentUsage(model: "Sonnet")) == "Sonnet")
        #expect(HookDecoding.statusLine(AgentUsage(fiveHourUsedPercent: 99.5)) == "5h 100%")
        #expect(HookDecoding.statusLine(AgentUsage(contextUsedPercent: 42, model: "Opus")) == "Opus · 42% context")
        #expect(HookDecoding.statusLine(AgentUsage(costUSD: 3)) == "")
    }
}

@Suite("Question tool summaries")
struct QuestionSummaryTests {
    @Test func askUserQuestionUsesTheFirstQuestion() throws {
        let input = try json(#"{"questions":[{"question":"Which layout?","header":"Layout","options":[]},{"question":"Second?"}]}"#)
        #expect(HookDecoding.toolSummary(tool: "AskUserQuestion", input: input) == "Which layout?")
        #expect(HookDecoding.toolSummary(tool: "AskUserQuestion", input: nil) == "AskUserQuestion")
        #expect(HookDecoding.toolSummary(tool: "ExitPlanMode", input: try json(#"{"plan":"…"}"#)) == "Plan ready for review")
    }
}

@Suite("Plan limits and transcript context")
struct LimitsAndContextTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func weeklyLimitAndResets() throws {
        let body = #"{"session_id":"s","rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1800003600},"seven_day":{"used_percentage":17.4,"resets_at":"2027-01-15T12:00:00Z"}}}"#
        let usage = try #require(HookDecoding.usage(from: bytes(body))).usage
        #expect(usage.sevenDayUsedPercent == 17.4)
        #expect(HookDecoding.statusLine(usage) == "5h 42% · 7d 17%")
        let limits = try #require(HookDecoding.limits(from: bytes(body), now: now))
        #expect(limits.fiveHourPercent == 42)
        #expect(limits.fiveHourResetsAt == Date(timeIntervalSince1970: 1_800_003_600))
        #expect(limits.sevenDayPercent == 17.4)
        #expect(limits.sevenDayResetsAt == (try Date("2027-01-15T12:00:00Z", strategy: .iso8601)))
        #expect(limits.updatedAt == now)
    }

    @Test func noLimitsIsNil() {
        #expect(HookDecoding.limits(from: bytes(#"{"session_id":"s"}"#), now: now) == nil)
        #expect(HookDecoding.limits(from: bytes(#"{"session_id":"s","rate_limits":{}}"#), now: now) == nil)
    }

    @Test func contextFromTranscriptTail() throws {
        // Starts mid-line (a tail read); the last main-thread reply wins over a later subagent one.
        let tail = """
        put_tokens":5}}}
        {"type":"assistant","message":{"model":"claude-opus-5-5","usage":{"input_tokens":2,"cache_read_input_tokens":150295,"cache_creation_input_tokens":1019,"output_tokens":377}}}
        {"type":"user","message":{"content":"ok"}}
        {"type":"assistant","isSidechain":true,"message":{"model":"claude-haiku-5-5","usage":{"input_tokens":900}}}
        """
        let found = try #require(HookDecoding.contextUsage(transcriptTail: bytes(tail)))
        #expect(found.tokens == 151_316)
        #expect(found.model == "claude-opus-5-5")
        #expect(HookDecoding.contextUsage(transcriptTail: bytes(#"{"type":"user"}"#)) == nil)
    }

    @Test func contextWindows() {
        #expect(HookDecoding.contextWindow(model: "claude-opus-5-5", tokens: 10) == 1_000_000)
        #expect(HookDecoding.contextWindow(model: "claude-sonnet-4-5", tokens: 10) == 200_000)
        #expect(HookDecoding.contextWindow(model: "claude-sonnet-4-5[1m]", tokens: 10) == 1_000_000)
        #expect(HookDecoding.contextWindow(model: nil, tokens: 250_000) == 1_000_000)
    }

    @Test func contextPercentPrefersStatusLine() {
        var usage = AgentUsage()
        usage.contextTokens = 150_000
        usage.contextWindow = 1_000_000
        #expect(usage.contextPercent == 15)
        usage.contextUsedPercent = 9
        #expect(usage.contextPercent == 9)
    }

    @Test func statusLineMergeKeepsTranscriptTokens() {
        var usage = AgentUsage()
        usage.contextTokens = 1_000
        usage.contextWindow = 200_000
        usage.merge(statusLine: AgentUsage(contextUsedPercent: 3, fiveHourUsedPercent: 10, costUSD: 1.5, model: "Opus"))
        #expect(usage.contextTokens == 1_000)
        #expect(usage.costUSD == 1.5)
        #expect(usage.fiveHourUsedPercent == 10)
    }

    @Test @MainActor func tokenText() {
        #expect(AgentText.compact(151_316) == "151K")
        #expect(AgentText.compact(1_000_000) == "1M")
        #expect(AgentText.compact(1_500_000) == "1.5M")
        #expect(AgentText.compact(800) == "800")
        var usage = AgentUsage()
        #expect(AgentText.tokens(usage) == nil)
        usage.contextTokens = 151_316
        usage.contextWindow = 1_000_000
        #expect(AgentText.tokens(usage) == "151K of 1M")
    }

    @Test func transcriptPathIsDecoded() throws {
        let body = #"{"hook_event_name":"Stop","session_id":"s","cwd":"/w","transcript_path":"/t/s.jsonl"}"#
        let request = HTTPRequest(method: "POST", path: "/hook", query: ["event": "Stop"], headers: [:], body: bytes(body))
        #expect(HookDecoding.event(from: request, now: now)?.transcriptPath == "/t/s.jsonl")
    }
}
