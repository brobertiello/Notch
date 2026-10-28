import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Tools › Pomodoro — mode chips (Focus 25 / Short break 5 / Long break 15),
/// Start/Pause, Reset; long break after 4 focus sessions. ARCHITECTURE §5: pure state machine
/// `idle → focus → shortBreak/longBreak → focus…`. Time is always passed in — no real clock here.

// MARK: - Helpers

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// `t0` plus `seconds`.
private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

private let focus = PomodoroPhase.focus.duration
private let shortBreak = PomodoroPhase.shortBreak.duration
private let longBreak = PomodoroPhase.longBreak.duration

/// Runs the current phase from `start` to its end and completes it. Returns the finished
/// phase and the date the next phase can start from.
@discardableResult
private func runToCompletion(
    _ machine: inout PomodoroMachine,
    from start: TimeInterval
) -> (finished: PomodoroPhase?, end: TimeInterval) {
    let duration = machine.phase.duration
    machine.start(at: at(start))
    let end = start + duration
    return (machine.completeIfDue(at: at(end)), end)
}

// MARK: - Phases

@Suite("PomodoroPhase")
struct PomodoroPhaseTests {

    @Test("Durations and labels match SPEC §2.2", arguments: [
        (PomodoroPhase.focus, 25.0 * 60, "Focus"),
        (.shortBreak, 5.0 * 60, "Short break"),
        (.longBreak, 15.0 * 60, "Long break"),
    ])
    func durationAndLabel(phase: PomodoroPhase, minutes: TimeInterval, label: String) {
        #expect(phase.duration == minutes)
        #expect(phase.label == label)
    }

    @Test("Mode chips are Focus, Short break, Long break in order")
    func chipOrder() {
        #expect(PomodoroPhase.allCases == [.focus, .shortBreak, .longBreak])
    }

    @Test("Long break comes after 4 focus sessions")
    func cycleLength() {
        #expect(PomodoroMachine.focusSessionsPerLongBreak == 4)
    }
}

// MARK: - Initial state

@Suite("PomodoroMachine initial state")
struct PomodoroInitialStateTests {

    @Test("Starts on Focus, stopped, at full 25:00, first of four")
    func initial() {
        let m = PomodoroMachine()
        #expect(m.phase == .focus)
        #expect(!m.isRunning)
        #expect(m.endsAt == nil)
        #expect(m.remaining(at: t0) == 25 * 60)
        #expect(m.fractionRemaining(at: t0) == 1)
        #expect(m.cyclePosition == 1)
    }

    @Test("Stopped machine doesn't run down with time")
    func stoppedIsFrozen() {
        let m = PomodoroMachine()
        #expect(m.remaining(at: at(10_000)) == focus)
        #expect(m.fractionRemaining(at: at(10_000)) == 1)
    }
}

// MARK: - Running, pause, resume

@Suite("PomodoroMachine start / pause / toggle")
struct PomodoroRunTests {

    @Test("Start → running, ends one full phase later")
    func start() {
        var m = PomodoroMachine()
        m.start(at: t0)
        #expect(m.isRunning)
        #expect(m.endsAt == at(focus))
        #expect(m.remaining(at: t0) == focus)
    }

    @Test("Remaining decreases with time and fraction runs 1 → 0",
          arguments: [0.0, 1, 60, 750, 1499, 1500])
    func runsDown(elapsed: TimeInterval) {
        var m = PomodoroMachine()
        m.start(at: t0)
        #expect(m.remaining(at: at(elapsed)) == focus - elapsed)
        #expect(m.fractionRemaining(at: at(elapsed)) == (focus - elapsed) / focus)
    }

    @Test("Remaining is monotonically non-increasing while running")
    func monotonic() {
        var m = PomodoroMachine()
        m.start(at: t0)
        let samples = stride(from: 0.0, through: focus + 60, by: 30).map { m.remaining(at: at($0)) }
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test("Never negative past the end", arguments: [1500.0, 1501, 3600, 1_000_000])
    func neverNegative(elapsed: TimeInterval) {
        var m = PomodoroMachine()
        m.start(at: t0)
        #expect(m.remaining(at: at(elapsed)) == 0)
        #expect(m.fractionRemaining(at: at(elapsed)) == 0)
    }

    @Test("Fraction is relative to the current phase's duration", arguments: PomodoroPhase.allCases)
    func fractionPerPhase(phase: PomodoroPhase) {
        var m = PomodoroMachine()
        m.select(phase)
        m.start(at: t0)
        #expect(m.fractionRemaining(at: t0) == 1)
        #expect(m.fractionRemaining(at: at(phase.duration / 2)) == 0.5)
        #expect(m.fractionRemaining(at: at(phase.duration)) == 0)
    }

    @Test("Pause freezes remaining")
    func pauseFreezes() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(100))
        #expect(!m.isRunning)
        #expect(m.endsAt == nil)
        #expect(m.remaining(at: at(100)) == focus - 100)
        #expect(m.remaining(at: at(5_000)) == focus - 100)
        #expect(m.fractionRemaining(at: at(5_000)) == (focus - 100) / focus)
    }

    @Test("Resume continues from the paused remaining, not from full")
    func resume() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(100))
        m.start(at: at(1_000))   // 900 s paused
        #expect(m.isRunning)
        #expect(m.remaining(at: at(1_000)) == focus - 100)
        #expect(m.remaining(at: at(1_060)) == focus - 160)
        #expect(m.endsAt == at(1_000 + focus - 100))
    }

    @Test("Multiple pause/resume segments add up")
    func multipleSegments() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(300))          // 300 run
        m.start(at: at(400))
        m.pause(at: at(900))          // +500 run
        m.start(at: at(2_000))
        #expect(m.remaining(at: at(2_100)) == focus - 900)   // +100 run
        #expect(m.completeIfDue(at: at(2_000 + focus - 800 - 1)) == nil)
        #expect(m.completeIfDue(at: at(2_000 + focus - 800)) == .focus)
    }

    @Test("Pause while stopped is a no-op")
    func pauseWhenStopped() {
        var m = PomodoroMachine()
        let before = m
        m.pause(at: at(100))
        #expect(m == before)
    }

    @Test("Double start is a no-op (doesn't push the end date)")
    func doubleStart() {
        var m = PomodoroMachine()
        m.start(at: t0)
        let once = m
        m.start(at: at(200))
        #expect(m == once)
        #expect(m.endsAt == at(focus))
        #expect(m.remaining(at: at(200)) == focus - 200)
    }

    @Test("Toggle alternates start and pause")
    func toggle() {
        var m = PomodoroMachine()
        m.toggle(at: t0)
        #expect(m.isRunning)
        m.toggle(at: at(60))
        #expect(!m.isRunning)
        #expect(m.remaining(at: at(500)) == focus - 60)
        m.toggle(at: at(500))
        #expect(m.isRunning)
        #expect(m.remaining(at: at(560)) == focus - 120)
    }

    @Test("Toggle is equivalent to explicit start/pause")
    func toggleMatchesStartPause() {
        var a = PomodoroMachine(), b = PomodoroMachine()
        a.toggle(at: t0); b.start(at: t0)
        #expect(a == b)
        a.toggle(at: at(42)); b.pause(at: at(42))
        #expect(a == b)
    }

    @Test("Pausing at exactly 0, then starting, restarts the phase in full")
    func pauseAtZeroRestarts() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(focus))
        #expect(m.remaining(at: at(focus)) == 0)
        #expect(m.fractionRemaining(at: at(focus)) == 0)
        m.start(at: at(2_000))
        #expect(m.phase == .focus)
        #expect(m.remaining(at: at(2_000)) == focus)
        #expect(m.endsAt == at(2_000 + focus))
    }

    @Test("Pausing past the end clamps to 0 (and also restarts in full)")
    func pausePastEnd() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(focus + 500))
        #expect(m.remaining(at: at(focus + 500)) == 0)
        m.start(at: at(5_000))
        #expect(m.remaining(at: at(5_000)) == focus)
    }
}

// MARK: - Reset and mode chips

@Suite("PomodoroMachine reset / select")
struct PomodoroResetSelectTests {

    @Test("Reset while running → full duration, stopped")
    func resetRunning() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.reset()
        #expect(!m.isRunning)
        #expect(m.phase == .focus)
        #expect(m.remaining(at: at(600)) == focus)
    }

    @Test("Reset while paused → full duration")
    func resetPaused() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(300))
        m.reset()
        #expect(m.remaining(at: at(300)) == focus)
        #expect(m.fractionRemaining(at: at(300)) == 1)
    }

    @Test("Reset keeps the current phase and cycle position")
    func resetKeepsPhaseAndCycle() {
        var m = PomodoroMachine()
        runToCompletion(&m, from: 0)          // → short break, cycle 2
        m.start(at: at(focus))
        m.reset()
        #expect(m.phase == .shortBreak)
        #expect(m.remaining(at: at(focus + 100)) == shortBreak)
        #expect(m.cyclePosition == 2)
    }

    @Test("Reset on a fresh machine is a no-op")
    func resetFresh() {
        var m = PomodoroMachine()
        m.reset()
        #expect(m == PomodoroMachine())
    }

    @Test("Select switches phase at full duration, stopped", arguments: PomodoroPhase.allCases)
    func select(phase: PomodoroPhase) {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.select(phase)
        #expect(m.phase == phase)
        #expect(!m.isRunning)
        #expect(m.remaining(at: at(120)) == phase.duration)
        #expect(m.fractionRemaining(at: at(120)) == 1)
    }

    @Test("Select doesn't count a session or move the cycle", arguments: PomodoroPhase.allCases)
    func selectDoesNotCount(phase: PomodoroPhase) {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.select(phase)
        #expect(m.cyclePosition == 1)
        #expect(m.completeIfDue(at: at(10_000)) == nil)
        #expect(m.cyclePosition == 1)
    }

    @Test("Select the current phase mid-run = reset")
    func selectSameIsReset() {
        var a = PomodoroMachine(), b = PomodoroMachine()
        a.start(at: t0); b.start(at: t0)
        a.select(.focus); b.reset()
        #expect(a == b)
    }

    @Test("Selected phase runs for its own duration")
    func selectedPhaseRuns() {
        var m = PomodoroMachine()
        m.select(.longBreak)
        m.start(at: t0)
        #expect(m.endsAt == at(longBreak))
        #expect(m.completeIfDue(at: at(longBreak)) == .longBreak)
        #expect(m.phase == .focus)
    }
}

// MARK: - Completion

@Suite("PomodoroMachine completeIfDue")
struct PomodoroCompletionTests {

    @Test("nil when stopped", arguments: [0.0, 1500, 100_000])
    func nilWhenStopped(offset: TimeInterval) {
        var m = PomodoroMachine()
        #expect(m.completeIfDue(at: at(offset)) == nil)
        #expect(m == PomodoroMachine())
    }

    @Test("nil when paused, even long after the original end")
    func nilWhenPaused() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(10))
        let paused = m
        #expect(m.completeIfDue(at: at(100_000)) == nil)
        #expect(m == paused)
    }

    @Test("nil before the end; state untouched", arguments: [0.0, 1, 1499, 1499.999])
    func nilBeforeEnd(elapsed: TimeInterval) {
        var m = PomodoroMachine()
        m.start(at: t0)
        let running = m
        #expect(m.completeIfDue(at: at(elapsed)) == nil)
        #expect(m == running)
    }

    @Test("Returns the finished phase at (end == now) and after the end", arguments: [1500.0, 1500.5, 3600])
    func dueAtOrAfterEnd(elapsed: TimeInterval) {
        var m = PomodoroMachine()
        m.start(at: t0)
        #expect(m.completeIfDue(at: at(elapsed)) == .focus)
    }

    @Test("Completes only once")
    func onlyOnce() {
        var m = PomodoroMachine()
        m.start(at: t0)
        #expect(m.completeIfDue(at: at(focus)) == .focus)
        #expect(m.completeIfDue(at: at(focus)) == nil)
        #expect(m.completeIfDue(at: at(focus + 10_000)) == nil)
        #expect(m.phase == .shortBreak)
    }

    @Test("Focus → short break; next phase is stopped at its full duration")
    func focusToShortBreak() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.completeIfDue(at: at(focus + 30))
        #expect(m.phase == .shortBreak)
        #expect(!m.isRunning)
        #expect(m.remaining(at: at(focus + 30)) == shortBreak)
        #expect(m.remaining(at: at(focus + 1_000)) == shortBreak)
        #expect(m.fractionRemaining(at: at(focus + 30)) == 1)
        #expect(m.cyclePosition == 2)
    }

    @Test("Late completion advances exactly one phase")
    func lateCompletion() {
        var m = PomodoroMachine()
        m.start(at: t0)
        // Long enough to have covered focus + short break + more.
        #expect(m.completeIfDue(at: at(10 * focus)) == .focus)
        #expect(m.phase == .shortBreak)
        #expect(m.cyclePosition == 2)
    }

    @Test("Break → focus without moving the cycle", arguments: [PomodoroPhase.shortBreak, .longBreak])
    func breakToFocus(brk: PomodoroPhase) {
        var m = PomodoroMachine()
        runToCompletion(&m, from: 0)          // cycle 2
        m.select(brk)
        let (finished, end) = runToCompletion(&m, from: focus)
        #expect(finished == brk)
        #expect(m.phase == .focus)
        #expect(!m.isRunning)
        #expect(m.remaining(at: at(end)) == focus)
        #expect(m.cyclePosition == 2)
    }

    @Test("Cycle position counts focus sessions 1 → 4")
    func cycleCounting() {
        var m = PomodoroMachine()
        var t: TimeInterval = 0
        for expected in 1...3 {
            #expect(m.cyclePosition == expected)
            (_, t) = runToCompletion(&m, from: t)     // focus
            #expect(m.phase == .shortBreak)
            #expect(m.cyclePosition == expected + 1)
            (_, t) = runToCompletion(&m, from: t)     // short break
            #expect(m.phase == .focus)
            #expect(m.cyclePosition == expected + 1)
        }
        #expect(m.cyclePosition == 4)
    }

    @Test("4th focus → long break and the cycle resets")
    func fourthFocusToLongBreak() {
        var m = PomodoroMachine()
        var t: TimeInterval = 0
        for _ in 1...3 {
            (_, t) = runToCompletion(&m, from: t)
            (_, t) = runToCompletion(&m, from: t)
        }
        let (finished, end) = runToCompletion(&m, from: t)
        #expect(finished == .focus)
        #expect(m.phase == .longBreak)
        #expect(!m.isRunning)
        #expect(m.remaining(at: at(end)) == longBreak)
        #expect(m.cyclePosition == 1)
    }

    @Test("A full cycle: 4 focus + 3 short + 1 long, then it repeats")
    func fullCycle() throws {
        var m = PomodoroMachine()
        var t: TimeInterval = 0
        var finished: [PomodoroPhase] = []
        for _ in 0..<16 {
            let (phase, end) = runToCompletion(&m, from: t)
            finished.append(try #require(phase))
            t = end
        }
        let cycle: [PomodoroPhase] = [
            .focus, .shortBreak, .focus, .shortBreak, .focus, .shortBreak, .focus, .longBreak,
        ]
        #expect(finished == cycle + cycle)
        #expect(m.phase == .focus)
        #expect(m.cyclePosition == 1)
        #expect(t == 2 * (4 * focus + 3 * shortBreak + longBreak))
    }

    @Test("Pausing mid-focus and resuming still completes at the shifted end")
    func pausedFocusStillCounts() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.pause(at: at(600))
        m.start(at: at(1_000))
        let end = 1_000 + focus - 600
        #expect(m.completeIfDue(at: at(focus)) == nil)       // original end no longer applies
        #expect(m.completeIfDue(at: at(end)) == .focus)
        #expect(m.cyclePosition == 2)
    }
}

// MARK: - Equatable

@Suite("PomodoroMachine Equatable")
struct PomodoroEquatableTests {

    @Test("Same operations at the same times → equal")
    func sameOps() {
        var a = PomodoroMachine(), b = PomodoroMachine()
        #expect(a == b)
        a.start(at: t0); b.start(at: t0)
        a.pause(at: at(90)); b.pause(at: at(90))
        #expect(a == b)
    }

    @Test("Differences in phase, running, remaining or cycle → not equal")
    func differences() {
        let fresh = PomodoroMachine()

        var otherPhase = fresh
        otherPhase.select(.shortBreak)
        #expect(otherPhase != fresh)

        var running = fresh
        running.start(at: t0)
        #expect(running != fresh)

        var startedLater = fresh
        startedLater.start(at: at(1))
        #expect(startedLater != running)

        var paused = fresh
        paused.start(at: t0)
        paused.pause(at: at(60))
        #expect(paused != fresh)

        var cycled = fresh
        runToCompletion(&cycled, from: 0)
        cycled.select(.focus)                  // same phase/remaining as fresh, cycle 2
        #expect(cycled.phase == fresh.phase)
        #expect(cycled.remaining(at: t0) == fresh.remaining(at: t0))
        #expect(cycled != fresh)
    }
}

// MARK: - Custom lengths and adjusting

@Suite("PomodoroMachine custom length and adjust")
struct PomodoroCustomLengthTests {

    @Test("A typed length replaces the run; Reset keeps it; a preset chip clears it")
    func customLength() {
        var m = PomodoroMachine()
        m.setDuration(45 * 60, at: t0)
        #expect(m.duration == 45 * 60)
        #expect(m.isCustomDuration)
        #expect(m.remaining(at: t0) == 45 * 60)
        #expect(!m.isRunning)
        m.start(at: t0)
        m.pause(at: at(600))
        m.reset()
        #expect(m.remaining(at: at(600)) == 45 * 60)
        m.select(.focus)
        #expect(!m.isCustomDuration)
        #expect(m.remaining(at: t0) == focus)
    }

    @Test("Setting a length while running keeps it running from the new length")
    func customWhileRunning() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.setDuration(10 * 60, at: at(300))
        #expect(m.isRunning)
        #expect(m.remaining(at: at(300)) == 10 * 60)
        #expect(m.completeIfDue(at: at(300 + 10 * 60)) == .focus)
    }

    @Test("Lengths are clamped to 1 minute … 3 hours")
    func clamped() {
        var m = PomodoroMachine()
        m.setDuration(0, at: t0)
        #expect(m.duration == PomodoroMachine.minimumDuration)
        m.setDuration(10 * 3600, at: t0)
        #expect(m.duration == PomodoroMachine.maximumDuration)
    }

    @Test("Adjusting a running timer moves the end and keeps the time already spent")
    func adjustRunning() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.adjust(by: 60, at: at(300))                     // 20 min left → 21
        #expect(m.remaining(at: at(300)) == 21 * 60)
        #expect(m.duration == 26 * 60)
        #expect(m.fractionRemaining(at: at(300)) == 21.0 / 26)
        m.adjust(by: -120, at: at(300))
        #expect(m.remaining(at: at(300)) == 19 * 60)
        #expect(m.isRunning)
    }

    @Test("Adjusting a stopped timer changes its length; a fresh one still says Start")
    func adjustStopped() {
        var m = PomodoroMachine()
        m.adjust(by: 60, at: t0)
        #expect(m.remaining(at: t0) == 26 * 60)
        #expect(m.duration == 26 * 60)
        #expect(!m.isRunning)
        #expect(PomodoroText.toggleTitle(m) == "Start")
    }

    @Test("Taking time off never goes below a minute, or below what's left when that's less")
    func adjustFloor() {
        var m = PomodoroMachine()
        m.start(at: t0)
        m.adjust(by: -60 * 60, at: t0)
        #expect(m.remaining(at: t0) == 60)
        m.adjust(by: -60, at: at(30))                     // 30 s left: unchanged
        #expect(m.remaining(at: at(30)) == 30)
    }

    @Test("The next phase starts at its preset length again")
    func nextPhaseIsPreset() {
        var m = PomodoroMachine()
        m.setDuration(50 * 60, at: t0)
        m.start(at: t0)
        #expect(m.completeIfDue(at: at(50 * 60)) == .focus)
        #expect(m.phase == .shortBreak)
        #expect(m.duration == shortBreak)
        #expect(!m.isCustomDuration)
    }

    @Test("Timers saved before custom lengths decode with the preset length")
    func decodesOldSaves() throws {
        let old = #"{"phase":"shortBreak","pausedRemaining":120,"focusInCycle":2}"#
        let m = try JSONDecoder().decode(PomodoroMachine.self, from: Data(old.utf8))
        #expect(m.duration == shortBreak)
        #expect(m.remaining(at: t0) == 120)
        #expect(m.cyclePosition == 3)
        var custom = PomodoroMachine()
        custom.setDuration(40 * 60, at: t0)
        let roundTrip = try JSONDecoder().decode(PomodoroMachine.self, from: JSONEncoder().encode(custom))
        #expect(roundTrip == custom)
    }
}
