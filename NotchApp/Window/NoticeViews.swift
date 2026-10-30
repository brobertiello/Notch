import SwiftUI

/// A one-off notice in the closed notch — a meeting about to start, the charger, AirPods, a
/// system alert: icon and title in the left ear, a short value in the right, and a peek with
/// a detail line and actions. Swiping left or right over it dismisses it.
struct Notice {
    struct Action {
        var label: String
        var prominent = false
        var perform: @MainActor () -> Void
    }

    var icon: String
    var tint: Color
    var title: String
    /// The right ear; given the time so a countdown can tick (see `ticks`).
    var value: @MainActor (Date) -> String
    /// The peek's second line.
    var detail: @MainActor (Date) -> String
    var actions: [Action] = []
    /// Redraw the value and detail every few seconds (countdowns); otherwise they're drawn once.
    var ticks = false
    /// 0…1 drawn as a small bar under the peek's title (battery charge), or nil.
    var level: Double?
}

extension LiveActivity {
    static func notice(_ notice: Notice, id: String, kind: Kind, moduleID: ModuleID, expiresAt: Date? = nil,
                       width: CGFloat = Theme.Size.closedWidthNotice, onDismiss: @escaping @MainActor () -> Void) -> LiveActivity {
        LiveActivity(
            id: id, kind: kind, moduleID: moduleID, expiresAt: expiresAt, width: width,
            leftEar: AnyView(NoticeEarLeft(notice: notice)),
            rightEar: AnyView(NoticeClock(ticks: notice.ticks) { date in NoticeEarRight(text: notice.value(date), tint: notice.tint) }),
            peek: AnyView(NoticePeek(notice: notice, onDismiss: onDismiss)),
            onSwipe: { _ in
                onDismiss()
                return true
            }
        )
    }
}

/// Redraws its content every `Theme.Motion.noticeTick` while `ticks` is on.
struct NoticeClock<Content: View>: View {
    let ticks: Bool
    @ViewBuilder let content: (Date) -> Content

    var body: some View {
        if ticks {
            TimelineView(.periodic(from: .now, by: Theme.Motion.noticeTick)) { context in content(context.date) }
        } else {
            content(.now)
        }
    }
}

struct NoticeEarLeft: View {
    let notice: Notice

    var body: some View {
        HStack(spacing: Theme.Size.agentsItemGap) {
            Image(systemName: notice.icon)
                .fontWeight(.semibold)
                .foregroundStyle(notice.tint)
                .accessibilityHidden(true)
            Text(notice.title)
                .fontWeight(.semibold)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .font(Theme.Fonts.small)
        .foregroundStyle(Theme.Colors.textPrimary)
    }
}

struct NoticeEarRight: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
    }
}

struct NoticePeek: View {
    let notice: Notice
    let onDismiss: @MainActor () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Image(systemName: notice.icon)
                .font(Theme.Fonts.headline)
                .foregroundStyle(notice.tint)
                .frame(width: Theme.Size.noticePeekIcon)
                .accessibilityHidden(true)
            NoticeClock(ticks: notice.ticks) { date in
                VStack(alignment: .leading, spacing: Theme.Size.tabGap) {
                    Text(notice.title)
                        .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                    Text(notice.detail(date))
                        .font(Theme.Fonts.small)
                        .foregroundStyle(Theme.Colors.textSecondary)
                    if let level = notice.level {
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.Colors.track)
                                Capsule().fill(notice.tint).frame(width: proxy.size.width * min(max(level, 0), 1))
                            }
                        }
                        .frame(width: Theme.Size.noticeLevelWidth, height: Theme.Size.noticeLevelHeight)
                    }
                }
                .lineLimit(1)
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 0)
            ForEach(Array(notice.actions.enumerated()), id: \.offset) { _, action in
                Button(action.label) { action.perform() }
                    .buttonStyle(PeekButtonStyle(prominent: action.prominent))
                    .fixedSize()
            }
            Button { onDismiss() } label: { Image(systemName: "xmark") }
                .buttonStyle(PeekIconButtonStyle())
                .accessibilityLabel("Dismiss")
        }
    }
}
