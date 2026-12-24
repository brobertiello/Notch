import SwiftUI

// Closed-notch ears and hover peeks for the two agent live activities (SPEC §1.1,
// Ears.dc.html / Prototype ≈ lines 45–60).

/// Needs-permission left ear: pulsing amber dot + session name.
struct AgentPermissionEarLeft: View {
    let request: PendingPermission
    let sessionName: String

    var body: some View {
        HStack(spacing: Theme.Size.agentsItemGap) {
            AgentPulsingDot()
            Text(sessionName)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(Theme.Fonts.small)
        .foregroundStyle(Theme.Colors.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(sessionName) \(request.isQuestion ? "has a question" : "needs permission")")
    }
}

/// Needs-permission right ear: short action ("npm test?") + Allow, which answers without
/// opening the panel. When the short action hides part of the request (`needsReview`), the
/// button is Review instead and opens the request card, where all of it shows.
struct AgentPermissionEarRight: View {
    let request: PendingPermission
    let store: AgentStore

    var body: some View {
        HStack(spacing: Theme.Size.agentsItemGap) {
            Text(AgentText.shortAction(for: request))
                .foregroundStyle(Theme.Colors.accentTextMuted)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityLabel("Wants \(AgentText.spoken(request))")
            switch request.quickAction {
            case .answer:
                Button("Answer") { store.answer(request) }
                    .buttonStyle(AgentEarButtonStyle())
                    .fixedSize()
                    .accessibilityLabel(AgentText.answerTitle(for: request, in: store))
            case .review:
                Button("Review") { NotchCommands.open(.agents) }
                    .buttonStyle(AgentEarButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Review \(AgentText.spoken(request)) before allowing")
            case .allow:
                Button("Allow") { store.decide(request, .allowOnce) }
                    .buttonStyle(AgentEarButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Allow \(AgentText.spoken(request)) once")
            }
        }
        .font(Theme.Fonts.small)
    }
}

/// Needs-permission peek: dot + name + host, tool and command in mono, Deny / Always / Allow
/// (Deny / Review when the one line hides part of the request).
struct AgentPermissionPeek: View {
    let request: PendingPermission
    let store: AgentStore
    let sessionName: String

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                HStack(spacing: Theme.Spacing.sm) {
                    AgentPulsingDot()
                    Text(sessionName).fontWeight(.semibold)
                    if let host = AgentText.hostName(for: request, in: store) {
                        Text("· \(host)").foregroundStyle(Theme.Colors.textTertiary)
                    }
                }
                .font(Theme.Fonts.small)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(peekTitle)
                Text(request.isQuestion ? request.summary : "\(request.toolName)  \(request.summary)")
                    .font(Theme.Fonts.mono(Theme.FontSize.small))
                    .foregroundStyle(Theme.Colors.accentTextMuted)
                    .truncationMode(.middle)
                    .accessibilityLabel(AgentText.spoken(request))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if request.isQuestion {
                Button(AgentText.answerTitle(for: request, in: store)) { store.answer(request) }
                    .buttonStyle(PeekButtonStyle(prominent: true))
                    .fixedSize()
            } else {
                Button("Deny") { store.decide(request, .deny) }
                    .buttonStyle(PeekButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Deny \(AgentText.spoken(request))")
                if request.quickAction == .review {
                    Button("Review") { NotchCommands.open(.agents) }
                        .buttonStyle(PeekButtonStyle(prominent: true))
                        .fixedSize()
                        .help("There is more to this request than fits here")
                        .accessibilityLabel("Review \(AgentText.spoken(request)) before allowing")
                } else {
                    if !request.ruleLabels.isEmpty {
                        Button("Always") { store.decide(request, .alwaysAllow) }
                            .buttonStyle(PeekButtonStyle())
                            .fixedSize()
                            .help(AgentText.alwaysAllowHelp(request))
                            .accessibilityLabel(AgentText.alwaysAllowHelp(request))
                    }
                    Button("Allow") { store.decide(request, .allowOnce) }
                        .buttonStyle(PeekButtonStyle(prominent: true))
                        .fixedSize()
                        .accessibilityLabel("Allow \(AgentText.spoken(request)) once")
                }
            }
        }
    }

    private var peekTitle: String {
        guard let host = AgentText.hostName(for: request, in: store) else { return "\(sessionName) needs permission" }
        return "\(sessionName) in \(host) needs permission"
    }
}

/// Finished left ear: green check + session name.
struct AgentDoneEarLeft: View {
    let sessionName: String
    /// The turn ended with a question for you.
    var asked = false

    var body: some View {
        HStack(spacing: Theme.Size.agentsItemGap) {
            Image(systemName: asked ? "questionmark.bubble.fill" : "checkmark")
                .fontWeight(asked ? .semibold : .heavy)
                .foregroundStyle(asked ? Theme.Colors.statusAsked : Theme.Colors.statusDone)
                .frame(width: Theme.Size.agentsEarCheck, height: Theme.Size.agentsEarCheck)
                .accessibilityHidden(true)
            Text(sessionName)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(Theme.Fonts.small)
        .foregroundStyle(Theme.Colors.textPrimary)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(asked ? "\(sessionName) asked you something" : "\(sessionName) finished")
    }
}

/// Finished right ear: "Done · 6 files".
struct AgentDoneEarRight: View {
    let summary: String

    var body: some View {
        Text(summary)
            .font(Theme.Fonts.small)
            .foregroundStyle(Theme.Colors.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

/// Finished peek: check, "<name> finished", status line, Jump to terminal.
struct AgentDonePeek: View {
    let session: AgentSession
    let store: AgentStore

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: session.status == .asked ? "questionmark.bubble.fill" : "checkmark.circle.fill")
                .font(Theme.Fonts.headline)
                .foregroundStyle(session.status == .asked ? Theme.Colors.statusAsked : Theme.Colors.statusDone)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Size.tabGap) {
                Text(session.status == .asked ? "\(session.name) asked you" : "\(session.name) finished")
                    .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                Text(session.question ?? session.statusText)
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.textSecondary)
            }
            .lineLimit(1)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Button(AgentHosts.jumpLabel(session.host)) { store.jump(to: session) }
                .buttonStyle(PeekButtonStyle())
                .fixedSize()
                .accessibilityLabel("Jump to \(session.name) in \(session.host?.name ?? "terminal")")
        }
    }
}
