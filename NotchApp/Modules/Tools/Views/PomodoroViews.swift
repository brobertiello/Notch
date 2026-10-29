import SwiftUI

/// Tools page Pomodoro column (SPEC §2.2, extended): the selected timer — preset chips
/// (icon + minutes) and a custom-minutes field, a compact ring between −/+ minute buttons,
/// Start/Pause + Reset — and below it the other timers (up to four in all) with "Add timer".
/// Clicking a row brings that timer up top.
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
                            Text(PomodoroText.clock(timer.machine.remaining(at: date)))
                                .font(Theme.Fonts.timerPage)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(PomodoroText.spoken(timer.machine, at: date))
                        .accessibilityValue(PomodoroText.sessionsToday(timer.focusSessionsToday))
                    }
                    adjustButton(1)
                }
                .padding(.top, Theme.Size.pomodoroRingPageGap)
                Text(caption)
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.xs)
                    .accessibilityHidden(true)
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
                .padding(.top, Theme.Spacing.md)
                Spacer(minLength: Theme.Spacing.lg)
                otherTimers
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pomodoro")
    }

    /// "Timer 2 · 3 focus sessions today" when there are several timers.
    private var caption: String {
        let sessions = PomodoroText.sessionsToday(timer.focusSessionsToday)
        guard timer.timers.slots.count > 1 else { return sessions }
        return "Timer \(timer.timers.number(of: timer.timers.selectedID)) · \(sessions)"
    }

    private var otherTimers: some View {
        VStack(spacing: Theme.Size.pomodoroListGap) {
            ForEach(timer.timers.others) { slot in
                PomodoroTimerRow(slot: slot, number: timer.timers.number(of: slot.id), timer: timer)
            }
            if timer.timers.canAdd {
                Button { timer.addTimer() } label: {
                    HStack(spacing: Theme.Spacing.xs) {
                        Image(systemName: "plus")
                        Text("Add timer")
                    }
                    .font(Theme.Fonts.small)
                    .foregroundStyle(Theme.Colors.textSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Size.pomodoroListRowPaddingV)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                        .fill(Theme.Colors.input))
                    .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Up to \(PomodoroTimerSet.maximumCount) timers")
            }
        }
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

/// One of the other timers: mini ring, countdown and phase; click to bring it up top. Play/pause
/// and remove on the right.
private struct PomodoroTimerRow: View {
    let slot: PomodoroTimerSet.Slot
    let number: Int
    let timer: PomodoroTimer

    var body: some View {
        let machine = slot.machine
        HStack(spacing: Theme.Spacing.sm) {
            Button { timer.selectTimer(slot.id) } label: {
                HStack(spacing: Theme.Spacing.md) {
                    PomodoroClock(machine: machine) { date in
                        HStack(spacing: Theme.Spacing.md) {
                            PomodoroRing(fraction: machine.fractionRemaining(at: date),
                                         diameter: Theme.Size.pomodoroListRing,
                                         lineWidth: Theme.Size.pomodoroListRingStroke)
                            Text(PomodoroText.clock(machine.remaining(at: date)))
                                .font(Theme.Fonts.mono(Theme.FontSize.small, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(machine.isRunning ? Theme.Colors.pomodoroText : Theme.Colors.textPrimary)
                                .fixedSize()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Timer \(number), \(PomodoroText.spoken(machine, at: date))")
                    }
                    Text(label(machine))
                        .font(Theme.Fonts.small)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows this timer above")
            iconButton(machine.isRunning ? "pause.fill" : "play.fill",
                       label: "\(machine.isRunning ? "Pause" : "Start") timer \(number)") { timer.toggle(slot.id) }
            iconButton("xmark", label: "Remove timer \(number)") { timer.removeTimer(slot.id) }
        }
        .padding(.vertical, Theme.Size.pomodoroListRowPaddingV)
        .padding(.leading, Theme.Spacing.md)
        .padding(.trailing, Theme.Spacing.xs)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
            .fill(Theme.Colors.input))
    }

    private func label(_ machine: PomodoroMachine) -> String {
        guard machine.isCustomDuration else { return machine.phase.label }
        return "\(machine.phase.label) · \(Int((machine.duration / 60).rounded()))m"
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.Fonts.caption)
                .foregroundStyle(Theme.Colors.textSecondary)
                .frame(width: Theme.Size.pomodoroListRing, height: Theme.Size.pomodoroListRing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Home row-1 Pomodoro card (follows the featured timer): phase caption, 96 pt ring with the countdown, Start/Pause + Reset.
struct PomodoroHomeCard: View {
    let timer: PomodoroTimer
    /// The timer the arrows moved to; until then, the running one that matters
    /// (see `PomodoroTimerSet.featured`).
    @State private var shownID: UUID?
    private var shown: PomodoroTimerSet.Slot {
        timer.timers.slots.first { $0.id == shownID } ?? timer.timers.featured
    }
    private var hasSeveral: Bool { timer.timers.slots.count > 1 }

    var body: some View {
        let shown = shown
        Card {
            VStack(spacing: 0) {
                Text(caption(shown))
                    .font(Theme.Fonts.caption)
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                Spacer(minLength: Theme.Spacing.xs)
                HStack(spacing: Theme.Spacing.sm) {
                    if hasSeveral { arrow(shown, step: -1) }
                    PomodoroClock(machine: shown.machine) { date in
                        ZStack {
                            PomodoroRing(fraction: shown.machine.fractionRemaining(at: date),
                                         diameter: Theme.Size.pomodoroRingHome,
                                         lineWidth: Theme.Size.pomodoroRingHomeStroke)
                            Text(PomodoroText.clock(shown.machine.remaining(at: date)))
                                .font(Theme.Fonts.timerMedium)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(PomodoroText.spoken(shown.machine, at: date))
                    }
                    if hasSeveral { arrow(shown, step: 1) }
                }
                Spacer(minLength: Theme.Spacing.xs)
                HStack(spacing: Theme.Spacing.sm) {
                    Button(PomodoroText.toggleTitle(shown.machine)) { timer.toggle(shown.id) }
                        .buttonStyle(ToolsPillButtonStyle(font: Theme.Fonts.small, paddingV: Theme.Spacing.sm,
                                                          paddingH: Theme.Size.pomodoroHomeButtonPaddingH))
                        .accessibilityLabel("\(PomodoroText.toggleTitle(shown.machine)) timer")
                    Button("Reset") { timer.reset(shown.id) }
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

    /// "TIMER 2 · FOCUS · 1 OF 4" with several timers, else the phase caption alone.
    private func caption(_ slot: PomodoroTimerSet.Slot) -> String {
        let phase = PomodoroText.phaseCaption(slot.machine)
        guard hasSeveral else { return phase }
        return "TIMER \(timer.timers.number(of: slot.id)) · \(phase)"
    }

    /// Steps to the previous/next timer (wrapping) and selects it, so the Tools page matches.
    private func arrow(_ slot: PomodoroTimerSet.Slot, step: Int) -> some View {
        Button {
            let id = timer.timers.neighbor(of: slot.id, step: step)
            shownID = id
            timer.selectTimer(id)
        } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(Theme.Fonts.ui(Theme.FontSize.small, weight: .semibold))
                .frame(width: Theme.Size.pomodoroAdjustButton, height: Theme.Size.pomodoroAdjustButton)
                .background(Circle().fill(Theme.Colors.chip))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.Colors.textSecondary)
        .help(step < 0 ? "Previous timer" : "Next timer")
        .accessibilityLabel(step < 0 ? "Previous timer" : "Next timer")
    }
}

/// Closed-notch left ear while a phase runs (SPEC §1.1): mini progress ring.
struct TimerEarLeft: View {
    let timer: PomodoroTimer
    /// With several timers: the running one that matters (see `PomodoroTimerSet.featured`).
    private var featured: PomodoroTimerSet.Slot { timer.timers.featured }

    var body: some View {
        PomodoroClock(machine: featured.machine) { date in
            PomodoroRing(fraction: featured.machine.fractionRemaining(at: date),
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
    /// With several timers: the running one that matters (see `PomodoroTimerSet.featured`).
    private var featured: PomodoroTimerSet.Slot { timer.timers.featured }

    var body: some View {
        PomodoroClock(machine: featured.machine) { date in
            Text(PomodoroText.clock(featured.machine.remaining(at: date)))
                .font(Theme.Fonts.mono(Theme.FontSize.body, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Theme.Colors.pomodoroText)
                .accessibilityLabel(PomodoroText.spoken(featured.machine, at: date))
        }
    }
}

/// Hover-peek content: 36 pt ring, phase caption + countdown, Pause/Resume + Reset.
struct TimerPeek: View {
    let timer: PomodoroTimer
    /// With several timers: the running one that matters (see `PomodoroTimerSet.featured`).
    private var featured: PomodoroTimerSet.Slot { timer.timers.featured }

    var body: some View {
        HStack(spacing: Theme.Spacing.md) {
            PomodoroClock(machine: featured.machine) { date in
                HStack(spacing: Theme.Spacing.md) {
                    PomodoroRing(fraction: featured.machine.fractionRemaining(at: date),
                                 diameter: Theme.Size.pomodoroRingPeek,
                                 lineWidth: Theme.Size.pomodoroRingPeekStroke)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(PomodoroText.phaseCaption(featured.machine))
                            .font(Theme.Fonts.caption)
                            .foregroundStyle(Theme.Colors.textTertiary)
                        Text(PomodoroText.clock(featured.machine.remaining(at: date)))
                            .font(Theme.Fonts.mono(Theme.FontSize.title, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(Theme.Colors.pomodoroText)
                    }
                    .lineLimit(1)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(PomodoroText.spoken(featured.machine, at: date))
            }
            Spacer(minLength: 0)
            Button(PomodoroText.toggleTitle(featured.machine)) { timer.toggle(featured.id) }
                .buttonStyle(PeekButtonStyle())
                .accessibilityLabel("\(PomodoroText.toggleTitle(featured.machine)) timer")
            Button("Reset") { timer.reset(featured.id) }
                .buttonStyle(PeekButtonStyle())
                .accessibilityLabel("Reset timer")
        }
    }
}
