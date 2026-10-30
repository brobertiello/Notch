import SwiftUI

/// Agents page (SPEC §2.2, Rail.dc.html / Prototype `isAgents`): session list on the left;
/// the oldest pending permission request, then the selected session's recent activity and
/// usage gauges on the right.
struct AgentsPage: View {
    let store: AgentStore
    /// Shown instead of the empty state's detail while the hooks aren't installed.
    let installHint: String
    /// Which queued request is shown (they're answered in any order).
    @State private var requestIndex = 0

    var body: some View {
        Group {
            if store.sessions.isEmpty && store.pending.isEmpty {
                PlaceholderContent(icon: "terminal",
                                   title: "No Claude Code sessions yet",
                                   detail: store.hooksInstalled ? "Start claude in a terminal — sessions show up here" : installHint)
            } else {
                HStack(alignment: .top, spacing: Theme.Spacing.lg) {
                    AgentSessionList(store: store, selectedID: selectedSession?.id)
                        .frame(width: Theme.Size.agentsSessionListWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                    VStack(spacing: Theme.Spacing.md) {
                        if !store.pending.isEmpty {
                            let index = min(requestIndex, store.pending.count - 1)
                            AgentPermissionCard(request: store.pending[index], store: store, index: index) { step in
                                requestIndex = (index + step + store.pending.count) % store.pending.count
                            }
                        } else if !store.finishedWhileAway.isEmpty {
                            AgentAwaySummaryCard(store: store)
                        } else {
                            AgentNoRequestsCard(lastDecision: store.lastDecision)
                        }
                        if let session = selectedSession {
                            AgentSessionDetails(session: session, store: store)
                        } else {
                            Spacer(minLength: 0)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
        // The panel gives every page `Theme.Size.pageHeight`.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .foregroundStyle(Theme.Colors.textPrimary)
        .onAppear { store.pageAppeared() }
        .onDisappear { store.pageDisappeared() }
    }

    /// The chosen session, else the one the pending request belongs to, else the most recent.
    private var selectedSession: AgentSession? {
        if let id = store.selectedSessionID, let session = store.sessions.first(where: { $0.id == id }) {
            return session
        }
        if let request = store.pending.first, let session = store.sessions.first(where: { $0.id == request.sessionID }) {
            return session
        }
        return store.sessions.first
    }
}

// MARK: Session list

private struct AgentSessionList: View {
    let store: AgentStore
    let selectedID: String?

    var body: some View {
        TimelineView(.everyMinute) { context in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: Theme.Spacing.sm) {
                    ForEach(store.sessions) { session in
                        AgentSessionRow(session: session, isSelected: session.id == selectedID, now: context.date) {
                            store.selectedSessionID = session.id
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
                }
                Text(session.statusText)
                    .font(Theme.Fonts.small)
                    .foregroundStyle(statusForeground)
                    .padding(.top, Theme.Spacing.xs)
                Text(whereAndAge)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .padding(.top, Theme.Size.tabGap)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Theme.Spacing.lg)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous).fill(background))
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.innerCard, style: .continuous)
                        .strokeBorder(session.status == .needsYou ? Theme.Colors.agentsRowNeedsYouBorder
                                                                  : Theme.Colors.agentsSelectedBorder)
                }
            }
        }
        .buttonStyle(ToolsPlainButtonStyle())
        .accessibilityLabel("\(session.name), \(session.status.spokenName), \(session.statusText)")
        .accessibilityValue(spokenWhereAndAge)
        .accessibilityHint("Shows this session's activity")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var background: Color {
        switch session.status {
        case .needsYou: Theme.Colors.accentTintBg
        case .idle: Theme.Colors.agentsRowIdleBg
        default: Theme.Colors.agentsRowBg
        }
    }

    private var statusForeground: Color {
        switch session.status {
        case .needsYou: Theme.Colors.accentTextMuted
        case .idle: Theme.Colors.textTertiary
        default: Theme.Colors.textSecondary
        }
    }

    /// "Terminal · 18m".
    private var whereAndAge: String {
        let age = AgentText.age(since: session.startedAt, now: now)
        guard let host = session.host?.name else { return age }
        return "\(host) · \(age)"
    }

    private var spokenWhereAndAge: String {
        let age = "started \(AgentText.spokenAge(since: session.startedAt, now: now)) ago"
        guard let host = session.host?.name else { return age }
        return "in \(host), \(age)"
    }
}

// MARK: Permission request

private struct AgentPermissionCard: View {
    let request: PendingPermission
    let store: AgentStore
    /// Position in the queue, and a step to the previous (-1) or next (+1) request.
    let index: Int
    let step: (Int) -> Void

    var body: some View {
        let name = AgentText.sessionName(for: request, in: store)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.Spacing.sm) {
                Text("PERMISSION REQUEST · \(name)")
                    .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
                    .tracking(Theme.Size.agentsCaptionTracking)
                    .foregroundStyle(Theme.Colors.accent)
                    .accessibilityLabel("Permission request from \(name)")
                Spacer(minLength: Theme.Spacing.sm)
                if store.pending.count > 1 {
                    HStack(spacing: Theme.Spacing.xs) {
                        Button { step(-1) } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Previous request")
                        Text("\(index + 1) of \(store.pending.count)")
                            .monospacedDigit()
                            .accessibilityLabel("\(index + 1) of \(store.pending.count) pending requests")
                        Button { step(1) } label: { Image(systemName: "chevron.right") }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Next request")
                    }
                    .font(Theme.Fonts.caption.weight(.semibold))
                    .foregroundStyle(Theme.Colors.textTertiary)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
                Text(AgentText.title(for: request))
                    .font(Theme.Fonts.ui(Theme.FontSize.title, weight: .semibold))
                Spacer(minLength: Theme.Spacing.sm)
                Text(request.toolName)
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .accessibilityLabel("Tool \(request.toolName)")
            }
            .padding(.top, Theme.Spacing.sm)
            if !request.summary.isEmpty {
                Text(request.summary)
                    .font(Theme.Fonts.mono(Theme.FontSize.small))
                    .foregroundStyle(Theme.Colors.agentsCommandText)
                    .lineLimit(3)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, Theme.Spacing.md)
                    .padding(.horizontal, Theme.Spacing.lg)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous)
                        .fill(Theme.Colors.agentsCommandBg))
                    .padding(.top, Theme.Spacing.md)
            }
            Text(AgentText.shortPath(request.cwd))
                .font(Theme.Fonts.mono(Theme.FontSize.caption))
                .foregroundStyle(Theme.Colors.textTertiary)
                .lineLimit(1)
                .truncationMode(.head)
                .padding(.top, Theme.Spacing.sm)
                .accessibilityLabel("In \(AgentText.shortPath(request.cwd))")
            buttons
                .padding(.top, Theme.Size.agentsButtonsGap)
        }
        .lineLimit(1)
        .padding(Theme.Size.agentsCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous)
            .fill(Theme.Colors.surface))
        .overlay(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous)
            .strokeBorder(Theme.Colors.accentTintBorder))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(request.isQuestion ? "Question from Claude" : "Permission request")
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
            permissionButtons
        }
    }

    private var permissionButtons: some View {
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

/// Turns that ended while the Agents page wasn't showing: session, outcome, how long it took
/// and the start of Claude's final reply.
private struct AgentAwaySummaryCard: View {
    let store: AgentStore
    /// Rows that fit above the session details.
    private static let shown = 3

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            HStack(spacing: Theme.Spacing.sm) {
                Text("WHILE YOU WERE AWAY · \(store.finishedWhileAway.count) FINISHED")
                    .font(Theme.Fonts.ui(Theme.FontSize.caption, weight: .semibold))
                    .tracking(Theme.Size.agentsCaptionTracking)
                    .foregroundStyle(Theme.Colors.statusDone)
                Spacer(minLength: Theme.Spacing.sm)
                Button("Got it") { store.dismissFinished() }
                    .buttonStyle(AgentsButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.small,
                                                   paddingV: Theme.Spacing.xs, paddingH: Theme.Spacing.md))
                    .fixedSize()
            }
            ForEach(store.finishedWhileAway.prefix(Self.shown)) { task in
                Button { store.selectedSessionID = task.sessionID } label: { row(task) }
                    .buttonStyle(ToolsPlainButtonStyle())
            }
            if store.finishedWhileAway.count > Self.shown {
                Text("+\(store.finishedWhileAway.count - Self.shown) more")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .padding(Theme.Size.agentsCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous)
            .fill(Theme.Colors.surface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Finished while you were away")
    }

    private func row(_ task: FinishedTask) -> some View {
        VStack(alignment: .leading, spacing: Theme.Size.tabGap) {
            HStack(spacing: Theme.Spacing.sm) {
                AgentStatusDot(status: task.failed ? .failed : .done)
                Text(task.sessionName).font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                Text(task.summary).font(Theme.Fonts.small).foregroundStyle(Theme.Colors.textSecondary)
                Spacer(minLength: Theme.Spacing.sm)
                Text(AgentText.finishedDetail(task))
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            if let message = task.message {
                Text(message)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(2)
                    .padding(.leading, Theme.Size.agentsAwayIndent)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct AgentNoRequestsCard: View {
    let lastDecision: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.lg) {
            Image(systemName: "checkmark")
                .font(Theme.Fonts.ui(Theme.FontSize.headline, weight: .semibold))
                .foregroundStyle(Theme.Colors.statusDone)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Size.tabGap) {
                Text("No pending requests")
                    .font(Theme.Fonts.ui(Theme.FontSize.section, weight: .semibold))
                Text(lastDecision ?? "All sessions are running on their own")
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(Theme.Size.agentsCardPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous)
            .fill(Theme.Colors.surface))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Session details

private struct AgentSessionDetails: View {
    let session: AgentSession
    let store: AgentStore

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Size.agentsDetailsGap) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("\(session.name) · live activity")
                        .font(Theme.Fonts.small)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Theme.Spacing.sm)
                    Button {
                        store.jump(to: session)
                    } label: {
                        Label("Jump to terminal", systemImage: "arrow.up.right")
                            .labelStyle(TrailingIconLabelStyle())
                    }
                    .buttonStyle(AgentsButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.small,
                                                   paddingV: Theme.Spacing.sm, paddingH: Theme.Spacing.lg))
                    .fixedSize()
                    .accessibilityLabel("Jump to \(session.name) in \(session.host?.name ?? "terminal")")
                }
                activity
                    .padding(.top, Theme.Spacing.sm)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            AgentGauges(usage: session.usage, limits: store.limits)
                .frame(width: Theme.Size.agentsGaugesWidth)
        }
        .padding(Theme.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous)
            .fill(Theme.Colors.surface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session details")
    }

    @ViewBuilder private var activity: some View {
        let items = session.recent.sorted { $0.time > $1.time }
        if items.isEmpty {
            Text("No activity yet")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textTertiary)
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Theme.Size.agentsActivityGap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Size.agentsItemGap) {
                            Text(item.time, format: .dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                                .font(Theme.Fonts.mono(Theme.FontSize.small))
                                .foregroundStyle(Theme.Colors.textTertiary)
                                .frame(width: Theme.Size.agentsActivityTimeWidth, alignment: .leading)
                            if let tool = item.tool {
                                // A tool call: what ran, newest highlighted while the session works.
                                Image(systemName: AgentText.toolSymbol(tool))
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(offset == 0 && session.status == .working ? Theme.Colors.statusWorking
                                                                                               : Theme.Colors.textTertiary)
                                    .frame(width: Theme.Size.agentsToolIconWidth)
                                    .accessibilityHidden(true)
                                Text(tool)
                                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                                    .foregroundStyle(Theme.Colors.textSecondary)
                                    .fixedSize()
                                Text(item.detail ?? "")
                                    .font(Theme.Fonts.mono(Theme.FontSize.small))
                                    .foregroundStyle(Theme.Colors.agentsCommandText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            } else {
                                Text(item.text)
                                    .font(Theme.Fonts.small)
                                    .foregroundStyle(Theme.Colors.textSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(item.time.formatted(date: .omitted, time: .shortened)), \(item.text)")
                    }
                }
                .animation(Theme.Motion.switchAnimation, value: items.first?.id)
            }
        }
    }
}

/// Context, 5-hour and weekly limits (bars, "—" when unknown) and the session cost when known.
/// The limits are the account's, so every session shows the same ones.
private struct AgentGauges: View {
    let usage: AgentUsage
    let limits: AgentLimits?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
            gauge("Context", value: usage.contextPercent, detail: AgentText.tokens(usage), fill: Theme.Colors.statusWorking)
            gauge("5-hour limit", value: limits?.fiveHourPercent, detail: AgentText.resets(limits?.fiveHourResetsAt),
                  fill: Theme.Colors.textPrimary)
            gauge("Weekly limit", value: limits?.sevenDayPercent, detail: AgentText.resets(limits?.sevenDayResetsAt),
                  fill: Theme.Colors.textPrimary)
            if let cost = usage.costUSD {
                HStack {
                    Text("Session cost")
                    Spacer(minLength: Theme.Spacing.xs)
                    Text(AgentText.cost(cost))
                        .font(Theme.Fonts.mono(Theme.FontSize.caption))
                        .foregroundStyle(Theme.Colors.textPrimary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Session cost")
                .accessibilityValue(AgentText.cost(cost))
            }
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(Theme.Colors.textSecondary)
        .lineLimit(1)
    }

    private func gauge(_ title: String, value: Double?, detail: String?, fill: Color) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            HStack {
                Text(title)
                Spacer(minLength: Theme.Spacing.xs)
                Text(AgentText.percent(value))
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(value == nil ? Theme.Colors.textTertiary : Theme.Colors.textPrimary)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.Colors.track)
                    if let value {
                        Capsule().fill(fill).frame(width: proxy.size.width * min(max(value / 100, 0), 1))
                    }
                }
            }
            .frame(height: Theme.Size.agentsGaugeHeight)
            if let detail {
                Text(detail)
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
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
