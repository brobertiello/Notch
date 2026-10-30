import SwiftUI

/// Re-renders `content` once a second while the timer runs (only while on screen); a stopped
/// timer renders once, since `PomodoroMachine.remaining(at:)` doesn't change then.
///
/// Ticks are aligned to the phase's end date (just after each whole second of remaining time)
/// so every view showing the timer flips its rounded-up `MM:SS` at the same moment.
struct PomodoroClock<Content: View>: View {
    let machine: PomodoroMachine
    @ViewBuilder let content: (Date) -> Content

    /// How long after a whole-second boundary each tick lands, so rounding up is never off by one.
    private static var tickLag: TimeInterval { 0.05 }

    var body: some View {
        if let endsAt = machine.endsAt {
            TimelineView(.periodic(from: Self.firstTick(endsAt: endsAt, now: .now), by: 1)) { context in
                // The first entry can be the aligned tick just before now; never render the past.
                content(max(context.date, .now))
            }
        } else {
            content(.now)
        }
    }

    /// The most recent aligned tick at or before `now`.
    private static func firstTick(endsAt: Date, now: Date) -> Date {
        let remaining = endsAt.timeIntervalSince(now)
        var tick = endsAt.addingTimeInterval(-remaining.rounded(.up) + tickLag)
        if tick > now { tick.addTimeInterval(-1) }
        return tick
    }
}

/// Progress ring: track circle plus the remaining fraction in pomodoro orange, starting at
/// 12 o'clock and running clockwise. The stroke is inset by its own width (as in the prototype
/// SVGs), so the ring sits inside `diameter`.
struct PomodoroRing: View {
    let fraction: Double
    let diameter: CGFloat
    let lineWidth: CGFloat
    var lineCap: CGLineCap = .round
    var color: Color = Theme.Colors.pomodoro

    var body: some View {
        ZStack {
            Circle()
                .inset(by: lineWidth)
                .stroke(Theme.Colors.track, lineWidth: lineWidth)
            if fraction > 0 {
                Circle()
                    .inset(by: lineWidth)
                    .trim(from: 0, to: min(fraction, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: lineCap))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: diameter, height: diameter)
        .accessibilityHidden(true)
    }
}

/// Strings shared by the Tools page, Home card, ears and peek.
enum PomodoroText {
    /// "25:00" … "00:01", rounded up so a just-started 25-minute phase reads 25:00.
    static func clock(_ remaining: TimeInterval) -> String {
        let seconds = max(0, Int(remaining.rounded(.up)))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// "Pause" while running, "Start" when stopped at the phase's full duration, else "Resume".
    static func toggleTitle(_ machine: PomodoroMachine) -> String {
        if machine.isRunning { return "Pause" }
        return machine.remaining(at: .now) < machine.duration ? "Resume" : "Start"
    }

    /// "FOCUS · 2 OF 4" for focus, "SHORT BREAK" / "LONG BREAK" otherwise.
    static func phaseCaption(_ machine: PomodoroMachine) -> String {
        let label = machine.phase.label.uppercased()
        guard machine.phase == .focus else { return label }
        return "\(label) · \(machine.cyclePosition) OF \(PomodoroMachine.focusSessionsPerLongBreak)"
    }

    /// "Timer 2 of 3" (the selected timer's place), "1 timer" when there's only one.
    static func timerCount(_ timers: PomodoroTimerSet) -> String {
        let count = timers.slots.count
        guard count > 1 else { return "1 timer" }
        return "Timer \(timers.number(of: timers.selectedID)) of \(count)"
    }

    /// "1 focus session today", "3 focus sessions today".
    static func sessionsToday(_ count: Int) -> String {
        count == 1 ? "1 focus session today" : "\(count) focus sessions today"
    }

    /// VoiceOver: "Focus, 2 of 4, 15 minutes, 42 seconds remaining, paused".
    static func spoken(_ machine: PomodoroMachine, at date: Date) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.minute, .second]
        formatter.unitsStyle = .full
        let remaining = max(0, machine.remaining(at: date).rounded(.up))
        var parts = [machine.phase.label]
        if machine.phase == .focus {
            parts.append("\(machine.cyclePosition) of \(PomodoroMachine.focusSessionsPerLongBreak)")
        }
        parts.append("\(formatter.string(from: remaining) ?? clock(remaining)) remaining")
        if !machine.isRunning { parts.append(toggleTitle(machine) == "Start" ? "not started" : "paused") }
        return parts.joined(separator: ", ")
    }
}

/// Capsule button (Pomodoro Start/Pause/Reset). `fill` nil = no background.
struct ToolsPillButtonStyle: ButtonStyle {
    var fill: Color? = Theme.Colors.chip
    var foreground = Theme.Colors.textPrimary
    var font = Theme.Fonts.body
    var paddingV = Theme.Size.pomodoroButtonPaddingV
    var paddingH = Theme.Spacing.xl

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(font)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .padding(.vertical, paddingV)
            .padding(.horizontal, paddingH)
            .frame(minHeight: Theme.Size.minTouchTarget)
            .background(Capsule().fill(fill ?? .clear))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Capsule())
    }
}

/// Segmented-style chip (Pomodoro phases): selected = chip background + emphasis text.
struct ToolsChipButtonStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.caption)
            .foregroundStyle(isSelected ? Theme.Colors.textEmphasis : Theme.Colors.textTertiary)
            .lineLimit(1)
            .padding(.vertical, Theme.Size.pomodoroChipPaddingV)
            .frame(maxWidth: .infinity)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
                .fill(isSelected ? Theme.Colors.chip : .clear))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }
}

/// Rounded-rect control button next to an input (to-do "Add"). Disabled = quaternary text.
struct ToolsControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ToolsControlButtonBody(configuration: configuration)
    }
}

private struct ToolsControlButtonBody: View {
    let configuration: ButtonStyleConfiguration
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        configuration.label
            .font(Theme.Fonts.small)
            .foregroundStyle(isEnabled ? Theme.Colors.textPrimary : Theme.Colors.textQuaternary)
            .lineLimit(1)
            .padding(.horizontal, Theme.Spacing.lg)
            .frame(height: Theme.Size.todoInputHeight)
            .background(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous).fill(Theme.Colors.chip))
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))
    }
}

/// Unstyled button that only dims while pressed (list rows, small header toggles, ×).
struct ToolsPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(Rectangle())
    }
}
