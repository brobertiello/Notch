import Foundation

/// Up to four independent Pomodoro timers (pure, unit-tested). One is selected — shown large on
/// the Tools page with the chips and −/+ — and the others are listed below it. Each has its own
/// phase, cycle and length.
struct PomodoroTimerSet: Codable, Equatable, Sendable {
    static let maximumCount = 4

    struct Slot: Codable, Equatable, Identifiable, Sendable {
        var id = UUID()
        var machine = PomodoroMachine()
    }

    /// A phase that ran out: which timer (1-based, in list order), what finished, what's next.
    struct Completion: Equatable, Sendable {
        let number: Int
        let finished: PomodoroPhase
        let next: PomodoroPhase
    }

    private(set) var slots: [Slot]
    private(set) var selectedID: UUID

    init() {
        let slot = Slot()
        slots = [slot]
        selectedID = slot.id
    }

    /// Wraps a timer saved before there could be several.
    init(migrating machine: PomodoroMachine) {
        let slot = Slot(machine: machine)
        slots = [slot]
        selectedID = slot.id
    }

    private enum CodingKeys: String, CodingKey { case slots, selectedID }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let saved = Array(try container.decode([Slot].self, forKey: .slots).prefix(Self.maximumCount))
        slots = saved.isEmpty ? [Slot()] : saved
        let selected = try container.decodeIfPresent(UUID.self, forKey: .selectedID)
        selectedID = slots.contains { $0.id == selected } ? selected! : slots[0].id
    }

    // MARK: Queries

    var canAdd: Bool { slots.count < Self.maximumCount }
    var isAnyRunning: Bool { slots.contains { $0.machine.isRunning } }
    var selected: Slot { slots.first { $0.id == selectedID } ?? slots[0] }
    /// Everything but the selected timer, in list order (the rows under the big timer).
    var others: [Slot] { slots.filter { $0.id != selectedID } }

    /// 1-based position, for "Timer 2" in notifications.
    func number(of id: UUID) -> Int { (slots.firstIndex { $0.id == id } ?? 0) + 1 }

    /// The timer the closed notch, peek and Home card follow: the selected one while it runs,
    /// otherwise the running timer that ends soonest, otherwise the selected one.
    var featured: Slot {
        if selected.machine.isRunning { return selected }
        return slots.filter { $0.machine.isRunning }
            .min { ($0.machine.endsAt ?? .distantFuture) < ($1.machine.endsAt ?? .distantFuture) } ?? selected
    }

    /// The timer `step` places after `id` in list order, wrapping around (arrows on the Home card).
    func neighbor(of id: UUID, step: Int) -> UUID {
        guard let index = slots.firstIndex(where: { $0.id == id }) else { return selectedID }
        let count = slots.count
        return slots[((index + step) % count + count) % count].id
    }

    /// When the next running phase ends (the single wake-up to schedule).
    var nextEnd: Date? { slots.compactMap(\.machine.endsAt).min() }

    // MARK: Changes

    /// Adds a fresh timer (Focus, 25 min, stopped) and selects it so it can be set up. Returns
    /// its id, or nil when there are already four.
    @discardableResult
    mutating func add() -> UUID? {
        guard canAdd else { return nil }
        let slot = Slot()
        slots.append(slot)
        selectedID = slot.id
        return slot.id
    }

    /// Removes a timer; the last one can't be removed. Removing the selected one selects its
    /// neighbour.
    mutating func remove(_ id: UUID) {
        guard slots.count > 1, let index = slots.firstIndex(where: { $0.id == id }) else { return }
        slots.remove(at: index)
        if selectedID == id { selectedID = slots[min(index, slots.count - 1)].id }
    }

    mutating func select(_ id: UUID) {
        if slots.contains(where: { $0.id == id }) { selectedID = id }
    }

    /// Applies `change` to one timer's machine (the selected one when `id` is nil).
    mutating func update(_ id: UUID? = nil, _ change: (inout PomodoroMachine) -> Void) {
        guard let index = slots.firstIndex(where: { $0.id == (id ?? selectedID) }) else { return }
        change(&slots[index].machine)
    }

    /// Completes every phase that has run out at `date`.
    mutating func completeDue(at date: Date) -> [Completion] {
        var completions: [Completion] = []
        for index in slots.indices {
            if let finished = slots[index].machine.completeIfDue(at: date) {
                completions.append(Completion(number: index + 1, finished: finished, next: slots[index].machine.phase))
            }
        }
        return completions
    }

    /// Quitting or disabling Tools: nothing keeps ticking.
    mutating func pauseAll(at date: Date) {
        for index in slots.indices { slots[index].machine.pause(at: date) }
    }
}
