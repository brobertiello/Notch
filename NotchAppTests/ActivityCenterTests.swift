import Foundation
import SwiftUI
import Testing
@testable import Notch

/// Spec: SPEC §1.1 — closed-notch live activities, priority (highest first):
/// agent needs permission > meeting > alert > agent finished (4 s) > device (charger, AirPods)
/// > Pomodoro running > now playing.
/// "Activities from disabled modules are never shown."

// MARK: - Helpers

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)

/// Which module publishes each kind in practice.
private func module(for kind: LiveActivity.Kind) -> ModuleID {
    switch kind {
    case .agentNeedsPermission, .agentDone: .agents
    case .meeting: .home
    case .alert, .device: .system
    case .timer: .tools
    case .nowPlaying: .media
    }
}

/// SPEC §1.1 widths.
private func width(for kind: LiveActivity.Kind) -> CGFloat {
    switch kind {
    case .agentNeedsPermission: 470
    case .agentDone: 400
    case .meeting, .alert, .device: 460
    case .timer: 300
    case .nowPlaying: 290
    }
}

@MainActor
private func makeActivity(
    _ id: String,
    _ kind: LiveActivity.Kind,
    module moduleID: ModuleID? = nil,
    expiresAt: Date? = nil,
    width w: CGFloat? = nil,
    publishedAt: Date = t0
) -> LiveActivity {
    LiveActivity(
        id: id,
        kind: kind,
        moduleID: moduleID ?? module(for: kind),
        expiresAt: expiresAt,
        width: w ?? width(for: kind),
        publishedAt: publishedAt,
        leftEar: AnyView(EmptyView()),
        rightEar: AnyView(EmptyView())
    )
}

/// Mutable clock captured by `ActivityCenter(now:)` — tests advance it instead of sleeping.
@MainActor
final class ActivityCenterTestClock {
    var date: Date
    init(_ date: Date = t0) { self.date = date }
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

private let allModules = Set(ModuleID.allCases)

// MARK: - Pure resolver

@MainActor
@Suite("ActivityCenter.resolve (priority resolver)")
struct ActivityResolverTests {

    @Test("Empty input → nil")
    func empty() {
        #expect(ActivityCenter.resolve([LiveActivity](), enabled: allModules, now: t0) == nil)
    }

    @Test("Kind priority order matches SPEC §1.1")
    func kindOrder() {
        #expect(LiveActivity.Kind.agentNeedsPermission < .agentDone)
        #expect(LiveActivity.Kind.agentDone < .timer)
        #expect(LiveActivity.Kind.timer < .nowPlaying)
        #expect(LiveActivity.Kind.allCases == [.agentNeedsPermission, .meeting, .alert, .agentDone, .device, .timer, .nowPlaying])
    }

    @Test("All four present → agent needs permission wins")
    func allFour() {
        let acts = [
            makeActivity("music", .nowPlaying, publishedAt: t0),
            makeActivity("timer", .timer, publishedAt: t0.addingTimeInterval(1)),
            makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4), publishedAt: t0.addingTimeInterval(2)),
            makeActivity("perm", .agentNeedsPermission, publishedAt: t0.addingTimeInterval(3)),
        ]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0.addingTimeInterval(3))?.id == "perm")
    }

    /// For each kind, publish it together with every lower-priority kind. The lower-priority ones
    /// are published *earlier*, so a resolver that let publish time beat kind would fail.
    @Test("A kind beats every lower-priority kind regardless of publish order", arguments: LiveActivity.Kind.allCases)
    func kindBeatsLowerKinds(winner: LiveActivity.Kind) {
        let lower = LiveActivity.Kind.allCases.filter { $0 > winner }
        var acts = lower.enumerated().map { i, k in
            makeActivity("\(k)", k, publishedAt: t0.addingTimeInterval(Double(i)))
        }
        acts.append(makeActivity("winner", winner, publishedAt: t0.addingTimeInterval(100)))
        let result = ActivityCenter.resolve(acts, enabled: allModules, now: t0)
        #expect(result?.id == "winner")
        #expect(result?.kind == winner)
        // Input order must not matter.
        #expect(ActivityCenter.resolve(acts.reversed(), enabled: allModules, now: t0)?.id == "winner")
    }

    nonisolated static let disabledCases: [(Set<ModuleID>, LiveActivity.Kind?)] = [
        ([.agents], .meeting),
        ([.agents, .home], .alert),
        ([.agents, .home, .system], .timer),
        ([.agents, .home, .system, .tools], .nowPlaying),
        ([.tools], .agentNeedsPermission),
        ([.media], .agentNeedsPermission),
        ([.agents, .home, .system, .tools, .media], nil),
    ]

    @Test("Disabled modules never win", arguments: disabledCases)
    func disabledModules(disabled: Set<ModuleID>, expected: LiveActivity.Kind?) {
        let acts = LiveActivity.Kind.allCases.map { makeActivity("\($0)", $0) }
        let result = ActivityCenter.resolve(acts, enabled: allModules.subtracting(disabled), now: t0)
        #expect(result?.kind == expected)
    }

    @Test("Activity from a disabled module is ignored even if it is the only one")
    func onlyDisabled() {
        let acts = [makeActivity("perm", .agentNeedsPermission)]
        #expect(ActivityCenter.resolve(acts, enabled: allModules.subtracting([.agents]), now: t0) == nil)
        #expect(ActivityCenter.resolve(acts, enabled: [], now: t0) == nil)
    }

    @Test("Expired activities are ignored; expiresAt == now counts as expired")
    func expiry() {
        let done = makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4))
        let timer = makeActivity("timer", .timer)
        let acts = [done, timer]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0)?.id == "done")
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0.addingTimeInterval(3.999))?.id == "done")
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0.addingTimeInterval(4))?.id == "timer")
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0.addingTimeInterval(10))?.id == "timer")
    }

    @Test("Only expired activities → nil")
    func allExpired() {
        let acts = [makeActivity("done", .agentDone, expiresAt: t0)]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0) == nil)
    }

    @Test("nil expiresAt never expires")
    func noExpiry() {
        let acts = [makeActivity("music", .nowPlaying, expiresAt: nil)]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: .distantFuture)?.id == "music")
    }

    @Test("Tie on kind → earliest publishedAt wins", arguments: LiveActivity.Kind.allCases)
    func tieEarliestWins(kind: LiveActivity.Kind) {
        let acts = [
            makeActivity("b-later", kind, publishedAt: t0.addingTimeInterval(5)),
            makeActivity("z-earliest", kind, publishedAt: t0),
            makeActivity("a-latest", kind, publishedAt: t0.addingTimeInterval(9)),
        ]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0)?.id == "z-earliest")
        #expect(ActivityCenter.resolve(acts.reversed(), enabled: allModules, now: t0)?.id == "z-earliest")
    }

    @Test("Full tie (same kind and publishedAt) resolves deterministically regardless of input order")
    func fullTieDeterministic() {
        let acts = [makeActivity("x", .agentNeedsPermission), makeActivity("y", .agentNeedsPermission)]
        let a = ActivityCenter.resolve(acts, enabled: allModules, now: t0)?.id
        let b = ActivityCenter.resolve(acts.reversed(), enabled: allModules, now: t0)?.id
        #expect(a != nil)
        #expect(a == b)
    }

    @Test("Earliest-published expired activity does not win the tie")
    func expiredDoesNotWinTie() {
        let acts = [
            makeActivity("old", .agentDone, expiresAt: t0.addingTimeInterval(1), publishedAt: t0),
            makeActivity("new", .agentDone, expiresAt: t0.addingTimeInterval(10), publishedAt: t0.addingTimeInterval(1)),
        ]
        #expect(ActivityCenter.resolve(acts, enabled: allModules, now: t0.addingTimeInterval(2))?.id == "new")
    }
}

// MARK: - ActivityCenter

@MainActor
@Suite("ActivityCenter")
struct ActivityCenterTests {
    let clock: ActivityCenterTestClock
    let center: ActivityCenter

    init() {
        let clock = ActivityCenterTestClock()
        self.clock = clock
        self.center = ActivityCenter(now: { clock.date })
    }

    @Test("Starts empty")
    func startsEmpty() {
        #expect(center.current == nil)
    }

    @Test("Publish sets current and stamps publishedAt from the clock")
    func publishSetsCurrent() {
        center.publish(makeActivity("music", .nowPlaying, publishedAt: .distantPast))
        #expect(center.current?.id == "music")
        #expect(center.current?.kind == .nowPlaying)
        #expect(center.current?.width == 290)
        #expect(center.current?.publishedAt == t0)
    }

    @Test("Higher priority preempts; retract falls through to the next")
    func preemptAndFallThrough() {
        center.publish(makeActivity("music", .nowPlaying))
        #expect(center.current?.id == "music")

        clock.advance(1)
        center.publish(makeActivity("timer", .timer))
        #expect(center.current?.id == "timer")

        clock.advance(1)
        center.publish(makeActivity("perm", .agentNeedsPermission))
        #expect(center.current?.id == "perm")

        center.retract(id: "perm")
        #expect(center.current?.id == "timer")
        center.retract(id: "timer")
        #expect(center.current?.id == "music")
        center.retract(id: "music")
        #expect(center.current == nil)
    }

    @Test("Lower priority published later does not preempt")
    func lowerPriorityDoesNotPreempt() {
        center.publish(makeActivity("timer", .timer))
        clock.advance(1)
        center.publish(makeActivity("music", .nowPlaying))
        #expect(center.current?.id == "timer")
    }

    @Test("Retracting an unknown id is a no-op")
    func retractUnknown() {
        center.publish(makeActivity("timer", .timer))
        center.retract(id: "nope")
        #expect(center.current?.id == "timer")
    }

    @Test("Retracting a non-current activity keeps current")
    func retractNonCurrent() {
        center.publish(makeActivity("timer", .timer))
        center.publish(makeActivity("music", .nowPlaying))
        center.retract(id: "music")
        #expect(center.current?.id == "timer")
    }

    @Test("Same-kind activities are shown FIFO")
    func fifo() {
        center.publish(makeActivity("p1", .agentNeedsPermission))
        clock.advance(1)
        center.publish(makeActivity("p2", .agentNeedsPermission))
        #expect(center.current?.id == "p1")
        center.retract(id: "p1")
        #expect(center.current?.id == "p2")
    }

    @Test("Republishing the same id keeps its original publishedAt, so FIFO stays stable")
    func republishKeepsPublishedAt() {
        center.publish(makeActivity("p1", .agentNeedsPermission))            // t0
        clock.advance(1)
        center.publish(makeActivity("p2", .agentNeedsPermission))            // t0+1
        #expect(center.current?.id == "p1")

        // Updating p1 later (e.g. new ear content) must not send it to the back of the queue.
        clock.advance(1)
        center.publish(makeActivity("p1", .agentNeedsPermission, width: 471))
        #expect(center.current?.id == "p1")
        #expect(center.current?.publishedAt == t0)
        #expect(center.current?.width == 471) // content was replaced

        // Updating p2 must not let it jump ahead either.
        clock.advance(1)
        center.publish(makeActivity("p2", .agentNeedsPermission, width: 472))
        #expect(center.current?.id == "p1")

        center.retract(id: "p1")
        #expect(center.current?.id == "p2")
        #expect(center.current?.publishedAt == t0.addingTimeInterval(1))
        #expect(center.current?.width == 472)
    }

    @Test("Republishing after retract gets a fresh publishedAt")
    func republishAfterRetract() {
        center.publish(makeActivity("p1", .agentNeedsPermission))
        clock.advance(1)
        center.publish(makeActivity("p2", .agentNeedsPermission))
        center.retract(id: "p1")
        clock.advance(1)
        center.publish(makeActivity("p1", .agentNeedsPermission))
        #expect(center.current?.id == "p2")
    }

    @Test("retractAll(from:) drops only that module's activities")
    func retractAllFromModule() {
        center.publish(makeActivity("perm", .agentNeedsPermission))
        center.publish(makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4)))
        center.publish(makeActivity("timer", .timer))
        center.publish(makeActivity("music", .nowPlaying))
        #expect(center.current?.id == "perm")

        center.retractAll(from: .agents)
        #expect(center.current?.id == "timer")

        // Re-enabling / toggling doesn't bring retracted activities back.
        center.enabledModules = allModules
        #expect(center.current?.id == "timer")

        center.retractAll(from: .web) // nothing published → no change
        #expect(center.current?.id == "timer")

        center.retractAll(from: .tools)
        #expect(center.current?.id == "music")
        center.retractAll(from: .media)
        #expect(center.current == nil)
    }

    @Test("Disabling a module hides its activities; re-enabling restores them")
    func enabledModulesToggle() {
        center.publish(makeActivity("perm", .agentNeedsPermission))
        center.publish(makeActivity("timer", .timer))
        center.publish(makeActivity("music", .nowPlaying))
        #expect(center.current?.id == "perm")

        center.enabledModules.remove(.agents)
        #expect(center.current?.id == "timer")
        center.enabledModules.remove(.tools)
        #expect(center.current?.id == "music")
        center.enabledModules.remove(.media)
        #expect(center.current == nil)

        center.enabledModules.insert(.media)
        #expect(center.current?.id == "music")
        center.enabledModules.insert(.agents)
        #expect(center.current?.id == "perm")
    }

    @Test("Publishing from a disabled module does not change current")
    func publishFromDisabledModule() {
        center.enabledModules = allModules.subtracting([.agents])
        center.publish(makeActivity("music", .nowPlaying))
        center.publish(makeActivity("perm", .agentNeedsPermission))
        #expect(center.current?.id == "music")
    }

    @Test("Agent done shows for 4 s, then falls through to the timer")
    func agentDoneExpires() {
        center.publish(makeActivity("timer", .timer))
        center.publish(makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4)))
        #expect(center.current?.id == "done")

        clock.advance(3.9)
        center.recompute()
        #expect(center.current?.id == "done")

        clock.advance(0.1) // exactly t0 + 4 → expired
        center.recompute()
        #expect(center.current?.id == "timer")

        // Expired activities are gone for good, even if the clock were to go back.
        clock.date = t0
        center.recompute()
        #expect(center.current?.id == "timer")
    }

    @Test("Agent done with nothing underneath clears to idle")
    func agentDoneExpiresToIdle() {
        center.publish(makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4)))
        #expect(center.current?.id == "done")
        clock.advance(4)
        center.recompute()
        #expect(center.current == nil)
    }

    @Test("A second agent done refreshes the expiry but keeps its place")
    func agentDoneRefresh() {
        center.publish(makeActivity("done", .agentDone, expiresAt: t0.addingTimeInterval(4)))
        clock.advance(3)
        center.publish(makeActivity("done", .agentDone, expiresAt: clock.date.addingTimeInterval(4))) // t0+7
        clock.advance(2) // t0+5: past the first expiry, before the second
        center.recompute()
        #expect(center.current?.id == "done")
        clock.advance(2) // t0+7
        center.recompute()
        #expect(center.current == nil)
    }

    @Test("Publishing an already-expired activity shows nothing")
    func publishAlreadyExpired() {
        center.publish(makeActivity("done", .agentDone, expiresAt: t0))
        #expect(center.current == nil)
        center.publish(makeActivity("music", .nowPlaying))
        #expect(center.current?.id == "music")
    }
}
