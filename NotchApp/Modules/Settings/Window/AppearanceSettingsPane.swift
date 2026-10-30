import SwiftUI

/// Settings › Appearance: the accent color (with a preview in the notch's own colors), trackpad
/// swipes and haptics, keyboard hints.
struct AppearanceSettingsPane: View {
    @Bindable var settings: SettingsStore

    var body: some View {
        Form {
            Section {
                LabeledContent("Accent color") {
                    HStack(spacing: 10) {
                        ForEach(AccentChoice.allCases, id: \.self) { choice in
                            Button { settings.accent = choice } label: {
                                Circle()
                                    .fill(Color(hex: choice.hex))
                                    .frame(width: 20, height: 20)
                                    .padding(3)
                                    .overlay(Circle().strokeBorder(settings.accent == choice ? Color(hex: choice.hex) : .clear, lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .help(choice.label)
                            .accessibilityLabel(choice.label)
                            .accessibilityAddTraits(settings.accent == choice ? .isSelected : [])
                        }
                    }
                }
                AccentPreview()
                    .id(settings.accent)
            } footer: {
                Text("Tabs, focus rings, the needs-you dot, Allow buttons and toasts follow it.")
            }

            Section {
                Toggle("Two-finger swipes over the notch", isOn: $settings.trackpadSwipes)
                Toggle("Haptic feedback", isOn: $settings.hapticFeedback)
                Toggle("Show keyboard hints", isOn: $settings.showsKeyboardHints)
            } header: {
                Text("Trackpad and keyboard")
            } footer: {
                Text("Swipe down to open, up to close, left or right over music for the previous or next track (±10 s for the Web page). Keyboard hints appear under lists and the Shelf.")
            }
        }
        .formStyle(.grouped)
    }
}

/// The accent on the notch's black: a tab's needs-you dot, an Allow button, a focus ring.
private struct AccentPreview: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            HStack(spacing: Theme.Spacing.sm) {
                Text("Agents")
                Circle().fill(Theme.Colors.statusNeedsYou).frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
            }
            .font(Theme.Fonts.ui(Theme.FontSize.tab, weight: .semibold))
            .foregroundStyle(Theme.Colors.textEmphasis)
            .padding(.vertical, Theme.Size.tabPaddingV)
            .padding(.horizontal, Theme.Size.tabPaddingH)
            .background(Capsule().fill(Theme.Colors.chip))
            Text("Allow once")
                .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                .foregroundStyle(Theme.Colors.textOnAccent)
                .padding(.vertical, Theme.Spacing.sm)
                .padding(.horizontal, Theme.Spacing.lg)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.accent))
            Text("Focused")
                .font(Theme.Fonts.small)
                .foregroundStyle(Theme.Colors.textPrimary)
                .padding(.vertical, Theme.Spacing.sm)
                .padding(.horizontal, Theme.Spacing.lg)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.surfaceRaised))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control + 3).strokeBorder(Theme.Colors.accent, lineWidth: 2).padding(-3))
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.row).fill(Theme.Colors.notch))
        .accessibilityHidden(true)
    }
}
