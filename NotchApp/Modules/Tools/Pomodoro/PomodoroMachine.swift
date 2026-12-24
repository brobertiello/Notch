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
/// `focusSessionsPerLongBreak` completed focus sessions. A run can be given a custom length or
/// adjusted while it runs; the next phase starts at its preset length again.
struct PomodoroMachine: Codable, Equatable, Sendable {
    static let focusSessionsPerLongBreak = 4
    /// Custom lengths and adjustments stay within 1 minute … 3 hours.
    static let minimumDuration: TimeInterval = 60
    static let maximumDuration: TimeInterval = 3 * 3600

    private(set) var phase: PomodoroPhase = .focus
    /// Full length of the current run: the phase's preset, or a custom/adjusted length.
    private(set) var duration: TimeInterval = PomodoroPhase.focus.duration
    /// Set while running.
    private(set) var endsAt: Date?
    /// Remaining time while paused (or the full duration when not started).
    private(set) var pausedRemaining: TimeInterval = PomodoroPhase.focus.duration
    /// Focus sessions completed in the current cycle of four (0…3).
    private(set) var focusInCycle = 0

    var isRunning: Bool { endsAt != nil }
    var isCustomDuration: Bool { duration != phase.duration }

    init() {}

    private enum CodingKeys: String, CodingKey { case phase, duration, endsAt, pausedRemaining, focusInCycle }

    /// Timers saved before custom lengths existed have no `duration`: use the phase's preset.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decode(PomodoroPhase.self, forKey: .phase)
        duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration) ?? phase.duration
        endsAt = try container.decodeIfPresent(Date.self, forKey: .endsAt)
        pausedRemaining = try container.decode(TimeInterval.self, forKey: .pausedRemaining)
        focusInCycle = try container.decode(Int.self, forKey: .focusInCycle)
    }

    func remaining(at date: Date) -> TimeInterval {
        guard let endsAt else { return pausedRemaining }
        return max(0, endsAt.timeIntervalSince(date))
    }

    /// 1 → 0 as the phase runs down.
    func fractionRemaining(at date: Date) -> Double {
        duration > 0 ? remaining(at: date) / duration : 0
    }

    /// "1 of 4" … "4 of 4" for focus; the cycle position the next focus session will be.
    var cyclePosition: Int { focusInCycle + 1 }

    /// What follows the current phase.
    var nextPhase: PomodoroPhase {
        guard phase == .focus else { return .focus }
        return focusInCycle + 1 >= Self.focusSessionsPerLongBreak ? .longBreak : .shortBreak
    }

    /// Focus sessions of this cycle reached so far, for the cycle's dots: the one in progress
    /// counts, a short break shows the finished ones, the long break closes the cycle.
    var sessionsReached: Int {
        switch phase {
        case .focus: focusInCycle + 1
        case .shortBreak: focusInCycle
        case .longBreak: Self.focusSessionsPerLongBreak
        }
    }

    mutating func start(at date: Date) {
        guard !isRunning else { return }
        // A finished-but-not-advanced phase restarts in full.
        let remaining = pausedRemaining > 0 ? pausedRemaining : duration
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

    /// Back to the start of the current run (keeping a custom length), stopped.
    mutating func reset() {
        endsAt = nil
        pausedRemaining = duration
    }

    /// Mode chips: switch phase, stopped, at its preset length. Doesn't count as completing.
    mutating func select(_ phase: PomodoroPhase) {
        self.phase = phase
        duration = phase.duration
        reset()
    }

    /// A typed custom length for the current phase. Starts the run over at that length; a
    /// running timer keeps running.
    mutating func setDuration(_ seconds: TimeInterval, at date: Date) {
        duration = min(max(seconds, Self.minimumDuration), Self.maximumDuration)
        if isRunning { endsAt = date.addingTimeInterval(duration) } else { pausedRemaining = duration }
    }

    /// −/+ buttons: take time off or add time to the current run, running or not. The time
    /// already spent stays spent (the ring keeps its progress). Never leaves less than a minute
    /// (or what's left, if that's already less), never more than the maximum.
    mutating func adjust(by delta: TimeInterval, at date: Date) {
        let left = remaining(at: date)
        let newLeft = min(max(left + delta, min(left, Self.minimumDuration)), Self.maximumDuration)
        duration = max(duration - left, 0) + newLeft
        if isRunning { endsAt = date.addingTimeInterval(newLeft) } else { pausedRemaining = newLeft }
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
        duration = phase.duration
        pausedRemaining = duration
        return finished
    }
}
