import SwiftUI

/// Hover peek: a compact strip under the notch with the current live activity's quick
/// controls, or the time and date when nothing is live. Clicking anywhere that isn't a
/// control opens the full panel.
struct PeekView: View {
    let model: NotchViewModel

    var body: some View {
        VStack(spacing: 0) {
            // Camera housing band.
            Color.clear.frame(height: model.geometry.notchSize.height)

            Group {
                if let peek = model.activity?.peek {
                    peek
                } else {
                    TodayPeek()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Theme.Spacing.xl)
            .padding(.bottom, Theme.Spacing.lg)
        }
        .foregroundStyle(Theme.Colors.textPrimary)
        .contentShape(Rectangle())
        .onTapGesture { model.open() }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open panel") { model.open() }
    }
}

/// Peek fallback: time and date (next calendar event joins in M5).
struct TodayPeek: View {
    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(Theme.Fonts.ui(Theme.FontSize.headline, weight: .semibold))
                        .monospacedDigit()
                    Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                        .font(Theme.Fonts.small)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
                Spacer(minLength: Theme.Spacing.md)
                Label("Click to open", systemImage: "chevron.down")
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
            }
        }
    }
}

/// Pill button for peeks and ears. `prominent` = accent fill (primary action, e.g. Allow).
struct PeekButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
            .foregroundStyle(prominent ? Theme.Colors.textOnAccent : Theme.Colors.textPrimary)
            .padding(.vertical, Theme.Size.tabPaddingV)
            .padding(.horizontal, Theme.Size.tabPaddingH)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(Capsule().fill(prominent ? Theme.Colors.accent : Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Round icon button for transport controls in peeks.
struct PeekIconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.ui(Theme.FontSize.title, weight: .semibold))
            .foregroundStyle(Theme.Colors.textPrimary)
            .frame(width: Theme.Size.iconButton, height: Theme.Size.iconButton)
            .background(Circle().fill(configuration.isPressed ? Theme.Colors.chip : Color.clear))
            .contentShape(Circle())
    }
}
