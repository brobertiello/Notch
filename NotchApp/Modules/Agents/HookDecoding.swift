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
            termProgram: request.headers["x-notch-term"].flatMap { $0.isEmpty ? nil : $0 },
            transcriptPath: json["transcript_path"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            agentID: json["agent_id"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            agentType: json["agent_type"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            lastAssistantMessage: json["last_assistant_message"]?.string.flatMap { $0.isEmpty ? nil : $0 },
            question: toolName.flatMap { $0.hasSuffix("wrap_up") ? json["tool_input"]?["ask"]?.string : nil }.flatMap { $0.isEmpty ? nil : $0 }
        )
    }

    /// The question a reply ends with ("…? ", the last sentence of its last line), or nil.
    static func trailingQuestion(_ text: String?) -> String? {
        guard let text else { return nil }
        let lastLine = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.last { !$0.isEmpty } ?? ""
        let stripped = lastLine.trimmingCharacters(in: CharacterSet(charactersIn: "*_` "))
        guard stripped.hasSuffix("?") else { return nil }
        // The last sentence: after the previous ". ", "! " or "? ".
        var start = stripped.startIndex
        for marker in [". ", "! ", "? "] {
            if let range = stripped.dropLast().range(of: marker, options: .backwards), range.upperBound > start { start = range.upperBound }
        }
        let sentence = String(stripped[start...])
        return sentence.count > 140 ? String(sentence.prefix(139)) + "…" : sentence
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
            model: json["model"]?["display_name"]?.string,
            sevenDayUsedPercent: number(json["rate_limits"]?["seven_day"]?["used_percentage"])
        )
        return (id, json["cwd"]?.string ?? json["workspace"]?["current_dir"]?.string, usage)
    }

    /// The plan limits in a status-line payload, or nil when it reports none.
    static func limits(from body: Data, now: Date) -> AgentLimits? {
        guard let json = try? JSONDecoder().decode(JSONValue.self, from: body), let limits = json["rate_limits"] else { return nil }
        func percent(_ window: String) -> Double? {
            if case .number(let n) = limits[window]?["used_percentage"] { return n }
            return nil
        }
        func resets(_ window: String) -> Date? {
            switch limits[window]?["resets_at"] {
            case .number(let seconds): Date(timeIntervalSince1970: seconds)
            case .string(let text): (try? Date(text, strategy: .iso8601)) ?? Double(text).map(Date.init(timeIntervalSince1970:))
            default: nil
            }
        }
        let result = AgentLimits(fiveHourPercent: percent("five_hour"), fiveHourResetsAt: resets("five_hour"),
                                 sevenDayPercent: percent("seven_day"), sevenDayResetsAt: resets("seven_day"), updatedAt: now)
        return result.fiveHourPercent == nil && result.sevenDayPercent == nil ? nil : result
    }

    /// Context use from the end of a session transcript (JSONL): the input, cache-read and
    /// cache-write tokens of the latest main-thread reply. `tail` may start mid-line.
    static func contextUsage(transcriptTail tail: Data) -> (tokens: Int, model: String?)? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(line)),
                  json["type"]?.string == "assistant", json["isSidechain"] != .bool(true),
                  let usage = json["message"]?["usage"] else { continue }
            func count(_ key: String) -> Int {
                if case .number(let n) = usage[key] { return Int(n) }
                return 0
            }
            let tokens = count("input_tokens") + count("cache_read_input_tokens") + count("cache_creation_input_tokens")
            guard tokens > 0 else { continue }
            return (tokens, json["message"]?["model"]?.string)
        }
        return nil
    }

    /// The first line or two of Claude's latest main-thread reply in a transcript tail
    /// (JSONL; `tail` may start mid-line), for the "while you were away" summary.
    static func lastAssistantText(transcriptTail tail: Data, limit: Int = 200) -> String? {
        for line in tail.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let json = try? JSONDecoder().decode(JSONValue.self, from: Data(line)),
                  json["type"]?.string == "assistant", json["isSidechain"] != .bool(true),
                  case .array(let content) = json["message"]?["content"] else { continue }
            let text = content.compactMap { $0["type"]?.string == "text" ? $0["text"]?.string : nil }
                .joined(separator: " ")
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            guard !text.isEmpty else { continue }
            return text.count > limit ? String(text.prefix(limit - 1)) + "…" : text
        }
        return nil
    }

    /// Context window for a model id. The Claude 5 models have 1M tokens; older ones 200K
    /// unless running with the 1M option ("[1m]") — or already past 200K.
    static func contextWindow(model: String?, tokens: Int) -> Int {
        let id = model?.lowercased() ?? ""
        let millionModels = ["claude-opus-5", "claude-sonnet-5", "claude-fable-5", "claude-haiku-5"]
        if id.contains("[1m]") || millionModels.contains(where: id.hasPrefix) || tokens > 200_000 { return 1_000_000 }
        return 200_000
    }

    /// What Claude Code shows in its status bar: "Opus · 8% context · 5h 24%".
    static func statusLine(_ usage: AgentUsage) -> String {
        var parts: [String] = []
        if let model = usage.model { parts.append(model) }
        if let context = usage.contextUsedPercent { parts.append("\(Int(context.rounded()))% context") }
        if let fiveHour = usage.fiveHourUsedPercent { parts.append("5h \(Int(fiveHour.rounded()))%") }
        if let sevenDay = usage.sevenDayUsedPercent { parts.append("7d \(Int(sevenDay.rounded()))%") }
        return parts.joined(separator: " · ")
    }
}
