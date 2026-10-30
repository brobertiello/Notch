import SwiftUI

/// Agents page: sessions grouped by state on the left (needs you, working, done, idle) with a
/// small context bar each; on the right a one-line "while you were away" banner, the queued
/// permission requests as chips over the selected request, then the selected session's live
/// tool tail (with how long each call took) beside its context ring and plan limits.
struct AgentsPage: View {
    let store: AgentStore
    /// Shown instead of the empty state's detail while the hooks aren't installed.
    let installHint: String
    /// Which queued request is shown (they're answered in any order).
    @State private var requestID: UUID?

    var body: some View {
        Group {
            if store.sessions.isEmpty && store.pending.isEmpty {
                PlaceholderContent(icon: "terminal",
                                   title: "No Claude Code sessions yet",
                                   detail: store.hooksInstalled ? "Start claude in a terminal — sessions show up here" : installHint)
            } else {
                // Every live agent and its subagents on the left; the selected agent's timeline and
                // activity in the middle; account-wide limits and the agent's totals on the right.
                HStack(alignment: .top, spacing: Theme.Spacing.md) {
                    AgentSessionList(store: store, selectedID: selectedSession?.id)
                        .frame(width: Theme.Size.agentsSessionListWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                    VStack(spacing: Theme.Spacing.md) {
                        if let request = selectedRequest {
                            AgentPermissionCard(request: request, store: store) { requestID = $0 }
                        }
                        if let session = selectedSession {
                            AgentSessionDetails(session: session, store: store)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    VStack(spacing: Theme.Spacing.md) {
                        AgentPlanLimits(limits: store.limits)
                        if let session = selectedSession {
                            AgentContextCard(usage: session.usage)
                            AgentTotalsCard(session: session)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(width: Theme.Size.agentsRailWidth)
                }
            }
        }
        // The panel gives every page `Theme.Size.pageHeight`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.Colors.textPrimary)
        .onAppear { store.pageAppeared() }
        .onDisappear { store.pageDisappeared() }
    }

    private var selectedRequest: PendingPermission? {
        store.pending.first { $0.id == requestID } ?? store.pending.first
    }

    /// The chosen session, else the one the pending request belongs to, else the most recent.
    private var selectedSession: AgentSession? {
        if let id = store.selectedSessionID, let session = store.sessions.first(where: { $0.id == id }) {
            return session
        }
        if let request = selectedRequest, let session = store.sessions.first(where: { $0.id == request.sessionID }) {
            return session
        }
        return store.sessions.first
    }
}

// MARK: Session list

/// The session list's groups, in order. Pure — tested.
enum AgentSessionGroups {
    static func group(_ sessions: [AgentSession]) -> [(title: String, sessions: [AgentSession])] {
        let order: [(String, (AgentStatus) -> Bool)] = [
            ("NEEDS YOU", { $0 == .needsYou }),
            ("YOUR TURN", { $0 == .asked }),
            ("WORKING", { $0 == .working }),
            ("DONE", { $0 == .done || $0 == .failed }),
            ("IDLE", { $0 == .idle }),
        ]
        return order.compactMap { title, matches in
            let members = sessions.filter { matches($0.status) }
            return members.isEmpty ? nil : (title, members)
        }
    }
}

private struct AgentSessionList: View {
    let store: AgentStore
    let selectedID: String?

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                    ForEach(AgentSessionGroups.group(store.sessions), id: \.title) { group in
                        Text(group.title)
                            .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
                            .tracking(Theme.Size.agentsCaptionTracking)
                            .foregroundStyle(Theme.Colors.textTertiary)
                            .padding(.horizontal, Theme.Spacing.xs)
                            .padding(.top, Theme.Spacing.xs)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.sessions) { session in
                            AgentSessionRow(session: session, isSelected: session.id == selectedID, now: context.date) {
                                store.selectedSessionID = session.id
                            }
                            if !session.subagents.isEmpty {
                                AgentSubagentList(agents: session.subagents, now: context.date)
                            }
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sessions")
    }
}

private struct AgentSessionRow: View {
    let session: AgentSession
    let isSelected: Bool
    let now: Date
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Size.agentsItemGap) {
                    AgentStatusDot(status: session.status)
                    Text(session.name)
                        .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                        .foregroundStyle(session.status == .idle ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
                    Spacer(minLength: Theme.Spacing.xs)
                    Text(AgentText.age(since: session.startedAt, now: now))
                        .font(Theme.Fonts.mono(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                Text(session.statusText)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(session.status == .needsYou ? Theme.Colors.accentTextMuted : Theme.Colors.textSecondary)
                    .padding(.top, 3)
                if let context = session.usage.contextPercent {
                    ProgressLine(fraction: context / 100, height: 3,
                                 fill: context > 80 ? Theme.Colors.statusFailed : Theme.Colors.statusWorking)
                        .padding(.top, Theme.Spacing.sm)
                        .accessibilityLabel("Context \(Int(context.rounded())) percent")
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Theme.Spacing.md)
            .padding(.horizontal, Theme.Spacing.md)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                .fill(session.status == .needsYou ? Theme.Colors.accentTintBg : Theme.Colors.agentsRowBg))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                        .strokeBorder(session.status == .needsYou ? Theme.Colors.agentsRowNeedsYouBorder : Theme.Colors.agentsSelectedBorder)
                }
            }
        }
        .buttonStyle(ToolsPlainButtonStyle())
        .accessibilityLabel("\(session.name), \(session.status.spokenName), \(session.statusText)")
        .accessibilityHint("Shows this session's activity")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A session's subagents, under its row: a guide line, then one row each.
private struct AgentSubagentList: View {
    let agents: [AgentSubagent]
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(agents) { agent in
                HStack(alignment: .top, spacing: Theme.Size.agentsItemGap) {
                    AgentStatusDot(status: agent.isRunning ? .working : .done)
                        .padding(.top, 3)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: Theme.Spacing.xs) {
                            Text(agent.type)
                                .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
                                .foregroundStyle(agent.isRunning ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                            if let task = agent.task {
                                Text(task)
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(Theme.Colors.textSecondary)
                            }
                            Spacer(minLength: Theme.Spacing.xs)
                            // Running: its age (the list redraws each minute); finished: how long it took.
                            Text(agent.finishedAt.map { AgentText.elapsed(from: agent.startedAt, to: $0) } ?? AgentText.age(since: agent.startedAt, now: now))
                                .font(Theme.Fonts.mono(Theme.FontSize.micro))
                                .foregroundStyle(Theme.Colors.textTertiary)
                        }
                        Text(AgentText.subagentDetail(agent))
                            .font(agent.isRunning ? Theme.Fonts.mono(Theme.FontSize.micro) : Theme.Fonts.ui(Theme.FontSize.micro))
                            .foregroundStyle(agent.isRunning ? Theme.Colors.agentsCommandText : Theme.Colors.textTertiary)
                            .truncationMode(.middle)
                    }
                    .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Subagent \(agent.type), \(agent.isRunning ? "running" : "finished"), \(AgentText.subagentDetail(agent))")
            }
        }
        .padding(.leading, Theme.Size.agentsSubagentIndent)
        .padding(.trailing, Theme.Spacing.md)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Theme.Colors.track)
                .frame(width: 1)
                .padding(.leading, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
        }
    }
}

// MARK: Away banner

// MARK: Permission request

private struct AgentPermissionCard: View {
    let request: PendingPermission
    let store: AgentStore
    let select: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.sm) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.sm) {
                        ForEach(store.pending) { queued in
                            chip(queued)
                        }
                    }
                }
                AgentHoldCountdown(request: request)
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                Text(AgentText.title(for: request))
                    .font(Theme.Fonts.ui(Theme.FontSize.title, weight: .semibold))
                Text(AgentText.shortPath(request.cwd))
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .truncationMode(.head)
                Spacer(minLength: Theme.Spacing.sm)
                Text(request.toolName)
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            .lineLimit(1)
            if !request.summary.isEmpty {
                Text(request.summary)
                    .font(Theme.Fonts.mono(Theme.FontSize.small))
                    .foregroundStyle(Theme.Colors.agentsCommandText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.sm + 2)
                    .padding(.horizontal, Theme.Spacing.lg)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.agentsCommandBg))
            }
            buttons
        }
        .padding(.vertical, Theme.Spacing.lg)
        .padding(.horizontal, Theme.Size.agentsCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous).fill(Theme.Colors.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous).strokeBorder(Theme.Colors.accentTintBorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(request.isQuestion ? "Question from Claude" : "Permission request")
    }

    private func chip(_ queued: PendingPermission) -> some View {
        let isSelected = queued.id == request.id
        return Button { select(queued.id) } label: {
            Text("\(AgentText.sessionName(for: queued, in: store)) · \(queued.summary.isEmpty ? queued.toolName : queued.summary)")
                .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Theme.Colors.accent : Theme.Colors.textSecondary)
                .lineLimit(1)
                .frame(maxWidth: Theme.Size.agentsSessionListWidth)
                .padding(.horizontal, Theme.Spacing.md)
                .padding(.vertical, Theme.Spacing.xs)
                .background(Capsule().fill(isSelected ? Theme.Colors.accentTintBg : Theme.Colors.surfaceRaised))
                .overlay { if isSelected { Capsule().strokeBorder(Theme.Colors.accent) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Request from \(AgentText.sessionName(for: queued, in: store)): \(AgentText.spoken(queued))")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var buttons: some View {
        if request.isQuestion {
            HStack(spacing: Theme.Size.agentsItemGap) {
                Button(AgentText.answerTitle(for: request, in: store)) { store.answer(request) }
                    .buttonStyle(AgentsButtonStyle.prominent())
                    .fixedSize()
                Text("Pick your answer there — Claude is waiting.")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: Theme.Size.agentsItemGap) {
                Button("Allow once") { store.decide(request, .allowOnce) }
                    .buttonStyle(AgentsButtonStyle.prominent())
                    .fixedSize()
                    .accessibilityLabel("Allow \(AgentText.spoken(request)) once")
                if let rule = request.ruleLabel {
                    Button("Always allow \(rule)") { store.decide(request, .alwaysAllow) }
                        .buttonStyle(AgentsButtonStyle())
                        .truncationMode(.middle)
                        .help("Always allow \(rule)")
                        .accessibilityLabel("Always allow \(rule)")
                }
                Spacer(minLength: 0)
                Button("Deny") { store.decide(request, .deny) }
                    .buttonStyle(AgentsButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Deny \(AgentText.spoken(request))")
            }
        }
    }
}

/// "holds 0:42": how long the notch keeps the request before Claude's own prompt takes over.
private struct AgentHoldCountdown: View {
    let request: PendingPermission

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, AgentStore.permissionHold - context.date.timeIntervalSince(request.receivedAt))
            Text("holds \(Int(left) / 60):\(String(format: "%02d", Int(left) % 60))")
                .font(Theme.Fonts.mono(Theme.FontSize.micro))
                .foregroundStyle(Theme.Colors.textTertiary)
                .fixedSize()
                .accessibilityLabel("Held for \(Int(left)) more seconds")
        }
    }
}

// MARK: Session details

private struct AgentSessionDetails: View {
    let session: AgentSession
    let store: AgentStore
    /// The timeline bar the activity is narrowed to.
    @State private var selection: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: Theme.Motion.noticeTick)) { context in
            let timeline = AgentTimeline.build(session, now: context.date)
            let segment = selection.flatMap(timeline.segment)
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                header(now: context.date)
                if session.status == .asked, let question = session.question {
                    AgentQuestionStrip(question: question, since: session.lastEventAt, now: context.date,
                                       jumpLabel: AgentHosts.jumpLabel(session.host)) { store.jump(to: session) }
                }
                AgentTimelineView(timeline: timeline, selection: $selection)
                AgentTimelineLegend()
                Rectangle().fill(Theme.Colors.divider).frame(height: 1)
                activityHeader(segment)
                if let segment, segment.id.hasPrefix("sub-"),
                   let agent = session.subagents.first(where: { "sub-\($0.id)" == segment.id }) {
                    AgentSubagentDetail(agent: agent, now: context.date)
                    Spacer(minLength: 0)
                } else {
                    AgentToolTail(session: session, items: AgentTimeline.activity(session, in: segment))
                }
            }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous).fill(Theme.Colors.surface))
        .onChange(of: session.id) { selection = nil }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session details")
    }

    private func header(now: Date) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            AgentStatusDot(status: session.status)
            Text(session.name)
                .font(Theme.Fonts.ui(Theme.FontSize.section, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text([session.host?.name, AgentText.age(since: session.startedAt, now: now), session.usage.model].compactMap { $0 }.joined(separator: " · "))
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
            Spacer(minLength: Theme.Spacing.sm)
            Button {
                store.jump(to: session)
            } label: {
                Label(AgentHosts.jumpLabel(session.host), systemImage: "arrow.up.right")
                    .labelStyle(TrailingIconLabelStyle())
            }
            .buttonStyle(AgentsButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.caption,
                                           paddingV: Theme.Spacing.xs, paddingH: Theme.Spacing.md))
            .fixedSize()
            .accessibilityLabel("Jump to \(session.name) in \(session.host?.name ?? "terminal")")
        }
        .lineLimit(1)
    }

    private func activityHeader(_ segment: AgentTimeline.Segment?) -> some View {
        HStack(spacing: Theme.Spacing.sm) {
            Text(segment.map { AgentText.segmentTitle($0) } ?? "ACTIVITY")
                .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
                .tracking(Theme.Size.agentsCaptionTracking)
                .foregroundStyle(Theme.Colors.textTertiary)
                .lineLimit(1)
            Spacer(minLength: Theme.Spacing.sm)
            if segment != nil {
                Button("Show all") { selection = nil }
                    .buttonStyle(.plain)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textSecondary)
            } else {
                Text("Click a bar to narrow it")
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
    }
}

/// "Commit and push this batch?" with the way to answer it.
private struct AgentQuestionStrip: View {
    let question: String
    let since: Date
    let now: Date
    let jumpLabel: String
    let answer: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: "questionmark.bubble.fill")
                .foregroundStyle(Theme.Colors.statusAsked)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(question)
                    .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                    .lineLimit(2)
                Text(AgentText.age(since: since, now: now) == "now" ? "Asked just now" : "Asked \(AgentText.age(since: since, now: now)) ago")
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            Spacer(minLength: Theme.Spacing.sm)
            Button("Answer ↗", action: answer)
                .help(jumpLabel)
                .buttonStyle(AgentsButtonStyle(fill: Theme.Colors.statusAsked, foreground: Theme.Colors.textOnAccent,
                                               font: Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold),
                                               paddingV: Theme.Spacing.xs, paddingH: Theme.Spacing.md))
                .fixedSize()
        }
        .padding(Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.statusAsked.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).strokeBorder(Theme.Colors.statusAsked.opacity(0.3)))
        .accessibilityElement(children: .combine)
    }
}

/// A subagent picked on the timeline: its task, how long it ran, and what it found.
private struct AgentSubagentDetail: View {
    let agent: AgentSubagent
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack(spacing: Theme.Spacing.sm) {
                AgentStatusDot(status: agent.isRunning ? .working : .done)
                Text(agent.type).font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                if let task = agent.task { Text(task).font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary) }
                Spacer(minLength: Theme.Spacing.sm)
                Text(AgentText.elapsed(from: agent.startedAt, to: agent.finishedAt ?? now) + " · \(agent.toolCount) calls")
                    .font(Theme.Fonts.mono(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            .lineLimit(1)
            Text(agent.isRunning ? (agent.lastTool ?? "Starting…") : (agent.result ?? "Finished"))
                .font(agent.isRunning ? Theme.Fonts.mono(Theme.FontSize.caption) : Theme.Fonts.small)
                .foregroundStyle(agent.isRunning ? Theme.Colors.agentsCommandText : Theme.Colors.textSecondary)
                .lineLimit(4)
        }
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.agentsRowBg))
        .accessibilityElement(children: .combine)
    }
}

/// Newest first: tool calls with a colored dot, the tool, what it touched, and how long it took
/// (until the next event); other events as text.
private struct AgentToolTail: View {
    let session: AgentSession
    /// Newest first (all of it, or one timeline bar's stretch).
    let items: [AgentActivity]

    var body: some View {
        if items.isEmpty {
            Text("No activity yet")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Theme.Size.agentsActivityGap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        let took = AgentText.took(item, next: index > 0 ? items[index - 1] : nil,
                                                  stillRunning: index == 0 && session.status == .working)
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                            Text(item.time, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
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
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.time.formatted(date: .omitted, time: .shortened)), \(item.text)\(took.isEmpty ? "" : ", \(took)")")
                    }
                }
                .animation(Theme.Motion.switchAnimation, value: items.first?.id)
            }
        }
    }
}

/// The selected agent's context window as a ring.
private struct AgentContextCard: View {
    let usage: AgentUsage

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            ZStack {
                PomodoroRing(fraction: (usage.contextPercent ?? 0) / 100, diameter: Theme.Size.agentsContextRing,
                             lineWidth: Theme.Size.agentsGaugeHeight + 1, color: Theme.Colors.statusWorking)
                Text(AgentText.percent(usage.contextPercent))
                    .font(Theme.Fonts.mono(Theme.FontSize.micro))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text("Context").font(Theme.Fonts.caption)
                if let tokens = AgentText.tokens(usage) {
                    Text(tokens).font(Theme.Fonts.ui(Theme.FontSize.micro)).foregroundStyle(Theme.Colors.textTertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(Theme.Colors.textSecondary)
        .lineLimit(1)
        .padding(Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous).fill(Theme.Colors.agentsRowBg))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Context")
        .accessibilityValue(usage.contextPercent == nil ? "unknown" : "\(AgentText.percent(usage.contextPercent)) used")
    }
}

/// The selected agent's totals: cost (when the status line reports it), files touched this turn,
/// tool calls and subagents seen.
private struct AgentTotalsCard: View {
    let session: AgentSession

    var body: some View {
        VStack(spacing: Theme.Spacing.sm) {
            if let cost = session.usage.costUSD { row("Cost", AgentText.cost(cost)) }
            row("Files this turn", "\(session.filesTouched.count)")
            row("Tool calls", "\(session.recent.filter { $0.tool != nil }.count)")
            row("Subagents", "\(session.subagents.count)")
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(Theme.Colors.textSecondary)
        .padding(Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous).fill(Theme.Colors.agentsRowBg))
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: Theme.Spacing.xs)
            Text(value).font(Theme.Fonts.mono(Theme.FontSize.caption)).foregroundStyle(Theme.Colors.textPrimary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// The account's 5-hour and weekly limits, at the top of the right rail: they apply to every session.
private struct AgentPlanLimits: View {
    let limits: AgentLimits?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            Text("PLAN LIMITS")
                .font(Theme.Fonts.ui(Theme.FontSize.micro, weight: .semibold))
                .tracking(Theme.Size.agentsCaptionTracking)
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityAddTraits(.isHeader)
            bar("5-hour", value: limits?.fiveHourPercent, detail: AgentText.resets(limits?.fiveHourResetsAt))
            bar("Weekly", value: limits?.sevenDayPercent, detail: AgentText.resets(limits?.sevenDayResetsAt))
            if limits == nil {
                Text("Waiting for a reading")
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(Theme.Colors.textSecondary)
        .lineLimit(1)
        .padding(Theme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous).fill(Theme.Colors.agentsRowBg))
    }

    private func bar(_ title: String, value: Double?, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Text(title)
                Spacer(minLength: Theme.Spacing.xs)
                Text(AgentText.percent(value))
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(value == nil ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
            }
            ProgressLine(fraction: (value ?? 0) / 100, height: Theme.Size.agentsGaugeHeight,
                         fill: (value ?? 0) >= 95 ? Theme.Colors.statusFailed : (value ?? 0) >= 80 ? Theme.Colors.statusNeedsYou : Theme.Colors.textPrimary)
            if let detail {
                Text(detail).font(Theme.Fonts.ui(Theme.FontSize.micro)).foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + " limit")
        .accessibilityValue(value == nil ? "unknown" : "\(AgentText.percent(value)) used" + (detail.map { ", \($0)" } ?? ""))
    }
}

/// "Jump to terminal ↗": title first, icon after.
private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Theme.Spacing.xs) {
            configuration.title
            configuration.icon
        }
    }
}
