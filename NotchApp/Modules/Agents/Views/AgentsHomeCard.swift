import SwiftUI

/// Home row-2 "Claude agents" card (spans 2 columns, Prototype ≈ lines 143–162): session count
/// and 5-hour limit, the oldest pending request with inline Allow / Deny, then recent sessions.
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
                    } else if !store.finishedWhileAway.isEmpty {
                        AgentsHomeAwayRow(store: store)
                            .padding(.bottom, Theme.Spacing.xs)
                    }
                    TimelineView(.everyMinute) { context in
                        VStack(spacing: 0) {
                            ForEach(listedSessions) { session in
                                AgentsHomeSessionRow(session: session, now: context.date)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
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
            Spacer(minLength: Theme.Spacing.sm)
            Text(summary)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textTertiary)
        }
        .lineLimit(1)
    }

    /// "3 sessions · 5h 38% · week 17%" (limits omitted while unknown).
    private var summary: String {
        let count = store.sessions.count
        var parts = [count == 1 ? "1 session" : "\(count) sessions"]
        if let fiveHour = store.limits?.fiveHourPercent { parts.append("5h \(AgentText.percent(fiveHour))") }
        if let sevenDay = store.limits?.sevenDayPercent { parts.append("week \(AgentText.percent(sevenDay))") }
        return parts.joined(separator: " · ")
    }

    /// Three most recent sessions; with a request pending, two besides the one asking (as in the
    /// prototype), so the card keeps its 200 pt height.
    private var listedSessions: [AgentSession] {
        guard let request = store.pending.first else {
            return Array(store.sessions.prefix(store.finishedWhileAway.isEmpty ? 3 : 2))
        }
        return Array(store.sessions.filter { $0.id != request.sessionID }.prefix(2))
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
            if request.isQuestion {
                Button("Answer") { store.answer(request) }
                    .buttonStyle(AgentsButtonStyle.prominent(font: Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold),
                                                             paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                                             paddingH: Theme.Spacing.md, radius: Theme.Radius.control))
                    .fixedSize()
                    .accessibilityLabel(AgentText.answerTitle(for: request, in: store))
            } else {
                Button("Allow") { store.decide(request, .allowOnce) }
                    .buttonStyle(AgentsButtonStyle.prominent(font: Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold),
                                                             paddingV: Theme.Size.agentsHomeButtonPaddingV,
                                                             paddingH: Theme.Spacing.md, radius: Theme.Radius.control))
                    .fixedSize()
                    .accessibilityLabel("Allow \(AgentText.spoken(request)) once")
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

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            AgentStatusDot(status: session.status)
            Text(session.name)
                .fontWeight(.semibold)
                .frame(width: Theme.Size.agentsHomeNameWidth, alignment: .leading)
            Text(session.statusText)
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(AgentText.age(since: session.startedAt, now: now))
                .font(Theme.Fonts.mono(Theme.FontSize.caption))
                .foregroundStyle(Theme.Colors.textTertiary)
        }
        .font(Theme.Fonts.small)
        .lineLimit(1)
        .padding(.vertical, Theme.Size.agentsHomeRowPaddingV)
        .padding(.horizontal, Theme.Spacing.md)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(session.name), \(session.status.spokenName), \(session.statusText)")
        .accessibilityValue("started \(AgentText.spokenAge(since: session.startedAt, now: now)) ago")
    }
}
