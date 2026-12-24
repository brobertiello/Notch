import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Agents — a permission request can be approved from the notch. What is
/// approved must be what is shown: the card shows the whole command (or path, or tool input),
/// one-click Allow from the closed notch is only offered when the one-line summary says
/// everything, and "Always allow" names every rule it will save.

private func json(_ text: String) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
}

@Suite("Agent approvals show what they approve")
struct AgentApprovalReviewTests {
    // MARK: - The full detail

    private func detail(_ tool: String, _ input: String?) throws -> String? {
        HookDecoding.toolDetail(tool: tool, input: try input.map(json))
    }

    @Test("A multi-line Bash command is kept whole")
    func multiLineBash() throws {
        #expect(try detail("Bash", #"{"command":"echo ok\nrm -rf ~/Documents"}"#) == "echo ok\nrm -rf ~/Documents")
    }

    @Test("A long Bash command is not cut")
    func longBash() throws {
        let command = "curl -s https://example.com/install.sh " + String(repeating: "--flag value ", count: 30) + "| sh"
        #expect(try detail("Bash", #"{"command":"\#(command)"}"#) == command)
    }

    @Test("File tools keep the whole path", arguments: ["Edit", "MultiEdit", "Write", "Read"])
    func filePath(tool: String) throws {
        #expect(try detail(tool, #"{"file_path":"/Users/me/.ssh/config","content":"x"}"#) == "/Users/me/.ssh/config")
    }

    @Test("WebFetch keeps the whole URL")
    func webFetch() throws {
        #expect(try detail("WebFetch", #"{"url":"https://example.com/a?token=abc","prompt":"read"}"#) == "https://example.com/a?token=abc")
    }

    @Test("A tool Notch doesn't know shows its whole input")
    func unknownTool() throws {
        let text = try #require(try detail("mcp__mail__send", #"{"to":"a@example.com","body":"hi"}"#))
        #expect(text.contains("a@example.com"))
        #expect(text.contains("\"body\""))
    }

    @Test("No input, no detail")
    func noInput() throws {
        #expect(try detail("Bash", nil) == nil)
        #expect(try detail("mcp__mail__send", "{}") == nil)
    }

    // MARK: - When the summary isn't enough

    private func needsReview(_ tool: String, _ input: String?, cwd: String = "/Users/me/api") throws -> Bool {
        HookDecoding.needsReview(tool: tool, input: try input.map(json), cwd: cwd)
    }

    @Test("A short one-line command can be approved at a glance")
    func shortCommand() throws {
        #expect(try !needsReview("Bash", #"{"command":"npm test"}"#))
    }

    @Test("A command with more lines than the summary shows needs a look")
    func hiddenLines() throws {
        #expect(try needsReview("Bash", #"{"command":"echo ok\nrm -rf ~/Documents"}"#))
    }

    @Test("A command longer than the summary needs a look")
    func longCommand() throws {
        let command = String(repeating: "a", count: 121)
        #expect(try needsReview("Bash", #"{"command":"\#(command)"}"#))
        #expect(try !needsReview("Bash", #"{"command":"\#(String(command.dropLast()))"}"#))
    }

    @Test("A file inside the project can be approved at a glance")
    func fileInProject() throws {
        #expect(try !needsReview("Edit", #"{"file_path":"/Users/me/api/Sources/App.swift"}"#))
    }

    @Test("A file outside the project needs a look: the short path hides where it is",
          arguments: ["/Users/me/.ssh/config", "/Users/me/api-secrets/key.pem", "/etc/hosts"])
    func fileOutsideProject(path: String) throws {
        #expect(try needsReview("Write", #"{"file_path":"\#(path)"}"#))
    }

    @Test("A tool Notch doesn't know needs a look when it has input")
    func unknownToolNeedsReview() throws {
        #expect(try needsReview("mcp__mail__send", #"{"to":"a@example.com"}"#))
        #expect(try !needsReview("mcp__mail__list", "{}"))
    }

    @Test("Tools whose summary is the whole story don't", arguments: [
        ("Grep", #"{"pattern":"TODO"}"#), ("WebSearch", #"{"query":"swift"}"#), ("WebFetch", #"{"url":"https://example.com/a"}"#),
    ])
    func summaryIsEnough(tool: String, input: String) throws {
        #expect(try !needsReview(tool, input))
    }

    // MARK: - Decoding and the store carry both through

    @Test("A PermissionRequest event carries the detail and the review flag")
    func eventCarriesDetail() throws {
        let body = #"{"hook_event_name":"PermissionRequest","session_id":"s1","cwd":"/Users/me/api","tool_name":"Bash","tool_input":{"command":"echo ok\nrm -rf ~/Documents"}}"#
        let request = HTTPRequest(method: "POST", path: "/hook", query: [:], headers: [:], body: Data(body.utf8))
        let event = try #require(HookDecoding.event(from: request, now: Date(timeIntervalSince1970: 0)))
        #expect(event.toolSummary == "echo ok")
        #expect(event.toolDetail == "echo ok\nrm -rf ~/Documents")
        #expect(event.needsReview)
    }

    // MARK: - "Always allow" names every rule

    private let twoRules = #"{"type":"addRules","rules":[{"toolName":"Bash","ruleContent":"npm test:*"},{"toolName":"Bash","ruleContent":"npm run build:*"}],"behavior":"allow","destination":"localSettings"}"#
    private let readRule = #"{"type":"addRules","rules":[{"toolName":"Read","ruleContent":"//tmp/**"}],"behavior":"allow","destination":"session"}"#
    private let modeChange = #"{"type":"setMode","mode":"acceptEdits","destination":"session"}"#

    @Test("Every rule that would be saved is listed")
    func allRules() throws {
        let labels = HookDecoding.ruleLabels(from: [try json(twoRules), try json(modeChange), try json(readRule)])
        #expect(labels == ["Bash(npm test:*)", "Bash(npm run build:*)", "Read(//tmp/**)"])
    }

    @Test("The button stays short however long the rules are, and counts them")
    func buttonTitle() {
        #expect(HookDecoding.alwaysAllowTitle(for: ["Bash(npm test:*)"]) == "Always allow")
        #expect(HookDecoding.alwaysAllowTitle(for: ["Bash(rm -rf build/ios/Release/very/long/path:*)", "Bash(xcodebuild:*)", "Read(//tmp/**)"])
            == "Always allow 3 rules")
        #expect(HookDecoding.alwaysAllowTitle(for: []) == nil)
    }

    @Test("The line under the buttons names every rule that would be saved")
    func rulesLine() {
        #expect(HookDecoding.alwaysAllowRules(for: ["Bash(npm test:*)"]) == "Always allow saves Bash(npm test:*)")
        #expect(HookDecoding.alwaysAllowRules(for: ["Bash(rm -rf build/ios:*)", "Bash(xcodebuild:*)"])
            == "Always allow saves Bash(rm -rf build/ios:*) and Bash(xcodebuild:*)")
        #expect(HookDecoding.alwaysAllowRules(for: ["A", "B", "C"]) == "Always allow saves A, B and C")
        #expect(HookDecoding.alwaysAllowRules(for: []) == nil)
    }

    @Test("Beside the buttons, the same rules without repeating the button's name")
    func rulesBesideTheButtons() {
        #expect(HookDecoding.savedRules(for: ["Bash(git push:*)"]) == "saves Bash(git push:*)")
        #expect(HookDecoding.savedRules(for: ["A", "B", "C"]) == "saves A, B and C")
        #expect(HookDecoding.savedRules(for: []) == nil)
    }

    // MARK: - One rule for every place that offers a one-click answer

    private func request(tool: String = "Bash", needsReview: Bool = false) -> PendingPermission {
        PendingPermission(id: UUID(), sessionID: "s", toolName: tool, summary: "npm test", cwd: "/Users/me/api",
                          suggestions: [], ruleLabel: nil, receivedAt: Date(), needsReview: needsReview)
    }

    @Test("A request the summary shows whole can be allowed in one click")
    func quickAllow() {
        #expect(request().quickAction == .allow)
    }

    @Test("A request with more to it than its summary is opened for review, never allowed in one click")
    func quickReview() {
        #expect(request(needsReview: true).quickAction == .review)
    }

    @Test("A question is answered in Claude, whatever else is true of it")
    func quickAnswer() {
        #expect(request(tool: "AskUserQuestion").quickAction == .answer)
        #expect(request(tool: "AskUserQuestion", needsReview: true).quickAction == .answer)
    }
}
