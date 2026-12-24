import SwiftUI

/// Tools page Pomodoro column: the selected timer as a big ring with play/pause and reset inside
/// it (click the time to type a length), the presets — 5, 15, 25 — beside it while it's stopped
/// (they fold away and the ring recenters while it runs), and the other timers as small rings
/// underneath: click one to switch to it, × to delete it, the dashed + to add one (up to four).
struct PomodoroPanel: View {
    let timer: PomodoroTimer

    @State private var editing = false
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let machine = timer.machine
        Card {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Pomodoro")
                        .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Theme.Spacing.sm)
                    Text(PomodoroText.timerCount(timer.timers))
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                .lineLimit(1)
                Spacer(minLength: Theme.Spacing.md)
                HStack(spacing: 0) {
                    mainRing(machine)
                    presets
                        .frame(width: machine.isRunning ? 0 : Theme.Size.pomodoroPresetsWidth, alignment: .leading)
                        .padding(.leading, machine.isRunning ? 0 : Theme.Spacing.lg)
                        .opacity(machine.isRunning ? 0 : 1)
                        .clipped()
                        .allowsHitTesting(!machine.isRunning)
                }
                .animation(Theme.Motion.expand, value: machine.isRunning)
                Spacer(minLength: Theme.Spacing.md)
                PomodoroTray(timer: timer, diameter: Theme.Size.pomodoroSatelliteTools,
                             lineWidth: Theme.Size.pomodoroSatelliteToolsStroke, axis: .horizontal)
                    .padding(.top, Theme.Spacing.lg)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .top) { Rectangle().fill(Theme.Colors.divider).frame(height: 1) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pomodoro")
    }

    private func mainRing(_ machine: PomodoroMachine) -> some View {
        PomodoroClock(machine: machine) { date in
            ZStack {
                PomodoroRing(fraction: machine.fractionRemaining(at: date), diameter: Theme.Size.pomodoroRingPage,
                             lineWidth: Theme.Size.pomodoroRingPageStroke, color: machine.phase.color)
                VStack(spacing: 2) {
                    Text(machine.phase.label)
                        .font(Theme.Fonts.ui(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.textTertiary)
                    if editing {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            TextField("Minutes", text: $draft)
                                .textFieldStyle(.plain)
                                .font(Theme.Fonts.timerPage)
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(machine.phase.textColor)
                                .frame(width: Theme.Size.pomodoroInnerButtonTools * 1.4)
                                .focused($fieldFocused)
                                .onSubmit(commit)
                                .onChange(of: draft) { _, text in
                                    let digits = String(text.filter(\.isNumber).prefix(3))
                                    if digits != text { draft = digits }
                                }
                                .onChange(of: fieldFocused) { _, focused in if !focused { editing = false } }
                                .accessibilityLabel("Length in minutes")
                            Text("min")
                                .font(Theme.Fonts.caption)
                                .foregroundStyle(Theme.Colors.textTertiary)
                        }
                        .padding(.horizontal, Theme.Spacing.sm)
                        .background(RoundedRectangle(cornerRadius: Theme.Radius.control).fill(Theme.Colors.input))
                        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.control).strokeBorder(Theme.Colors.accent, lineWidth: 1.5))
                    } else {
                        Button(action: beginEditing) {
                            Text(PomodoroText.clock(machine.remaining(at: date)))
                                .font(Theme.Fonts.timerLarge)
                                .monospacedDigit()
                                .foregroundStyle(machine.isRunning ? machine.phase.textColor : Theme.Colors.textPrimary)
                        }
                        .buttonStyle(.plain)
                        .help("Click to type a length in minutes")
                        .accessibilityLabel(PomodoroText.spoken(machine, at: date))
                        .accessibilityHint("Type a new length")
                    }
                    HStack(spacing: Theme.Spacing.sm) {
                        PomodoroIconButton(symbol: machine.isRunning ? "pause.fill" : "play.fill",
                                           label: "\(PomodoroText.toggleTitle(machine)) timer",
                                           diameter: Theme.Size.pomodoroInnerButtonTools, prominent: true) { timer.toggle() }
                        PomodoroIconButton(symbol: "arrow.counterclockwise", label: "Reset timer",
                                           diameter: Theme.Size.pomodoroInnerButtonTools) { timer.reset() }
                    }
                    .padding(.top, Theme.Spacing.sm)
                }
            }
        }
    }

    /// 5, 15, 25: the presets shortest first, icon beside the minutes, no background.
    private var presets: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            ForEach(PomodoroPhase.byLength, id: \.self) { phase in
                let isSelected = timer.phase == phase && !timer.machine.isCustomDuration
                let minutes = Int(phase.duration / 60)
                Button { timer.select(phase) } label: {
                    HStack(spacing: Theme.Spacing.sm) {
                        Image(systemName: phase.symbol)
                            .frame(width: Theme.FontSize.body)
                        Text("\(minutes)").monospacedDigit()
                    }
                    .font(Theme.Fonts.ui(Theme.FontSize.body, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? phase.textColor : Theme.Colors.textTertiary)
                    .frame(height: Theme.Size.minTouchTarget + Theme.Spacing.xs, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("\(phase.label) · \(minutes) min")
                .accessibilityLabel("\(phase.label), \(minutes) minutes")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func beginEditing() {
        draft = String(Int((timer.machine.duration / 60).rounded()))
        editing = true
        NotchPanel.beginTextInputInVisiblePanel()
        DispatchQueue.main.async { fieldFocused = true }
    }

    private func commit() {
        if let minutes = Int(draft), minutes > 0 { timer.setDuration(minutes: minutes) }
        editing = false
    }
}

/// The other timers as small rings — a column beside the Home ring, a row under the Tools one —
/// plus a dashed + while there's room for another. Click a ring to make it the main timer; the
/// gray × just above its corner deletes it.
struct PomodoroTray: View {
    let timer: PomodoroTimer
    let diameter: CGFloat
    let lineWidth: CGFloat
    let axis: Axis
    var captions = true
    /// Home card: rings only, close together — no countdown inside, no caption, and deleting
    /// moves to the ring's context menu.
    var compact = false

    var body: some View {
        let layout = axis == .horizontal
            ? AnyLayout(HStackLayout(alignment: .top, spacing: compact ? Theme.Spacing.sm : Theme.Spacing.xl))
            : AnyLayout(VStackLayout(spacing: Theme.Spacing.sm))
        layout {
            ForEach(timer.timers.others) { slot in
                satellite(slot)
            }
            if timer.timers.canAdd {
                item(caption: "New") {
                    Button { timer.addTimer() } label: {
                        Image(systemName: "plus")
                            .font(Theme.Fonts.ui(axis == .horizontal && !compact ? Theme.FontSize.section : Theme.FontSize.small, weight: .medium))
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .frame(width: diameter, height: diameter)
                            .overlay(Circle().strokeBorder(Theme.Colors.todoCheckboxBorder, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help("Add a timer (up to \(PomodoroTimerSet.maximumCount))")
                    .accessibilityLabel("Add a timer")
                }
            }
        }
        .animation(Theme.Motion.switchAnimation, value: timer.timers.slots.map(\.id))
    }

    private func satellite(_ slot: PomodoroTimerSet.Slot) -> some View {
        let machine = slot.machine
        let number = timer.timers.number(of: slot.id)
        return item(caption: machine.phase.shortLabel + (machine.isRunning ? "" : " · paused")) {
            Button { timer.selectTimer(slot.id) } label: {
                PomodoroClock(machine: machine) { date in
                    ZStack {
                        PomodoroRing(fraction: machine.fractionRemaining(at: date), diameter: diameter,
                                     lineWidth: lineWidth, color: machine.phase.color)
                        if !compact {
                            Text(PomodoroText.clock(machine.remaining(at: date)))
                                .font(Theme.Fonts.mono(axis == .horizontal ? Theme.FontSize.micro : Theme.FontSize.micro - 1))
                                .monospacedDigit()
                                .foregroundStyle(machine.isRunning ? Theme.Colors.textPrimary : Theme.Colors.textTertiary)
                        }
                    }
                    .help(compact ? "Timer \(number) · \(machine.phase.label) · \(PomodoroText.clock(machine.remaining(at: date)))" : "")
                    .opacity(machine.isRunning ? 1 : 0.7)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Timer \(number), \(PomodoroText.spoken(machine, at: date))")
                }
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Makes this the main timer")
            .contextMenu {
                if compact { Button("Delete Timer \(number)") { timer.removeTimer(slot.id) } }
            }
            .overlay(alignment: .topTrailing) {
                if !compact {
                Button { timer.removeTimer(slot.id) } label: {
                    Image(systemName: "xmark")
                        .font(Theme.Fonts.ui(Theme.FontSize.micro - 3, weight: .bold))
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .frame(width: Theme.Size.pomodoroDeleteButton, height: Theme.Size.pomodoroDeleteButton)
                        .background(Circle().fill(Theme.Colors.dashedBorder))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .offset(x: Theme.Spacing.sm, y: -Theme.Spacing.xs)
                .help("Delete timer \(number)")
                .accessibilityLabel("Delete timer \(number)")
                }
            }
        }
    }

    @ViewBuilder private func item(caption: String, @ViewBuilder content: () -> some View) -> some View {
        if axis == .horizontal && captions && !compact {
            VStack(spacing: Theme.Spacing.xs) {
                content()
                Text(caption)
                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .accessibilityHidden(true)
            }
        } else {
            content()
        }
    }
}

/// Round icon button inside a timer ring; `prominent` = light disc with a dark glyph.
struct PomodoroIconButton: View {
    let symbol: String
    let label: String
    let diameter: CGFloat
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Theme.Fonts.ui(diameter * 0.36, weight: .semibold))
                .foregroundStyle(prominent ? Theme.Colors.textOnAccent : Theme.Colors.textSecondary)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(prominent ? Theme.Colors.textPrimary : Theme.Colors.chip))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

extension PomodoroPhase {
    /// Preset icons: focus, a coffee for the short break, the sofa for the long one.
    var symbol: String {
        switch self {
        case .focus: "brain.head.profile"
        case .shortBreak: "cup.and.saucer.fill"
        case .longBreak: "sofa.fill"
        }
    }

    var shortLabel: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Short"
        case .longBreak: "Long"
        }
    }

    /// Ring colors: orange focus, blue short break, violet long break.
    var color: Color {
        switch self {
        case .focus: Theme.Colors.pomodoro
        case .shortBreak: Theme.Colors.statusWorking
        case .longBreak: Theme.Colors.pomodoroLongBreak
        }
    }

    var textColor: Color {
        switch self {
        case .focus: Theme.Colors.pomodoroText
        case .shortBreak: Theme.Colors.airdropText
        case .longBreak: Theme.Colors.webPrivateText
        }
    }

    /// The presets as listed: shortest first.
    static let byLength: [PomodoroPhase] = allCases.sorted { $0.duration < $1.duration }
}

/// Home row-1 Pomodoro card: the selected timer as a ring (phase, countdown, play/pause and
/// reset inside); beside it where the cycle stands, what comes next, and the other timers as
/// small rings with the dashed + to add one.
struct PomodoroHomeCard: View {
    let timer: PomodoroTimer

    var body: some View {
        let machine = timer.machine
        Card {
            VStack(spacing: Theme.Spacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Pomodoro") // the same name as on the Tools page
                        .font(Theme.Fonts.ui(Theme.FontSize.body, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: Theme.Spacing.sm)
                    Text(PomodoroText.timerCount(timer.timers))
                        .font(Theme.Fonts.caption)
                        .foregroundStyle(Theme.Colors.textTertiary)
                }
                .lineLimit(1)
                HStack(spacing: Theme.Spacing.lg) {
                    PomodoroClock(machine: machine) { date in
                        ZStack {
                            PomodoroRing(fraction: machine.fractionRemaining(at: date), diameter: Theme.Size.pomodoroRingHome,
                                         lineWidth: Theme.Size.pomodoroRingHomeStroke, color: machine.phase.color)
                            VStack(spacing: 1) {
                                Text(machine.phase.label)
                                    .font(Theme.Fonts.ui(Theme.FontSize.micro))
                                    .foregroundStyle(Theme.Colors.textTertiary)
                                Text(PomodoroText.clock(machine.remaining(at: date)))
                                    .font(Theme.Fonts.mono(Theme.FontSize.timerMedium, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(machine.isRunning ? machine.phase.textColor : Theme.Colors.textPrimary)
                                    .accessibilityLabel(PomodoroText.spoken(machine, at: date))
                                HStack(spacing: Theme.Spacing.sm) {
                                    PomodoroIconButton(symbol: machine.isRunning ? "pause.fill" : "play.fill",
                                                       label: "\(PomodoroText.toggleTitle(machine)) timer",
                                                       diameter: Theme.Size.pomodoroInnerButtonHome) { timer.toggle() }
                                    PomodoroIconButton(symbol: "arrow.counterclockwise", label: "Reset timer",
                                                       diameter: Theme.Size.pomodoroInnerButtonHome) { timer.reset() }
                                }
                                .padding(.top, Theme.Spacing.xs)
                            }
                        }
                    }
                    cycle(machine)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus timers")
    }

    /// Beside the ring: the cycle's four sessions as dots, the next phase, the other timers.
    private func cycle(_ machine: PomodoroMachine) -> some View {
        let total = PomodoroMachine.focusSessionsPerLongBreak
        let next = machine.nextPhase
        return VStack(alignment: .leading, spacing: Theme.Spacing.sm) {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text("Session")
                    .foregroundStyle(Theme.Colors.textTertiary)
                HStack(spacing: Theme.Spacing.xs) {
                    ForEach(1...total, id: \.self) { index in
                        Circle()
                            .fill(index <= machine.sessionsReached ? Theme.Colors.pomodoro : Theme.Colors.track)
                            .frame(width: Theme.Size.tabDot, height: Theme.Size.tabDot)
                    }
                    Text("\(machine.sessionsReached) of \(total)")
                        .font(Theme.Fonts.ui(Theme.FontSize.micro))
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Session \(machine.sessionsReached) of \(total)")
            VStack(alignment: .leading, spacing: 1) {
                Text("Next · \(Int(next.duration / 60)) min")
                    .foregroundStyle(Theme.Colors.textTertiary)
                Text(next.label)
                    .font(Theme.Fonts.small)
            }
            .accessibilityElement(children: .combine)
            Rectangle().fill(Theme.Colors.divider).frame(height: 1)
            PomodoroTray(timer: timer, diameter: Theme.Size.pomodoroSatelliteHome,
                         lineWidth: Theme.Size.pomodoroSatelliteHomeStroke, axis: .horizontal, compact: true)
        }
        .font(Theme.Fonts.caption)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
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
