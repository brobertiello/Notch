import AppKit
import SwiftUI

// Pieces shared by the Agents page, Home card, ears and peeks.

extension AgentStatus {
    /// SPEC §2.2: amber needs you, violet asked you, blue working, green done, grey ring idle (failed = red).
    var dotColor: Color {
        switch self {
        case .needsYou: Theme.Colors.statusNeedsYou
        case .asked: Theme.Colors.statusAsked
        case .working: Theme.Colors.statusWorking
        case .done: Theme.Colors.statusDone
        case .idle: Theme.Colors.statusIdle
        case .failed: Theme.Colors.statusFailed
        }
    }

    /// For VoiceOver (the dots themselves are hidden).
    var spokenName: String {
        switch self {
        case .needsYou: "Needs you"
        case .asked: "Asked you"
        case .working: "Working"
        case .done: "Done"
        case .idle: "Idle"
        case .failed: "Failed"
        }
    }
}

/// 8 pt session status dot; idle is a grey ring.
struct AgentStatusDot: View {
    let status: AgentStatus

    var body: some View {
        Circle()
            .fill(status.dotColor)
            .overlay {
                if status == .idle {
                    Circle().strokeBorder(Theme.Colors.statusIdleRing, lineWidth: Theme.Size.agentsIdleRingWidth)
                }
            }
            .frame(width: Theme.Size.statusDot, height: Theme.Size.statusDot)
            .accessibilityHidden(true)
    }
}

/// Amber "needs you" dot with a ring that pulses (Core Animation, so the motion runs in the
/// render server; static under Reduce Motion or while off screen). Lays out as the 8 pt dot —
/// the ring draws outside its bounds, like the prototype's box-shadow.
struct AgentPulsingDot: NSViewRepresentable {
    func makeNSView(context: Context) -> AgentPulsingDotNSView {
        AgentPulsingDotNSView()
    }

    func updateNSView(_ view: AgentPulsingDotNSView, context: Context) {
        view.update(dot: NSColor(Theme.Colors.statusNeedsYou).cgColor, halo: NSColor(Theme.Colors.agentsDotHalo).cgColor)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: AgentPulsingDotNSView, context: Context) -> CGSize? {
        CGSize(width: Theme.Size.statusDot, height: Theme.Size.statusDot)
    }
}

final class AgentPulsingDotNSView: NSView {
    private static let animationKey = "pulse"
    private let halo = CALayer()
    private let dot = CALayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        layer?.addSublayer(halo)
        layer?.addSublayer(dot)
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(dot dotColor: CGColor, halo haloColor: CGColor) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.backgroundColor = dotColor
        halo.backgroundColor = haloColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dot.frame = bounds
        dot.cornerRadius = bounds.width / 2
        let ring = bounds.insetBy(dx: -Theme.Size.agentsDotHalo, dy: -Theme.Size.agentsDotHalo)
        halo.frame = ring
        halo.cornerRadius = ring.width / 2
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applyAnimation()
    }

    private func applyAnimation() {
        let animate = window != nil && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        guard animate else {
            halo.removeAnimation(forKey: Self.animationKey)
            return
        }
        guard halo.animation(forKey: Self.animationKey) == nil else { return }

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1
        scale.toValue = Theme.Size.agentsPulseScale
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = Theme.Motion.agentPulse
        group.autoreverses = true
        group.repeatCount = .infinity
        group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        group.isRemovedOnCompletion = false
        halo.add(group, forKey: Self.animationKey)
    }
}

/// Rounded-rect action button (permission card, Home card, "Jump to terminal").
struct AgentsButtonStyle: ButtonStyle {
    var fill = Theme.Colors.chip
    var foreground = Theme.Colors.textPrimary
    var font = Theme.Fonts.body
    var paddingV = Theme.Size.agentsButtonPaddingV
    var paddingH = Theme.Size.agentsButtonPaddingH
    var radius = Theme.Radius.row

    /// Accent fill, black semibold text (Allow).
    static func prominent(font: Font = Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold),
                          paddingV: CGFloat = Theme.Size.agentsButtonPaddingV,
                          paddingH: CGFloat = Theme.Size.agentsButtonPaddingH,
                          radius: CGFloat = Theme.Radius.row) -> AgentsButtonStyle {
        AgentsButtonStyle(fill: Theme.Colors.accent, foreground: Theme.Colors.textOnAccent, font: font,
                          paddingV: paddingV, paddingH: paddingH, radius: radius)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.vertical, paddingV)
            .padding(.horizontal, paddingH)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Small accent "Allow" in the closed-notch right ear.
struct AgentEarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
            .foregroundStyle(Theme.Colors.textOnAccent)
            .lineLimit(1)
            .padding(.vertical, Theme.Size.agentsEarButtonPaddingV)
            .padding(.horizontal, Theme.Size.agentsEarButtonPaddingH)
            .background(RoundedRectangle(cornerRadius: Theme.Size.agentsEarButtonRadius, style: .continuous)
                .fill(Theme.Colors.accent))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Size.agentsEarButtonRadius, style: .continuous))
    }
}

/// Strings shared by the Agents views.
@MainActor
enum AgentText {
    /// Tools whose summary is a file path.
    private static let fileTools: Set<String> = ["Edit", "MultiEdit", "Write", "Read", "NotebookEdit"]

    /// "4m", "1h", "2d" ("now" under a minute).
    /// SF Symbol for a tool in the activity tail.
    static func toolSymbol(_ tool: String) -> String {
        switch tool {
        case "Bash": "terminal"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil"
        case "Read": "doc.text"
        case "Grep", "Glob": "magnifyingglass"
        case "WebFetch", "WebSearch": "globe"
        case "Task", "Agent": "person.2"
        case "TodoWrite": "checklist"
        default: tool.hasPrefix("mcp__") ? "puzzlepiece.extension" : "wrench.and.screwdriver"
        }
    }

    /// Tail dot colors: commands blue, edits amber, reads grey.
    static func toolColor(_ tool: String) -> Color {
        switch tool {
        case "Bash": Theme.Colors.statusWorking
        case "Edit", "MultiEdit", "Write", "NotebookEdit": Theme.Colors.accent
        case "Task", "Agent": Theme.Colors.pomodoroLongBreak
        default: Theme.Colors.textTertiary
        }
    }

    /// A wall-clock time the way the user's clock reads, without AM/PM: "3:15" on a 12-hour
    /// clock, "15:15" on a 24-hour one. (Not "03:15" in the afternoon.)
    static func clock(_ date: Date, locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        // "h:mm a" or "HH:mm" for this locale and the user's 12/24-hour setting, minus the "a".
        let pattern = DateFormatter.dateFormat(fromTemplate: "jmm", options: 0, locale: locale) ?? "HH:mm"
        formatter.dateFormat = pattern.replacingOccurrences(of: "a", with: "").trimmingCharacters(in: .whitespaces)
        return formatter.string(from: date)
    }

    /// How long an activity lasted: until the next one, or "now" while it's still running.
    /// "BASH · SWIFT TEST · 3:31 – 3:38" over the activity narrowed to one timeline bar.
    static func segmentTitle(_ segment: AgentTimeline.Segment) -> String {
        return "\(segment.label.uppercased()) · \(clock(segment.start)) – \(clock(segment.end))"
    }

    static func took(_ item: AgentActivity, next: AgentActivity?, stillRunning: Bool) -> String {
        guard item.tool != nil else { return "" }
        if stillRunning { return "now" }
        guard let next else { return "" }
        let seconds = max(0, next.time.timeIntervalSince(item.time))
        return seconds < 60 ? "\(Int(seconds))s" : "\(Int(seconds / 60))m"
    }

    /// A subagent's second line: what it's doing, or how it ended.
    static func subagentDetail(_ agent: AgentSubagent) -> String {
        if agent.isRunning { return agent.lastTool ?? agent.task ?? "Starting…" }
        return agent.result ?? "Done" + (agent.toolCount > 0 ? " · \(agent.toolCount) tool \(agent.toolCount == 1 ? "call" : "calls")" : "")
    }

    /// "1m 20s", "45s".
    static func elapsed(from start: Date, to end: Date) -> String {
        let seconds = Int(max(0, end.timeIntervalSince(start)))
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }

    /// "api in 4m: “All 42 tests pass.”" for the away banner.
    static func awaySummary(_ task: FinishedTask) -> String {
        var text = task.sessionName
        if let duration = task.duration, duration >= 1 {
            text += duration < 60 ? " in \(Int(duration))s" : " in \(Int(duration / 60))m"
        }
        if task.failed { text += " (failed)" }
        if let message = task.message { text += ": “\(message.prefix(60))\(message.count > 60 ? "…" : "")”" }
        return text
    }

    /// "4m · 2:31 PM": how long the turn took, and when it ended.
    static func finishedDetail(_ task: FinishedTask) -> String {
        let time = task.finishedAt.formatted(date: .omitted, time: .shortened)
        guard let duration = task.duration, duration >= 1 else { return time }
        let length = duration < 60 ? "\(Int(duration))s" : duration < 3600 ? "\(Int(duration / 60))m"
            : "\(Int(duration / 3600))h \(Int(duration.truncatingRemainder(dividingBy: 3600) / 60))m"
        return "\(length) · \(time)"
    }

    static func age(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        switch seconds {
        case ..<60: return "now"
        case ..<3600: return "\(Int(seconds / 60))m"
        case ..<86_400: return "\(Int(seconds / 3600))h"
        default: return "\(Int(seconds / 86_400))d"
        }
    }

    /// "4 minutes", "1 hour" for VoiceOver.
    static func spokenAge(since date: Date, now: Date) -> String {
        let seconds = max(0, now.timeIntervalSince(date))
        guard seconds >= 60 else { return "less than a minute" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 1
        formatter.unitsStyle = .full
        return formatter.string(from: seconds) ?? age(since: date, now: now)
    }

    /// "~/code/api-server".
    static func shortPath(_ path: String) -> String {
        (path as NSString).abbreviatingWithTildeInPath
    }

    /// The session's name (project folder), or the request's folder if the session is unknown.
    static func sessionName(for request: PendingPermission, in store: AgentStore) -> String {
        if let session = store.sessions.first(where: { $0.id == request.sessionID }) { return session.name }
        let folder = (request.cwd as NSString).lastPathComponent
        return folder.isEmpty ? request.cwd : folder
    }

    static func hostName(for request: PendingPermission, in store: AgentStore) -> String? {
        store.sessions.first { $0.id == request.sessionID }?.host?.name
    }

    /// Questions are answered in Claude's own picker: "Answer in Terminal".
    static func answerTitle(for request: PendingPermission, in store: AgentStore) -> String {
        "Answer in \(hostName(for: request, in: store) ?? "terminal")"
    }

    /// Permission card title: "Run a shell command", "Edit a file", …
    static func title(for request: PendingPermission) -> String {
        switch request.toolName {
        case "AskUserQuestion": "Claude has a question"
        case "ExitPlanMode": "Review the plan"
        case "Bash": "Run a shell command"
        case "Edit", "MultiEdit", "NotebookEdit": "Edit a file"
        case "Write": "Write a file"
        case "Read": "Read a file"
        case "WebFetch": "Fetch a web page"
        case "WebSearch": "Search the web"
        default: "Use \(request.toolName)"
        }
    }

    /// Home row: "wants to run", "wants to edit", …
    static func verb(for request: PendingPermission) -> String {
        switch request.toolName {
        case "AskUserQuestion": "is asking"
        case "ExitPlanMode": "has a plan ready"
        case "Bash": "wants to run"
        case "Edit", "MultiEdit", "NotebookEdit", "Write": "wants to edit"
        case "Read": "wants to read"
        case "WebFetch": "wants to fetch"
        case "WebSearch": "wants to search"
        default: "wants to use \(request.toolName)"
        }
    }

    /// Right ear: "npm test?", "Edit App.swift?".
    static func shortAction(for request: PendingPermission) -> String {
        let summary = request.summary.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        if request.isQuestion { return summary.isEmpty ? title(for: request) : summary }
        if request.toolName == "Bash", !summary.isEmpty { return "\(summary)?" }
        if fileTools.contains(request.toolName), !summary.isEmpty {
            return "\(request.toolName) \((summary as NSString).lastPathComponent)?"
        }
        return summary.isEmpty ? "\(request.toolName)?" : "\(request.toolName) \(summary)?"
    }

    /// Every rule "Always allow" saves, one per line, for the button's tooltip and VoiceOver.
    static func alwaysAllowHelp(_ request: PendingPermission) -> String {
        "Always allow " + request.ruleLabels.joined(separator: "\n")
    }

    /// "Allowed npm test" style VoiceOver phrase for the request ("Bash: npm test").
    static func spoken(_ request: PendingPermission) -> String {
        request.summary.isEmpty ? request.toolName : "\(request.toolName): \(request.summary)"
    }

    /// "61%" or "—".
    static func percent(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()))%"
    }

    /// "$1.24" or "—".
    static func cost(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "$%.2f", value)
    }

    /// "151K of 1M" (context tokens), or nil when the transcript hasn't been read.
    static func tokens(_ usage: AgentUsage) -> String? {
        guard let tokens = usage.contextTokens, let window = usage.contextWindow else { return nil }
        return "\(compact(tokens)) of \(compact(window))"
    }

    /// 151_316 → "151K", 1_000_000 → "1M".
    static func compact(_ count: Int) -> String {
        if count >= 1_000_000 {
            let millions = Double(count) / 1_000_000
            return millions == millions.rounded() ? "\(Int(millions))M" : String(format: "%.1fM", millions)
        }
        return count >= 1_000 ? "\(Int((Double(count) / 1_000).rounded()))K" : "\(count)"
    }

    /// One limit on one line: "42% · 4:10" (resets today), "18% · Mon" (another day), "42%"
    /// (no reset time known), "—" (no reading yet).
    static func limitDetail(percent: Double?, resetsAt: Date?, now: Date = Date(),
                            locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        guard let percent else { return "—" }
        let share = Self.percent(percent)
        guard let resetsAt, resetsAt > now else { return share }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        if calendar.isDate(resetsAt, inSameDayAs: now) { return "\(share) · \(clock(resetsAt, locale: locale, timeZone: timeZone))" }
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return "\(share) · \(formatter.string(from: resetsAt))"
    }

    /// "resets 4:30 PM" (today), "resets Mon" (later this week), nil when unknown or past.
    static func resets(_ date: Date?, now: Date = Date()) -> String? {
        guard let date, date > now else { return nil }
        let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
        return "resets " + (sameDay ? date.formatted(date: .omitted, time: .shortened)
                                    : date.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
    }
}

/// One line of a session's activity: the time, a tool call (colored dot, tool, what it ran or
/// touched) or another event as text, and how long it took.
struct AgentActivityLine: View {
    let item: AgentActivity
    let took: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            Text(AgentText.clock(item.time))
                .font(Theme.Fonts.mono(Theme.FontSize.caption))
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(width: Theme.Size.agentsActivityTimeWidth, alignment: .leading)
            if let tool = item.tool {
                Circle()
                    .fill(AgentText.toolColor(tool))
                    .frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
                    .accessibilityHidden(true)
                Text(tool)
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .frame(width: Theme.Size.agentsToolNameWideWidth, alignment: .leading)
                Text(item.detail ?? "")
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.agentsCommandText)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(item.text)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(took)
                .font(Theme.Fonts.mono(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(width: Theme.Size.agentsTookWidth, alignment: .trailing)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.time.formatted(date: .omitted, time: .shortened)), \(item.text)\(took.isEmpty ? "" : ", \(took)")")
    }
}

/// The selected session's figures, for the strip in its card.
@MainActor
enum AgentStats {
    struct Stat: Equatable, Identifiable {
        var id: String { label }
        let value: String
        let label: String
        /// Set for a share of something (context): drawn as a ring.
        var fraction: Double?
    }

    /// Context and cost once the status line (or transcript) has reported them, then the counts.
    static func make(_ session: AgentSession) -> [Stat] {
        func count(_ number: Int, _ one: String, _ many: String) -> Stat { Stat(value: "\(number)", label: number == 1 ? one : many) }
        var stats: [Stat] = []
        if let percent = session.usage.contextPercent {
            stats.append(Stat(value: AgentText.percent(percent), label: "context", fraction: percent / 100))
        }
        if let cost = session.usage.costUSD { stats.append(Stat(value: AgentText.cost(cost), label: "cost")) }
        return stats + [count(session.filesTouched.count, "file", "files"),
                        count(session.recent.filter { $0.tool != nil }.count, "tool call", "tool calls"),
                        count(session.subagents.count, "subagent", "subagents")]
    }
}
