import Foundation
import Observation

/// Pomodoro state for the views (Tools page, Home card, timer ears/peek). Wraps the pure
/// `PomodoroMachine`; schedules a single wake-up at the end of the running phase (no ticking
/// timer — views that show the countdown redraw themselves while visible).
@MainActor
@Observable
final class PomodoroTimer {
    private(set) var machine = PomodoroMachine()
    /// Focus sessions completed today (persisted; resets at midnight).
    private(set) var focusSessionsToday = 0

    var isRunning: Bool { machine.isRunning }
    var phase: PomodoroPhase { machine.phase }

    /// Called when a phase runs out (the module notifies the user).
    @ObservationIgnored var onPhaseFinished: ((PomodoroPhase, _ next: PomodoroPhase) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var completionTask: Task<Void, Never>?

    @ObservationIgnored private var dayObserver: NSObjectProtocol?

    private enum Key {
        static let day = "pomodoroSessionsDay"
        static let count = "pomodoroSessionsCount"
        static let machine = "pomodoroMachine"
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    func start() {
        // Restore the timer as it was at quit (or when Tools was disabled), paused.
        if let data = defaults.data(forKey: Key.machine), let saved = try? JSONDecoder().decode(PomodoroMachine.self, from: data) {
            machine = saved
        }
        settleIfDue()
        focusSessionsToday = sessionsToday()
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusSessionsToday = self?.sessionsToday() ?? 0 }
        }
        scheduleCompletion()
    }

    /// Disabling the module (or quitting) stops all work: a phase that just ran out is counted,
    /// a running one is paused — not left ticking — and the state is kept for next time.
    func stop() {
        settleIfDue()
        machine.pause(at: now())
        completionTask?.cancel()
        completionTask = nil
        if let dayObserver { NotificationCenter.default.removeObserver(dayObserver) }
        dayObserver = nil
        persist()
    }

    func toggle() {
        // Pausing in the instant a phase ends must not swallow the finished session.
        guard !settleIfDue() else { return }
        machine.toggle(at: now())
        scheduleCompletion()
        persist()
    }

    func reset() {
        settleIfDue()
        machine.reset()
        scheduleCompletion()
        persist()
    }

    func select(_ phase: PomodoroPhase) {
        settleIfDue()
        machine.select(phase)
        scheduleCompletion()
        persist()
    }

    /// Custom length in minutes (the Tools page field).
    func setDuration(minutes: Int) {
        settleIfDue()
        machine.setDuration(TimeInterval(minutes) * 60, at: now())
        scheduleCompletion()
        persist()
    }

    /// −/+ buttons.
    func adjust(by delta: TimeInterval) {
        guard !settleIfDue() else { return }
        machine.adjust(by: delta, at: now())
        scheduleCompletion()
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(machine) { defaults.set(data, forKey: Key.machine) }
    }

    /// Completes the running phase if its end has passed (the wake-up hasn't fired yet).
    @discardableResult
    private func settleIfDue() -> Bool {
        guard let finished = machine.completeIfDue(at: now()) else { return false }
        completionTask?.cancel()
        completionTask = nil
        if finished == .focus { recordFocusSession() }
        onPhaseFinished?(finished, machine.phase)
        persist()
        return true
    }

    // MARK: Completion

    private func scheduleCompletion() {
        completionTask?.cancel()
        completionTask = nil
        guard let endsAt = machine.endsAt else { return }
        let delay = max(0, endsAt.timeIntervalSince(now()))
        completionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.completeIfDue()
        }
    }

    private func completeIfDue() {
        // Woke early (sleep is approximate): try again at the end.
        if !settleIfDue(), machine.isRunning { scheduleCompletion() }
    }

    // MARK: Daily count

    private static func dayKey(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func sessionsToday() -> Int {
        defaults.string(forKey: Key.day) == Self.dayKey(now()) ? defaults.integer(forKey: Key.count) : 0
    }

    private func recordFocusSession() {
        focusSessionsToday = sessionsToday() + 1
        defaults.set(Self.dayKey(now()), forKey: Key.day)
        defaults.set(focusSessionsToday, forKey: Key.count)
    }
}
