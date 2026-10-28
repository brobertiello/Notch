import Foundation

/// Pure translation between Claude Code hook JSON and Notch's models (unit-tested).
enum HookDecoding {
    /// A hook payload forwarded by the bridge. `event` is the bridge's argument (the payload's
    /// `hook_event_name` wins when present).
    static func event(from request: HTTPRequest, now: Date) -> HookEvent? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: request.body) else { return nil }
        let rawName = json["hook_event_name"]?.string ?? request.query["event"] ?? ""
        guard let name = HookEvent.Name(rawValue: rawName), let sessionID = json["session_id"]?.string else { return nil }
        let toolName = json["tool_name"]?.string
        var suggestions: [JSONValue]?
        if case .array(let list) = json["permission_suggestions"] { suggestions = list }
        return HookEvent(
            name: name,
            sessionID: sessionID,
            cwd: json["cwd"]?.string ?? "",
            toolName: toolName,
            toolSummary: toolName.map { toolSummary(tool: $0, input: json["tool_input"]) },
            message: json["message"]?.string ?? json["error"]?.string,
            notificationType: json["notification_type"]?.string,
            permissionSuggestions: suggestions,
            receivedAt: now,
            claudePID: request.headers["x-notch-parent-pid"].flatMap { Int32($0) },
            termProgram: request.headers["x-notch-term"].flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// One line describing what a tool call does ("npm test", "Sources/App.swift").
    static func toolSummary(tool: String, input: JSONValue?) -> String {
        func field(_ key: String) -> String? { input?[key]?.string.flatMap { $0.isEmpty ? nil : $0 } }
        func shortPath(_ path: String) -> String {
            let parts = path.split(separator: "/")
            return parts.suffix(2).joined(separator: "/")
        }
        let summary: String? = switch tool {
        case "Bash": field("command").map { $0.split(separator: "\n").first.map(String.init) ?? $0 }
        case "Edit", "MultiEdit", "Write", "Read", "NotebookEdit": (field("file_path") ?? field("notebook_path")).map(shortPath)
        case "Grep", "Glob": field("pattern")
        case "WebFetch": field("url").flatMap { URL(string: $0)?.host() ?? $0 }
        case "WebSearch": field("query")
        case "Task", "Agent": field("description")
        case "AskUserQuestion": input?["questions"]?[0]?["question"]?.string ?? field("question")
        case "ExitPlanMode": "Plan ready for review"
        default: nil
        }
        let text = summary ?? tool
        return text.count > 120 ? String(text.prefix(119)) + "…" : text
    }

    /// "Bash(npm test)" from Claude's first suggested allow rule, for the "Always allow" button.
    static func ruleLabel(from suggestions: [JSONValue]?) -> String? {
        for suggestion in suggestions ?? [] where suggestion["type"]?.string == "addRules" {
            if case .array(let rules) = suggestion["rules"], let rule = rules.first, let tool = rule["toolName"]?.string {
                if let content = rule["ruleContent"]?.string, !content.isEmpty { return "\(tool)(\(content))" }
                return tool
            }
        }
        return nil
    }

    /// The PermissionRequest hook reply (hooks docs: hookSpecificOutput.decision). "Always allow"
    /// passes Claude's own suggested rules back as `updatedPermissions`, so the rule is written
    /// by Claude Code itself.
    static func permissionResponse(_ decision: PermissionDecision, suggestions: [JSONValue]) -> Data {
        var decisionObject: [String: JSONValue] = [:]
        switch decision {
        case .allowOnce:
            decisionObject["behavior"] = .string("allow")
        case .alwaysAllow:
            decisionObject["behavior"] = .string("allow")
            let rules = suggestions.filter { $0["type"]?.string == "addRules" }
            if !rules.isEmpty { decisionObject["updatedPermissions"] = .array(rules) }
        case .deny:
            decisionObject["behavior"] = .string("deny")
            decisionObject["message"] = .string("Denied from Notch")
        }
        let output: JSONValue = .object(["hookSpecificOutput": .object([
            "hookEventName": .string("PermissionRequest"),
            "decision": .object(decisionObject),
        ])])
        return (try? JSONEncoder().encode(output)) ?? Data()
    }

    /// Status-line payload → (session id, usage). Field names from the statusline docs.
    static func usage(from body: Data) -> (sessionID: String, cwd: String?, usage: AgentUsage)? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: body), let id = json["session_id"]?.string else { return nil }
        func number(_ value: JSONValue?) -> Double? {
            if case .number(let n) = value { return n }
            return nil
        }
        let usage = AgentUsage(
            contextUsedPercent: number(json["context_window"]?["used_percentage"]),
            fiveHourUsedPercent: number(json["rate_limits"]?["five_hour"]?["used_percentage"]),
            costUSD: number(json["cost"]?["total_cost_usd"]),
            model: json["model"]?["display_name"]?.string
        )
        return (id, json["cwd"]?.string ?? json["workspace"]?["current_dir"]?.string, usage)
    }

    /// What Claude Code shows in its status bar: "Opus · 8% context · 5h 24%".
    static func statusLine(_ usage: AgentUsage) -> String {
        var parts: [String] = []
        if let model = usage.model { parts.append(model) }
        if let context = usage.contextUsedPercent { parts.append("\(Int(context.rounded()))% context") }
        if let fiveHour = usage.fiveHourUsedPercent { parts.append("5h \(Int(fiveHour.rounded()))%") }
        return parts.joined(separator: " · ")
    }
}
