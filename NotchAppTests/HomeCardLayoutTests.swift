import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Home — the row-2 Shelf card is a 4 × 2 grid of previews, the Pomodoro card
/// says where the cycle stands and what comes next, and the Claude agents card gives spare room
/// to the newest session's activity instead of leaving it blank.
@Suite("Home cards fill their space")
struct HomeCardLayoutTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: - Shelf grid

    private func items(_ count: Int) -> [ShelfItem] {
        (0..<count).map { ShelfItem(id: UUID(), fileName: "f\($0).txt", addedAt: t0, byteSize: 1, isDirectory: false) }
    }

    @Test("Fewer files than places: the files, then empty places")
    func shelfWithRoom() {
        let files = items(5)
        let cells = ShelfHomeGrid.cells(for: files)
        #expect(cells.count == 8)
        #expect(cells.prefix(5) == files.map(ShelfHomeGrid.Cell.item)[...])
        #expect(cells.suffix(3) == [.empty(5), .empty(6), .empty(7)])
    }

    @Test("Exactly eight files fill the grid")
    func shelfFull() {
        let files = items(8)
        #expect(ShelfHomeGrid.cells(for: files) == files.map(ShelfHomeGrid.Cell.item))
    }

    @Test("More than eight: seven files and a count of the rest")
    func shelfOverflow() {
        let files = items(11)
        let cells = ShelfHomeGrid.cells(for: files)
        #expect(cells.count == 8)
        #expect(cells.prefix(7) == files.prefix(7).map(ShelfHomeGrid.Cell.item)[...])
        #expect(cells.last == .more(4))
    }

    // MARK: - Pomodoro cycle

    private func machine(afterFocusSessions count: Int, onBreak: Bool = false) -> PomodoroMachine {
        var m = PomodoroMachine()
        var now = t0
        for index in 0..<count {
            m.start(at: now); now += m.duration; m.completeIfDue(at: now) // focus done → a break
            if index < count - 1 || !onBreak { m.start(at: now); now += m.duration; m.completeIfDue(at: now) } // break done → focus
        }
        return m
    }

    @Test("After a focus session comes a short break; after the fourth, a long one")
    func nextAfterFocus() {
        #expect(machine(afterFocusSessions: 0).nextPhase == .shortBreak)
        #expect(machine(afterFocusSessions: 2).nextPhase == .shortBreak)
        #expect(machine(afterFocusSessions: 3).nextPhase == .longBreak)
    }

    @Test("After any break comes focus")
    func nextAfterBreak() {
        #expect(machine(afterFocusSessions: 1, onBreak: true).nextPhase == .focus)
        #expect(machine(afterFocusSessions: 4, onBreak: true).nextPhase == .focus)
    }

    @Test("The cycle's dots count the session in progress, and finished ones during a break")
    func cycleDots() {
        #expect(machine(afterFocusSessions: 0).sessionsReached == 1)
        #expect(machine(afterFocusSessions: 1, onBreak: true).sessionsReached == 1)
        #expect(machine(afterFocusSessions: 1).sessionsReached == 2)
        #expect(machine(afterFocusSessions: 3).sessionsReached == 4)
        #expect(machine(afterFocusSessions: 4, onBreak: true).sessionsReached == 4) // the long break closes the cycle
        #expect(machine(afterFocusSessions: 4).sessionsReached == 1)
    }

    // MARK: - Agents card

    @Test("Five session rows fit under the header, three under a row that needs you")
    func agentsRowsThatFit() {
        #expect(AgentsHomeLayout.rows(sessions: 9, hasTopRow: false) == 5)
        #expect(AgentsHomeLayout.rows(sessions: 9, hasTopRow: true) == 3)
    }

    @Test("Fewer sessions than places: a row each")
    func agentsFewSessions() {
        #expect(AgentsHomeLayout.rows(sessions: 2, hasTopRow: false) == 2)
        #expect(AgentsHomeLayout.rows(sessions: 1, hasTopRow: true) == 1)
        #expect(AgentsHomeLayout.rows(sessions: 0, hasTopRow: true) == 0)
    }
}
