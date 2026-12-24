import SwiftUI

/// Home row-2 "Claude agents" card (spans 2 columns, Prototype ≈ lines 143–162): session count
/// and plan limits, the oldest pending request with inline Allow / Deny, then sessions; room
/// the rows leave shows the first session's latest activity (`AgentsHomeLayout`).
struct AgentsHomeCard: View {
    let store: AgentStore
    /// Shown in the empty state while the hooks aren't installed.
    let installHint: String

    var body: some View {
        Card {
            if store.sessions.isEmpty && store.pending.isEmpty {
                PlaceholderContent(icon: "terminal", title: "No Claude Code sessions",
                                   detail: store.hooksInstalled ? "Start claude in a terminal" : installHint)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    header
                        .padding(.bottom, Theme.Size.agentsItemGap)
                    if let request = store.pending.first {
                        AgentsHomePendingRow(request: request, store: store)
                            .padding(.bottom, Theme.Spacing.xs)
                    } else if let asked = askedSession {
                        AgentsHomeAskedRow(session: asked, store: store)
                            .padding(.bottom, Theme.Spacing.xs)
                    } else if !store.finishedWhileAway.isEmpty {
                        AgentsHomeAwayRow(store: store)
                            .padding(.bottom, Theme.Spacing.xs)
                    }
                    TimelineView(.everyMinute) { context in
                        let listed = listedSessions
                        VStack(spacing: 0) {
                            // No other session: the spare room goes to the one in the row above.
                            if listed.isEmpty, let session = topRowSession { tail(session) }
                            ForEach(listed) { session in
                                AgentsHomeSessionRow(session: session, now: context.date) {
                                    store.selectedSessionID = session.id
                                    NotchCommands.open(.agents)
                                }
                                if session.id == listed.first?.id { tail(session) }
                            }
                        }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Claude agents")
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.sm) {
            Text("Claude agents")
                .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text(store.sessions.count == 1 ? "1 session" : "\(store.sessions.count) sessions")
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
            Spacer(minLength: Theme.Spacing.sm)
            if let limits = store.limits {
                AgentsHomeLimit(title: "5h", percent: limits.fiveHourPercent)
                AgentsHomeLimit(title: "Week", percent: limits.sevenDayPercent)
            }
        }
        .lineLimit(1)
    }

    /// The most recent turn that ended asking you something (shown when no request is pending).
    private var askedSession: AgentSession? { store.sessions.first { $0.status == .asked } }

    /// The session the row above is about (a request's, or the one that asked), if any.
    private var topRowSession: AgentSession? {
        if let request = store.pending.first { return store.session(request.sessionID) }
        return askedSession
    }

    /// What needs you first (the Agents page's groups, in order), skipping the session in the row above.
    private var otherSessions: [AgentSession] {
        let shown = store.pending.first?.sessionID ?? askedSession?.id
        return AgentSessionGroups.group(store.sessions).flatMap(\.sessions).filter { $0.id != shown }
    }

    private var listedSessions: [AgentSession] {
        let hasTopRow = store.pending.first != nil || askedSession != nil || !store.finishedWhileAway.isEmpty
        return Array(otherSessions.prefix(AgentsHomeLayout.rows(sessions: otherSessions.count, hasTopRow: hasTopRow)))
    }

    /// The session's latest activity, newest first: as many lines as the room the rows leave holds.
    private func tail(_ session: AgentSession) -> some View {
        let items = AgentTimeline.activity(session, in: nil)
        return ViewThatFits(in: .vertical) {
            ForEach(Array((1...AgentsHomeLayout.maxTailLines).reversed()), id: \.self) { count in
                tail(session, items: Array(items.prefix(count)))
            }
            Color.clear.frame(height: 0)
        }
    }

    @ViewBuilder private func tail(_ session: AgentSession, items: [AgentActivity]) -> some View {
        if !items.isEmpty {
            VStack(spacing: Theme.Spacing.xs) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    AgentActivityLine(item: item, took: AgentText.took(item, next: index > 0 ? items[index - 1] : nil,
                                                                      stillRunning: index == 0 && session.status == .working))
                }
            }
            .padding(.vertical, Theme.Spacing.sm)
            .padding(.horizontal, Theme.Spacing.md)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.agentsRowBg))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Latest activity in \(session.name)")
        }
    }
}

/// "5h ▬▬ 38%": a plan limit as a small meter, amber from 80 %, red from 95 %.
private struct AgentsHomeLimit: View {
    let title: String
    let percent: Double?

    var body: some View {
        let value = percent ?? 0
        HStack(spacing: Theme.Spacing.xs) {
            Text(title)
                .foregroundStyle(Theme.Colors.textTertiary)
            ProgressLine(fraction: value / 100, height: Theme.Size.agentsGaugeHeight,
                         fill: value >= 95 ? Theme.Colors.statusFailed : value >= 80 ? Theme.Colors.statusNeedsYou : Theme.Colors.textSecondary)
                .frame(width: Theme.Size.agentsHomeLimitBarWidth)
            Text(AgentText.percent(percent))
                .font(Theme.Fonts.mono(Theme.FontSize.caption))
                .foregroundStyle(value >= 80 ? Theme.Colors.statusNeedsYou : Theme.Colors.textSecondary)
        }
        .font(Theme.Fonts.caption)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title == "5h" ? "5-hour limit" : "Weekly limit")
        .accessibilityValue("\(AgentText.percent(percent)) used")
    }
}

/// "● notch · Commit and push this batch?  [Answer ↗]" — a turn that ended with a question.
private struct AgentsHomeAskedRow: View {
    let session: AgentSession
    let store: AgentStore

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            AgentStatusDot(status: .asked)
            Text("\(Text(session.name).fontWeight(.semibold))\(Text(" · \(session.question ?? "Asked you something")").foregroundStyle(Theme.Colors.textSecondary))")
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Answer ↗") { store.jump(to: session) }
                .buttonStyle(AgentsButtonStyle(fill: Theme.Colors.statusAsked, foreground: Theme.Colors.textOnAccent,
                                               font: Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold),
                                               paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                               paddingH: Theme.Spacing.md, radius: Theme.Radius.control))
                .fixedSize()
                .help(AgentHosts.jumpLabel(session.host))
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.statusAsked.opacity(0.12)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(session.name) asked you something")
    }
}

private struct AgentsHomePendingRow: View {
    let request: PendingPermission
    let store: AgentStore

    var body: some View {
        let name = AgentText.sessionName(for: request, in: store)
        HStack(spacing: Theme.Spacing.md) {
            AgentStatusDot(status: .needsYou)
            Text("\(Text(name).fontWeight(.semibold))\(Text(" · \(AgentText.verb(for: request)) ").foregroundStyle(Theme.Colors.accentTextMuted))\(Text(request.summary).font(Theme.Fonts.mono(Theme.FontSize.caption)))")
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityLabel("\(name) \(AgentText.verb(for: request)) \(request.summary)")
            let prominent = AgentsButtonStyle.prominent(font: Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold),
                                                        paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                                        paddingH: Theme.Spacing.md, radius: Theme.Radius.control)
            if request.quickAction == .answer {
                Button("Answer") { store.answer(request) }
                    .buttonStyle(prominent)
                    .fixedSize()
                    .accessibilityLabel(AgentText.answerTitle(for: request, in: store))
            } else {
                if request.quickAction == .review {
                    // The row shows one line of it: open the request card rather than allow blind.
                    Button("Review") {
                        store.selectedSessionID = request.sessionID
                        NotchCommands.open(.agents)
                    }
                    .buttonStyle(prominent)
                    .fixedSize()
                    .help("There is more to this request than fits here")
                    .accessibilityLabel("Review \(AgentText.spoken(request)) before allowing")
                } else {
                    Button("Allow") { store.decide(request, .allowOnce) }
                        .buttonStyle(prominent)
                        .fixedSize()
                        .accessibilityLabel("Allow \(AgentText.spoken(request)) once")
                }
                Button("Deny") { store.decide(request, .deny) }
                    .buttonStyle(AgentsButtonStyle(fill: Theme.Colors.track, font: Theme.Fonts.small,
                                                   paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                                   paddingH: Theme.Spacing.md, radius: Theme.Radius.control))
                    .fixedSize()
                    .accessibilityLabel("Deny \(AgentText.spoken(request))")
            }
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.accentTintBg))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Permission request")
    }
}

/// "✓ 2 finished while you were away · api, web — Done · 3 files".
private struct AgentsHomeAwayRow: View {
    let store: AgentStore

    var body: some View {
        let tasks = store.finishedWhileAway
        let names = tasks.map(\.sessionName).joined(separator: ", ")
        HStack(spacing: Theme.Spacing.md) {
            AgentStatusDot(status: tasks.contains(where: \.failed) ? .failed : .done)
            Text("\(Text("\(tasks.count) finished while you were away").fontWeight(.semibold))\(Text(" · \(names)").foregroundStyle(Theme.Colors.textTertiary))")
                .font(Theme.Fonts.small)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Show") { NotchCommands.open(.agents) }
                .buttonStyle(AgentsButtonStyle(fill: Theme.Colors.track, font: Theme.Fonts.small,
                                               paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                               paddingH: Theme.Spacing.md, radius: Theme.Radius.control))
                .fixedSize()
            Button { store.dismissFinished() } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain)
                .font(Theme.Fonts.caption.weight(.semibold))
                .foregroundStyle(Theme.Colors.textTertiary)
                .accessibilityLabel("Dismiss")
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row, style: .continuous).fill(Theme.Colors.agentsRowBg))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Finished while you were away")
    }
}

private struct AgentsHomeSessionRow: View {
    let session: AgentSession
    let now: Date
    /// Opens it on the Agents page.
    let open: () -> Void

    var body: some View {
        let running = session.subagents.filter(\.isRunning).count
        Button(action: open) {
            HStack(spacing: Theme.Spacing.md) {
                AgentStatusDot(status: session.status)
                Text(session.name)
                    .fontWeight(.semibold)
                    .frame(width: Theme.Size.agentsHomeNameWidth, alignment: .leading)
                Text(session.statusText)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if running > 0 {
                    Text("↳ \(running)")
                        .font(Theme.Fonts.mono(Theme.FontSize.caption))
                        .foregroundStyle(Theme.Colors.statusWorking)
                        .help(running == 1 ? "1 subagent running" : "\(running) subagents running")
                }
                Text(AgentText.age(since: session.startedAt, now: now))
                    .font(Theme.Fonts.mono(Theme.FontSize.caption))
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
            .font(Theme.Fonts.small)
            .lineLimit(1)
            .padding(.vertical, Theme.Size.agentsHomeRowPaddingV)
            .padding(.horizontal, Theme.Spacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(ToolsPlainButtonStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityHint("Opens it on the Agents page")
        .accessibilityLabel("\(session.name), \(session.status.spokenName), \(session.statusText)")
        .accessibilityValue("started \(AgentText.spokenAge(since: session.startedAt, now: now)) ago")
    }
}
