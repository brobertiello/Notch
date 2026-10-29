import Foundation
import Testing
@testable import Notch

/// Several timers (owner request): up to four, one selected (big on the Tools page), the
/// featured one drives the closed notch, peek and Home card.

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

@Suite("PomodoroTimerSet")
struct PomodoroTimerSetTests {

    @Test("Starts with one timer; adding selects the new one; at most four")
    func addUpToFour() {
        var set = PomodoroTimerSet()
        let first = set.selectedID
        #expect(set.slots.count == 1)
        let second = set.add()!
        #expect(set.selectedID == second)
        #expect(set.others.map(\.id) == [first])
        set.add()
        set.add()
        #expect(set.slots.count == 4)
        #expect(!set.canAdd)
        #expect(set.add() == nil)
        #expect(set.slots.count == 4)
    }

    @Test("The last timer can't be removed; removing the selected one selects its neighbour")
    func remove() {
        var set = PomodoroTimerSet()
        let a = set.selectedID
        set.remove(a)
        #expect(set.slots.count == 1)
        let b = set.add()!
        let c = set.add()!
        set.select(b)
        set.remove(b)
        #expect(set.slots.map(\.id) == [a, c])
        #expect(set.selectedID == c)
        set.remove(c)
        #expect(set.selectedID == a)
    }

    @Test("Changes apply to the selected timer, or the one named")
    func update() {
        var set = PomodoroTimerSet()
        let a = set.selectedID
        let b = set.add()!
        set.update { $0.select(.shortBreak) }
        set.update(a) { $0.start(at: t0) }
        #expect(set.slots[1].machine.phase == .shortBreak)
        #expect(set.slots[0].machine.isRunning)
        #expect(!set.slots[1].machine.isRunning)
        #expect(set.number(of: b) == 2)
    }

    @Test("Featured: the selected timer while it runs, else the running one ending soonest")
    func featured() {
        var set = PomodoroTimerSet()
        let a = set.selectedID
        let b = set.add()!
        let c = set.add()!
        #expect(set.featured.id == c)                           // nothing running → selected
        set.update(a) { $0.start(at: t0) }                      // ends at 25 min
        set.update(b) { $0.select(.shortBreak); $0.start(at: t0) } // ends at 5 min
        #expect(set.featured.id == b)
        #expect(set.nextEnd == at(5 * 60))
        set.update(c) { $0.start(at: t0) }
        #expect(set.featured.id == c)
    }

    @Test("Due phases complete across timers, numbered by position")
    func completeDue() {
        var set = PomodoroTimerSet()
        let a = set.selectedID
        let b = set.add()!
        set.update(a) { $0.start(at: t0) }
        set.update(b) { $0.select(.shortBreak); $0.start(at: t0) }
        #expect(set.completeDue(at: at(60)).isEmpty)
        #expect(set.completeDue(at: at(5 * 60)) == [.init(number: 2, finished: .shortBreak, next: .focus)])
        #expect(set.completeDue(at: at(25 * 60)) == [.init(number: 1, finished: .focus, next: .shortBreak)])
        #expect(!set.isAnyRunning)
    }

    @Test("Pause all stops every timer")
    func pauseAll() {
        var set = PomodoroTimerSet()
        let a = set.selectedID
        let b = set.add()!
        set.update(a) { $0.start(at: t0) }
        set.update(b) { $0.start(at: t0) }
        set.pauseAll(at: at(60))
        #expect(!set.isAnyRunning)
        #expect(set.slots.allSatisfy { $0.machine.remaining(at: at(600)) == 24 * 60 })
    }

    @Test("Round-trips; a saved single timer migrates; bad saves fall back safely")
    func coding() throws {
        var set = PomodoroTimerSet()
        set.add()
        set.update { $0.setDuration(40 * 60, at: t0) }
        let decoded = try JSONDecoder().decode(PomodoroTimerSet.self, from: JSONEncoder().encode(set))
        #expect(decoded == set)

        var old = PomodoroMachine()
        old.select(.longBreak)
        let migrated = PomodoroTimerSet(migrating: old)
        #expect(migrated.slots.count == 1)
        #expect(migrated.selected.machine == old)

        let empty = try JSONDecoder().decode(PomodoroTimerSet.self, from: Data(#"{"slots":[]}"#.utf8))
        #expect(empty.slots.count == 1)
        #expect(empty.selectedID == empty.slots[0].id)
    }
}

@Suite("PomodoroTimerSet neighbor")
struct PomodoroTimerSetNeighborTests {
    @Test("Steps through timers in list order and wraps around")
    func wraps() {
        var set = PomodoroTimerSet()
        let first = set.slots[0].id
        let second = set.add()!
        let third = set.add()!
        #expect(set.neighbor(of: first, step: 1) == second)
        #expect(set.neighbor(of: third, step: 1) == first)
        #expect(set.neighbor(of: first, step: -1) == third)
        #expect(set.neighbor(of: second, step: -1) == first)
    }

    @Test("A single timer is its own neighbor; an unknown id gives the selected one")
    func edges() {
        let set = PomodoroTimerSet()
        let only = set.slots[0].id
        #expect(set.neighbor(of: only, step: 1) == only)
        #expect(set.neighbor(of: UUID(), step: 1) == set.selectedID)
    }
}
