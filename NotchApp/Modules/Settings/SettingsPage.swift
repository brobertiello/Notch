import SwiftUI

/// In-panel Settings (SPEC §2.2): module switches | behavior switches + read-only priority list.
struct SettingsPage: View {
    let registry: ModuleRegistry
    @Bindable var settings: SettingsStore

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.lg) {
            Card {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(title: "Modules", detail: "turning one off removes its tab and Home card")
                    ForEach(registry.modules.filter { !$0.id.isFixedPage }, id: \.id) { module in
                        SettingRow(title: module.title, detail: module.summary, sideLabel: module.tabSide.label,
                                   isOn: Binding(get: { registry.isEnabled(module.id) },
                                                 set: { registry.setEnabled(module.id, $0) }))
                    }
                    // Not in the prototype; kept here so the right column fits the page height.
                    if let agents = registry.module(.agents) as? AgentsModule, registry.isEnabled(.agents) {
                        AgentHooksSettings(module: agents)
                    }
                    Spacer(minLength: Theme.Spacing.sm)
                    Button("More Settings…") { NotchCommands.openSettingsWindow() }
                        .buttonStyle(PeekButtonStyle())
                        .accessibilityHint("Opens the full Settings window")
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }

            VStack(spacing: Theme.Spacing.lg) {
                Card {
                    VStack(alignment: .leading, spacing: 2) {
                        SectionTitle(title: "Behavior")
                        SettingRow(title: "Open full panel on hover (otherwise peek)", isOn: $settings.openOnHover)
                        SettingRow(title: "Hide over full-screen apps", isOn: $settings.hideOverFullScreen)
                        SettingRow(title: "Show on external displays", isOn: $settings.showOnExternalDisplays)
                        SettingRow(title: "Launch at login",
                                   isOn: Binding(get: { settings.launchAtLogin }, set: { settings.setLaunchAtLogin($0) }))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                Card {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
                        SectionTitle(title: "Closed-notch priority")
                        ForEach(Array(LiveActivity.Kind.allCases.enumerated()), id: \.element) { index, kind in
                            PriorityRow(rank: index + 1, kind: kind)
                        }
                    }
                }
            }
        }
    }
}

private struct SectionTitle: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.xs) {
            Text(title).font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
            if let detail {
                Text(detail).font(Theme.Fonts.caption).foregroundStyle(Theme.Colors.textTertiary)
            }
        }
        .padding(.bottom, Theme.Spacing.sm)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct SettingRow: View {
    let title: String
    var detail: String?
    var sideLabel: String?
    @Binding var isOn: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            if let sideLabel {
                Text(sideLabel)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .frame(width: Theme.Size.sideLabel, alignment: .leading)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(Theme.Fonts.body)
                if let detail {
                    Text(detail).font(Theme.Fonts.caption).foregroundStyle(Theme.Colors.textTertiary)
                }
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(NotchSwitchStyle())
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.xs)
    }
}

private struct PriorityRow: View {
    let rank: Int
    let kind: LiveActivity.Kind

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            Text("\(rank)").font(Theme.Fonts.mono(Theme.FontSize.small)).foregroundStyle(Theme.Colors.textTertiary)
            Text(kind == .agentDone ? "\(kind.displayName) (\(Int(Theme.Motion.agentDoneDisplay))s)" : kind.displayName)
                .font(Theme.Fonts.small)
            Spacer(minLength: 0)
            Circle().fill(kind.color).frame(width: Theme.Size.statusDot, height: Theme.Size.statusDot)
                .accessibilityHidden(true)
        }
        .padding(.vertical, Theme.Size.rowPaddingV)
        .padding(.horizontal, Theme.Spacing.md)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.input))
        .accessibilityElement(children: .combine)
    }
}

/// Switch matching the prototype (`size.switch` tokens).
struct NotchSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule().fill(configuration.isOn ? Theme.Colors.switchOn : Theme.Colors.switchOff)
                Circle().fill(Theme.Colors.switchKnob)
                    .frame(width: Theme.Size.switchKnob, height: Theme.Size.switchKnob)
                    .padding((Theme.Size.switchHeight - Theme.Size.switchKnob) / 2)
            }
            .frame(width: Theme.Size.switchWidth, height: Theme.Size.switchHeight)
            .animation(Theme.Motion.switchAnimation, value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

extension TabSide {
    var label: String? {
        switch self {
        case .left: "L"
        case .right: "R"
        case .none: nil
        }
    }
}

extension LiveActivity.Kind {
    var color: Color {
        switch self {
        case .agentNeedsPermission: Theme.Colors.statusNeedsYou
        case .agentDone: Theme.Colors.statusDone
        case .timer: Theme.Colors.pomodoro
        case .nowPlaying: Theme.Colors.statusWorking
        }
    }
}
