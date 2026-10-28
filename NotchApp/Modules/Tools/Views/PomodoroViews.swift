import SwiftUI

/// Tools page Pomodoro column (SPEC §2.2): preset chips (icon + minutes) and a custom-minutes
/// field, 170 pt ring with the countdown and today's focus count between −/+ minute buttons,
/// Start/Pause + Reset.
struct PomodoroPanel: View {
    let timer: PomodoroTimer

    @State private var customMinutes = ""

    var body: some View {
        Card {
            VStack(spacing: 0) {
                phaseChips
                HStack(spacing: Theme.Spacing.md) {
                    adjustButton(-1)
                    PomodoroClock(machine: timer.machine) { date in
                        ZStack {
                            PomodoroRing(fraction: timer.machine.fractionRemaining(at: date),
                                         diameter: Theme.Size.pomodoroRingPage,
                                         lineWidth: Theme.Size.pomodoroRingPageStroke)
                            VStack(spacing: 0) {
                                Text(PomodoroText.clock(timer.machine.remaining(at: date)))
                                    .font(Theme.Fonts.timerLarge)
                                    .monospacedDigit()
                                Text(PomodoroText.sessionsToday(timer.focusSessionsToday))
                                    .font(Theme.Fonts.caption)
                                    .foregroundStyle(Theme.Colors.textTertiary)
                            }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(PomodoroText.spoken(timer.machine, at: date))
                        .accessibilityValue(PomodoroText.sessionsToday(timer.focusSessionsToday))
                    }
                    adjustButton(1)
                }
                .padding(.top, Theme.Size.pomodoroRingPageGap)
                Spacer(minLength: Theme.Spacing.lg)
                HStack(spacing: Theme.Size.pomodoroButtonGap) {
                    Button(PomodoroText.toggleTitle(timer.machine)) { timer.toggle() }
                        .buttonStyle(ToolsPillButtonStyle(fill: Theme.Colors.pomodoro, foreground: Theme.Colors.textOnAccent,
                                                          font: Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold),
                                                          paddingH: Theme.Size.pomodoroButtonPaddingH))
                        .accessibilityLabel("\(PomodoroText.toggleTitle(timer.machine)) timer")
                    Button("Reset") { timer.reset() }
                        .buttonStyle(ToolsPillButtonStyle())
                        .accessibilityLabel("Reset timer")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pomodoro")
    }

    private var phaseChips: some View {
        HStack(spacing: Theme.Spacing.xs) {
            ForEach(PomodoroPhase.allCases, id: \.self) { phase in
                let isSelected = timer.phase == phase && !timer.machine.isCustomDuration
                let minutes = Int(phase.duration / 60)
                Button { timer.select(phase) } label: {
                    HStack(spacing: Theme.Size.pomodoroChipIconGap) {
                        Image(systemName: phase.symbol)
                        Text("\(minutes)m").monospacedDigit()
                    }
                }
                .buttonStyle(ToolsChipButtonStyle(isSelected: isSelected))
                .help("\(phase.label) · \(minutes) min")
                .accessibilityLabel("\(phase.label), \(minutes) minutes")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
            customField
        }
    }

    /// Click, type minutes, Return: sets the current run to that length (a running timer keeps
    /// running). Shows the custom length while one is set.
    private var customField: some View {
        let isCustom = timer.machine.isCustomDuration
        let submit = {
            if let minutes = Int(customMinutes.trimmingCharacters(in: .whitespaces)), minutes > 0 {
                timer.setDuration(minutes: minutes)
            }
            customMinutes = ""
        }
        return HStack(spacing: Theme.Size.pomodoroChipIconGap) {
            Image(systemName: "pencil")
                .accessibilityHidden(true)
            TextField("Custom minutes", text: $customMinutes,
                      prompt: Text(isCustom ? "\(Int((timer.machine.duration / 60).rounded()))m" : "min")
                        .foregroundStyle(isCustom ? Theme.Colors.textEmphasis : Theme.Colors.textTertiary))
                .textFieldStyle(.plain)
                .monospacedDigit()
                .frame(width: Theme.Size.pomodoroCustomFieldWidth)
                .onSubmit(submit)
                .onChange(of: customMinutes) { _, text in
                    let digits = String(text.filter(\.isNumber).prefix(3))
                    if digits != text { customMinutes = digits }
                }
                .accessibilityLabel("Custom length in minutes")
        }
        .font(Theme.Fonts.caption)
        .foregroundStyle(isCustom ? Theme.Colors.textEmphasis : Theme.Colors.textTertiary)
        .padding(.vertical, Theme.Size.pomodoroChipPaddingV)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            .fill(isCustom ? Theme.Colors.chip : Theme.Colors.input))
        .help("Type a length in minutes and press Return")
    }

    /// −1 / +1 minute on the current run, running or paused.
    private func adjustButton(_ minutes: Int) -> some View {
        let label = minutes < 0 ? "Remove a minute" : "Add a minute"
        return Button { timer.adjust(by: TimeInterval(minutes) * 60) } label: {
            Image(systemName: minutes < 0 ? "minus" : "plus")
                .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                .frame(width: Theme.Size.pomodoroAdjustButton, height: Theme.Size.pomodoroAdjustButton)
                .background(Circle().fill(Theme.Colors.chip))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.Colors.textSecondary)
        .help(label)
        .accessibilityLabel(label)
    }
}

extension PomodoroPhase {
    /// Chip icons: focus, a coffee for the short break, the sofa for the long one.
    var symbol: String {
        switch self {
        case .focus: "brain.head.profile"
        case .shortBreak: "cup.and.saucer.fill"
        case .longBreak: "sofa.fill"
        }
    }
}

/// Home row-1 Pomodoro card: phase caption, 96 pt ring with the countdown, Start/Pause + Reset.
struct PomodoroHomeCard: View {
    let timer: PomodoroTimer

    var body: some View {
        Card {
            VStack(spacing: 0) {
                Text(PomodoroText.phaseCaption(timer.machine))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: Theme.Spacing.xs)
                PomodoroClock(machine: timer.machine) { date in
                    ZStack {
                        PomodoroRing(fraction: timer.machine.fractionRemaining(at: date),
                                     diameter: Theme.Size.pomodoroRingHome,
                                     lineWidth: Theme.Size.pomodoroRingHomeStroke)
                        Text(PomodoroText.clock(timer.machine.remaining(at: date)))
                            .font(Theme.Fonts.timerMedium)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PomodoroText.spoken(timer.machine, at: date))
                }
                Spacer(minLength: Theme.Spacing.xs)
                HStack(spacing: Theme.Spacing.sm) {
                    Button(PomodoroText.toggleTitle(timer.machine)) { timer.toggle() }
                        .buttonStyle(ToolsPillButtonStyle(font: Theme.Fonts.small, paddingV: Theme.Spacing.sm,
                                                          paddingH: Theme.Size.pomodoroHomeButtonPaddingH))
                        .accessibilityLabel("\(PomodoroText.toggleTitle(timer.machine)) timer")
                    Button("Reset") { timer.reset() }
                        .buttonStyle(ToolsPillButtonStyle(fill: nil, foreground: Theme.Colors.textSecondary,
                                                          font: Theme.Fonts.small, paddingV: Theme.Spacing.sm,
                                                          paddingH: Theme.Spacing.lg))
                        .accessibilityLabel("Reset timer")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pomodoro")
    }
}

/// Closed-notch left ear while a phase runs (SPEC §1.1): mini progress ring.
struct TimerEarLeft: View {
    let timer: PomodoroTimer

    var body: some View {
        PomodoroClock(machine: timer.machine) { date in
            PomodoroRing(fraction: timer.machine.fractionRemaining(at: date),
                         diameter: Theme.Size.pomodoroRingEar,
                         lineWidth: Theme.Size.pomodoroRingEarStroke,
                         lineCap: .butt)
        }
        .accessibilityHidden(true)
    }
}

/// Closed-notch right ear: `MM:SS` countdown in orange.
struct TimerEarRight: View {
    let timer: PomodoroTimer

    var body: some View {
        PomodoroClock(machine: timer.machine) { date in
            Text(PomodoroText.clock(timer.machine.remaining(at: date)))
                .font(Theme.Fonts.mono(Theme.FontSize.body, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.Colors.pomodoroText)
                .accessibilityLabel(PomodoroText.spoken(timer.machine, at: date))
        }
    }
}

/// Hover-peek content: 36 pt ring, phase caption + countdown, Pause/Resume + Reset.
struct TimerPeek: View {
    let timer: PomodoroTimer

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            PomodoroClock(machine: timer.machine) { date in
                HStack(spacing: Theme.Spacing.md) {
                    PomodoroRing(fraction: timer.machine.fractionRemaining(at: date),
                                 diameter: Theme.Size.pomodoroRingPeek,
                                 lineWidth: Theme.Size.pomodoroRingPeekStroke)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(PomodoroText.phaseCaption(timer.machine))
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textTertiary)
                        Text(PomodoroText.clock(timer.machine.remaining(at: date)))
                            .font(Theme.Fonts.mono(Theme.FontSize.title, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.Colors.pomodoroText)
                    }
                    .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(PomodoroText.spoken(timer.machine, at: date))
            }
            Spacer(minLength: 0)
            Button(PomodoroText.toggleTitle(timer.machine)) { timer.toggle() }
                .buttonStyle(PeekButtonStyle())
                .accessibilityLabel("\(PomodoroText.toggleTitle(timer.machine)) timer")
            Button("Reset") { timer.reset() }
                .buttonStyle(PeekButtonStyle())
                .accessibilityLabel("Reset timer")
        }
    }
}
