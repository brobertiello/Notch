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
            question: toolName.flatMap { $0.hasSuffix("wrap_up") ? json["tool_input"]?["ask"]?.string : nil }.flatMap { $0.isEmpty ? nil : $0 },
            toolDetail: toolName.flatMap { toolDetail(tool: $0, input: json["tool_input"]) },
            needsReview: toolName.map { needsReview(tool: $0, input: json["tool_input"], cwd: json["cwd"]?.string ?? "") } ?? false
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

    /// Tools that read or write one file, named by `file_path` (or `notebook_path`).
    private static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "Read", "NotebookEdit"]
    /// A summary longer than this is cut.
    static let summaryLimit = 120

    private static func field(_ key: String, in input: JSONValue?) -> String? {
        input?[key]?.string.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func filePath(in input: JSONValue?) -> String? {
        field("file_path", in: input) ?? field("notebook_path", in: input)
    }

    /// One line describing what a tool call does ("npm test", "Sources/App.swift"). Short on
    /// purpose, for ears and lists: `toolDetail` is the uncut version and `needsReview` says
    /// when the difference matters.
    static func toolSummary(tool: String, input: JSONValue?) -> String {
        func field(_ key: String) -> String? { Self.field(key, in: input) }
        func shortPath(_ path: String) -> String {
            let parts = path.split(separator: "/")
            return parts.suffix(2).joined(separator: "/")
        }
        let summary: String? = switch tool {
        case "Bash": field("command").map { $0.split(separator: "\n").first.map(String.init) ?? $0 }
        case _ where fileTools.contains(tool): filePath(in: input).map(shortPath)
        case "Grep", "Glob": field("pattern")
        case "WebFetch": field("url").flatMap { URL(string: $0)?.host() ?? $0 }
        case "WebSearch": field("query")
        case "Task", "Agent": field("description")
        case "AskUserQuestion": input?["questions"]?[0]?["question"]?.string ?? field("question")
        case "ExitPlanMode": "Plan ready for review"
        default: nil
        }
        let text = summary ?? tool
        return text.count > summaryLimit ? String(text.prefix(summaryLimit - 1)) + "…" : text
    }

    /// Everything a tool call will run or touch, uncut.
    /// The whole command, the whole path, the whole URL; for a tool Notch has no summary for,
    /// its whole input as JSON. nil when there is nothing more to show than the tool's name.
    static func toolDetail(tool: String, input: JSONValue?) -> String? {
        switch tool {
        case "Bash": return field("command", in: input)
        case _ where fileTools.contains(tool): return filePath(in: input)
        case "Grep", "Glob": return field("pattern", in: input)
        case "WebFetch": return field("url", in: input)
        case "WebSearch": return field("query", in: input)
        case "Task", "Agent": return field("prompt", in: input) ?? field("description", in: input)
        case "AskUserQuestion", "ExitPlanMode": return nil
        default: return prettyJSON(input)
        }
    }

    private static func prettyJSON(_ value: JSONValue?) -> String? {
        guard case .object(let object) = value, !object.isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) }
    }

    /// Whether the one-line summary leaves out something worth seeing before approving, so
    /// the request must be opened rather than allowed from the closed notch:
    /// - a Bash command with more than one line, or longer than the summary;
    /// - a file outside the session's folder (the summary keeps only the last two path parts);
    /// - a tool Notch has no summary for (an MCP tool) that was given input.
    static func needsReview(tool: String, input: JSONValue?, cwd: String) -> Bool {
        switch tool {
        case "Bash":
            guard let command = field("command", in: input) else { return false }
            return command.contains(where: \.isNewline) || command.count > summaryLimit
        case _ where fileTools.contains(tool):
            guard let path = filePath(in: input) else { return false }
            return !isInside(path, folder: cwd)
        case "Grep", "Glob", "WebFetch", "WebSearch", "Task", "Agent", "AskUserQuestion", "ExitPlanMode":
            return false
        default:
            return prettyJSON(input) != nil
        }
    }

    /// "/a/b/c.txt" is inside "/a/b" but "/a/b-other/c.txt" is not. Compares whole path parts
    /// after resolving "." and "..".
    private static func isInside(_ path: String, folder: String) -> Bool {
        guard !folder.isEmpty else { return false }
        let file = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let parent = URL(fileURLWithPath: folder).standardizedFileURL.pathComponents
        return file.count > parent.count && Array(file.prefix(parent.count)) == parent
    }

    /// Every rule "Always allow" would save, as "Bash(npm test)", in the order Claude sent
    /// them (`permissionResponse` passes all of them back).
    static func ruleLabels(from suggestions: [JSONValue]?) -> [String] {
        var labels: [String] = []
        for suggestion in suggestions ?? [] where suggestion["type"]?.string == "addRules" {
            guard case .array(let rules) = suggestion["rules"] else { continue }
            for rule in rules {
                guard let tool = rule["toolName"]?.string else { continue }
                if let content = rule["ruleContent"]?.string, !content.isEmpty {
                    labels.append("\(tool)(\(content))")
                } else {
                    labels.append(tool)
                }
            }
        }
        return labels
    }

    /// "Always allow" / "Always allow 3 rules": short whatever the rules are (a rule in the
    /// title got cut in the middle), and it says when it saves more than one. The rules
    /// themselves are in `alwaysAllowRules`. nil without rules.
    static func alwaysAllowTitle(for rules: [String]) -> String? {
        guard !rules.isEmpty else { return nil }
        return rules.count == 1 ? "Always allow" : "Always allow \(rules.count) rules"
    }

    /// "Always allow saves Bash(npm test:*) and Read(//tmp/**)": every rule, for the line under
    /// the buttons, so nothing is saved that wasn't shown. nil without rules.
    static func alwaysAllowRules(for rules: [String]) -> String? {
        savedRules(for: rules).map { "Always allow " + $0 }
    }

    /// "saves Bash(npm test:*)": the same, for beside the button when it fits there.
    static func savedRules(for rules: [String]) -> String? {
        guard let last = rules.last else { return nil }
        return "saves " + (rules.count == 1 ? last : rules.dropLast().joined(separator: ", ") + " and " + last)
    }

    /// "Bash(npm test)" from Claude's first suggested allow rule.
    static func ruleLabel(from suggestions: [JSONValue]?) -> String? {
        ruleLabels(from: suggestions).first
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
