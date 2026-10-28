import Foundation

/// Pomodoro phases (SPEC §2.2 Tools: Focus 25 / Short break 5 / Long break 15).
enum PomodoroPhase: String, CaseIterable, Codable, Sendable {
    case focus, shortBreak, longBreak

    var duration: TimeInterval {
        switch self {
        case .focus: 25 * 60
        case .shortBreak: 5 * 60
        case .longBreak: 15 * 60
        }
    }

    var label: String {
        switch self {
        case .focus: "Focus"
        case .shortBreak: "Short break"
        case .longBreak: "Long break"
        }
    }
}

/// Pure Pomodoro state machine (unit-tested). Time is passed in, never read: a running phase
/// stores its end date, so the remaining time is exact however rarely anyone looks.
///
/// `idle → focus → shortBreak/longBreak → focus …`; the long break comes after every
/// `focusSessionsPerLongBreak` completed focus sessions.
struct PomodoroMachine: Codable, Equatable, Sendable {
    static let focusSessionsPerLongBreak = 4

    private(set) var phase: PomodoroPhase = .focus
    /// Set while running.
    private(set) var endsAt: Date?
    /// Remaining time while paused (or the full duration when not started).
    private(set) var pausedRemaining: TimeInterval = PomodoroPhase.focus.duration
    /// Focus sessions completed in the current cycle of four (0…3).
    private(set) var focusInCycle = 0

    var isRunning: Bool { endsAt != nil }

    func remaining(at date: Date) -> TimeInterval {
        guard let endsAt else { return pausedRemaining }
        return max(0, endsAt.timeIntervalSince(date))
    }

    /// 1 → 0 as the phase runs down.
    func fractionRemaining(at date: Date) -> Double {
        remaining(at: date) / phase.duration
    }

    /// "1 of 4" … "4 of 4" for focus; the cycle position the next focus session will be.
    var cyclePosition: Int { focusInCycle + 1 }

    mutating func start(at date: Date) {
        guard !isRunning else { return }
        // A finished-but-not-advanced phase restarts in full.
        let remaining = pausedRemaining > 0 ? pausedRemaining : phase.duration
        endsAt = date.addingTimeInterval(remaining)
    }

    mutating func pause(at date: Date) {
        guard let endsAt else { return }
        pausedRemaining = max(0, endsAt.timeIntervalSince(date))
        self.endsAt = nil
    }

    mutating func toggle(at date: Date) {
        if isRunning { pause(at: date) } else { start(at: date) }
    }

    /// Back to the start of the current phase, stopped.
    mutating func reset() {
        endsAt = nil
        pausedRemaining = phase.duration
    }

    /// Mode chips: switch phase, stopped, at its full duration. Doesn't count as completing.
    mutating func select(_ phase: PomodoroPhase) {
        self.phase = phase
        reset()
    }

    /// The phase has run out: advance to the next one (stopped). Returns the finished phase,
    /// or nil if the current phase isn't actually over at `date`.
    @discardableResult
    mutating func completeIfDue(at date: Date) -> PomodoroPhase? {
        guard let endsAt, endsAt <= date else { return nil }
        let finished = phase
        if finished == .focus {
            focusInCycle += 1
            if focusInCycle >= Self.focusSessionsPerLongBreak {
                focusInCycle = 0
                phase = .longBreak
            } else {
                phase = .shortBreak
            }
        } else {
            phase = .focus
        }
        self.endsAt = nil
        pausedRemaining = phase.duration
        return finished
    }
}
