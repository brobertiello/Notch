import Foundation
import Observation

/// Pomodoro state for the views (Tools page, Home card, timer ears/peek). Wraps the pure
/// `PomodoroTimerSet` (up to four `PomodoroMachine`s); schedules a single wake-up at the
/// earliest end among the running timers (no ticking timer — views that show a countdown redraw
/// themselves while visible).
@MainActor
@Observable
final class PomodoroTimer {
    private(set) var timers = PomodoroTimerSet()
    /// Focus sessions completed today, by any timer (persisted; resets at midnight).
    private(set) var focusSessionsToday = 0

    /// The selected timer (the big one on the Tools page).
    var machine: PomodoroMachine { timers.selected.machine }
    var phase: PomodoroPhase { machine.phase }
    /// Any timer running (the closed-notch timer activity).
    var isRunning: Bool { timers.isAnyRunning }

    /// Called when a phase runs out (the module notifies the user). `number` is the timer's
    /// position, nil when there's only one timer.
    @ObservationIgnored var onPhaseFinished: ((PomodoroPhase, _ next: PomodoroPhase, _ number: Int?) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var completionTask: Task<Void, Never>?

    @ObservationIgnored private var dayObserver: NSObjectProtocol?

    private enum Key {
        static let day = "pomodoroSessionsDay"
        static let count = "pomodoroSessionsCount"
        static let timers = "pomodoroTimers"
        /// Before several timers: the one machine.
        static let machine = "pomodoroMachine"
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    func start() {
        // Restore the timers as they were at quit (or when Tools was disabled), paused.
        if let data = defaults.data(forKey: Key.timers), let saved = try? JSONDecoder().decode(PomodoroTimerSet.self, from: data) {
            timers = saved
        } else if let data = defaults.data(forKey: Key.machine), let saved = try? JSONDecoder().decode(PomodoroMachine.self, from: data) {
            timers = PomodoroTimerSet(migrating: saved)
        }
        settleIfDue()
        focusSessionsToday = sessionsToday()
        dayObserver = NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.focusSessionsToday = self?.sessionsToday() ?? 0 }
        }
        scheduleCompletion()
    }

    /// Disabling the module (or quitting) stops all work: a phase that just ran out is counted,
    /// running ones are paused — not left ticking — and the state is kept for next time.
    func stop() {
        settleIfDue()
        timers.pauseAll(at: now())
        completionTask?.cancel()
        completionTask = nil
        if let dayObserver { NotificationCenter.default.removeObserver(dayObserver) }
        dayObserver = nil
        persist()
    }

    // MARK: One timer (the selected one unless `id` is given)

    func toggle(_ id: UUID? = nil) {
        // Pausing in the instant a phase ends must not swallow the finished session.
        guard !settleIfDue() else { return }
        change(id) { $0.toggle(at: now()) }
    }

    func reset(_ id: UUID? = nil) {
        settleIfDue()
        change(id) { $0.reset() }
    }

    func select(_ phase: PomodoroPhase) {
        settleIfDue()
        change { $0.select(phase) }
    }

    /// Custom length in minutes (the Tools page field).
    func setDuration(minutes: Int) {
        settleIfDue()
        change { $0.setDuration(TimeInterval(minutes) * 60, at: now()) }
    }

    /// −/+ buttons.
    func adjust(by delta: TimeInterval) {
        guard !settleIfDue() else { return }
        change { $0.adjust(by: delta, at: now()) }
    }

    // MARK: The set

    func addTimer() {
        timers.add()
        persist()
    }

    func removeTimer(_ id: UUID) {
        timers.remove(id)
        scheduleCompletion()
        persist()
    }

    func selectTimer(_ id: UUID) {
        timers.select(id)
        persist()
    }

    private func change(_ id: UUID? = nil, _ body: (inout PomodoroMachine) -> Void) {
        timers.update(id, body)
        scheduleCompletion()
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(timers) { defaults.set(data, forKey: Key.timers) }
    }

    /// Completes any running phase whose end has passed (the wake-up hasn't fired yet).
    @discardableResult
    private func settleIfDue() -> Bool {
        let completions = timers.completeDue(at: now())
        guard !completions.isEmpty else { return false }
        let several = timers.slots.count > 1
        for completion in completions {
            if completion.finished == .focus { recordFocusSession() }
            onPhaseFinished?(completion.finished, completion.next, several ? completion.number : nil)
        }
        scheduleCompletion()
        persist()
        return true
    }

    // MARK: Completion

    private func scheduleCompletion() {
        completionTask?.cancel()
        completionTask = nil
        guard let endsAt = timers.nextEnd else { return }
        let delay = max(0, endsAt.timeIntervalSince(now()))
        completionTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.completeIfDue()
        }
    }

    private func completeIfDue() {
        // Woke early (sleep is approximate): try again at the end.
        if !settleIfDue(), timers.isAnyRunning { scheduleCompletion() }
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
