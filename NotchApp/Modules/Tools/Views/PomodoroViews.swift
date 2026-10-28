import SwiftUI

/// Tools page Pomodoro column (SPEC §2.2): phase chips, 170 pt ring with the countdown and
/// today's focus count, Start/Pause + Reset.
struct PomodoroPanel: View {
    let timer: PomodoroTimer

    var body: some View {
        Card {
            VStack(spacing: 0) {
                phaseChips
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
                let isSelected = timer.phase == phase
                Button(phase.label) { timer.select(phase) }
                    .buttonStyle(ToolsChipButtonStyle(isSelected: isSelected))
                    .accessibilityLabel("\(phase.label), \(Int(phase.duration / 60)) minutes")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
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
