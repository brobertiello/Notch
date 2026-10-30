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
                HStack(alignment: .top, spacing: Theme.Spacing.lg) {
                    AgentSessionList(store: store, selectedID: selectedSession?.id)
                        .frame(width: Theme.Size.agentsSessionListWidth)
                        .frame(maxHeight: .infinity, alignment: .top)
                    VStack(spacing: Theme.Spacing.md) {
                        if !store.finishedWhileAway.isEmpty {
                            AgentAwayBanner(store: store)
                        }
                        if let request = selectedRequest {
                            AgentPermissionCard(request: request, store: store) { requestID = $0 }
                        } else if store.finishedWhileAway.isEmpty {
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

// MARK: Away banner

/// "2 finished while you were away · api in 4m: “All 42 tests pass.” · docs in 1m".
private struct AgentAwayBanner: View {
    let store: AgentStore

    var body: some View {
        let tasks = store.finishedWhileAway
        HStack(spacing: Theme.Spacing.md) {
            AgentStatusDot(status: tasks.contains(where: \.failed) ? .failed : .done)
            (Text("\(tasks.count) finished while you were away").fontWeight(.semibold)
                + Text(" · " + tasks.map(AgentText.awaySummary).joined(separator: " · ")).foregroundColor(Theme.Colors.textTertiary))
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(tasks.map { "\($0.sessionName): \($0.summary)" + ($0.message.map { " — \($0)" } ?? "") }.joined(separator: "\n"))
            Button("Got it") { store.dismissFinished() }
                .buttonStyle(AgentsButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.caption,
                                               paddingV: Theme.Spacing.xs, paddingH: Theme.Spacing.md))
                .fixedSize()
        }
        .padding(.vertical, Theme.Spacing.sm)
        .padding(.leading, Theme.Spacing.lg)
        .padding(.trailing, Theme.Spacing.sm)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.agentsRowBg))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Finished while you were away")
    }
}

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
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous).fill(Theme.Colors.surface))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Session details

private struct AgentSessionDetails: View {
    let session: AgentSession
    let store: AgentStore

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Size.agentsDetailsGap) {
            VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                HStack(spacing: Theme.Spacing.sm) {
                    Text("\(session.name) · live")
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
                    .buttonStyle(AgentsButtonStyle(foreground: Theme.Colors.textSecondary, font: Theme.Fonts.caption,
                                                   paddingV: Theme.Spacing.xs, paddingH: Theme.Spacing.md))
                    .fixedSize()
                    .accessibilityLabel("Jump to \(session.name) in \(session.host?.name ?? "terminal")")
                }
                AgentToolTail(session: session)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            AgentGauges(usage: session.usage, limits: store.limits)
                .frame(width: Theme.Size.agentsGaugesWidth)
                .padding(.leading, Theme.Size.agentsDetailsGap)
                .overlay(alignment: .leading) { Rectangle().fill(Theme.Colors.divider).frame(width: 1) }
        }
        .padding(Theme.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Theme.Size.agentsSectionRadius, style: .continuous).fill(Theme.Colors.surface))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Session details")
    }
}

/// Newest first: tool calls with a colored dot, the tool, what it touched, and how long it took
/// (until the next event); other events as text.
private struct AgentToolTail: View {
    let session: AgentSession

    var body: some View {
        let items = session.recent.sorted { $0.time > $1.time }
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
                                    .frame(width: Theme.Size.agentsToolNameWidth, alignment: .leading)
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

/// Context as a ring, then the 5-hour and weekly limits as bars, and the cost when known.
private struct AgentGauges: View {
    let usage: AgentUsage
    let limits: AgentLimits?

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.md) {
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
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Context")
            .accessibilityValue(usage.contextPercent == nil ? "unknown" : "\(AgentText.percent(usage.contextPercent)) used")
            bar("5-hour", value: limits?.fiveHourPercent, detail: AgentText.resets(limits?.fiveHourResetsAt))
            bar("Weekly", value: limits?.sevenDayPercent, detail: AgentText.resets(limits?.sevenDayResetsAt))
            if let cost = usage.costUSD {
                HStack {
                    Text("Session cost")
                    Spacer(minLength: Theme.Spacing.xs)
                    Text(AgentText.cost(cost)).font(Theme.Fonts.mono(Theme.FontSize.caption)).foregroundStyle(Theme.Colors.textPrimary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(Theme.Colors.textSecondary)
        .lineLimit(1)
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
            ProgressLine(fraction: (value ?? 0) / 100, height: Theme.Size.agentsGaugeHeight, fill: Theme.Colors.textPrimary)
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
