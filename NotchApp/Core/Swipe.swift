import AppKit

/// Which way the fingers moved.
enum SwipeDirection: Sendable, Equatable {
    case up, down, left, right
}

/// Turns one two-finger trackpad gesture (a run of scroll events from `.began` to `.ended`)
/// into at most one swipe, once the fingers have travelled `threshold` points along one axis.
/// Momentum after the fingers lift is ignored. Pure — tested.
struct SwipeTracker {
    var threshold: CGFloat
    private var travel = CGPoint.zero
    private var fired = false

    init(threshold: CGFloat = Theme.Size.swipeThreshold) {
        self.threshold = threshold
    }

    /// `invertedFromDevice`: natural scrolling is on (the scroll deltas then follow the fingers).
    mutating func feed(began: Bool, ended: Bool, momentum: Bool, deltaX: CGFloat, deltaY: CGFloat,
                       invertedFromDevice: Bool) -> SwipeDirection? {
        if momentum { return nil }
        if began {
            travel = .zero
            fired = false
        }
        defer { if ended { travel = .zero } }
        guard !fired else { return nil }
        // Positive x = fingers moved right, positive y = fingers moved down.
        let sign: CGFloat = invertedFromDevice ? 1 : -1
        travel.x += deltaX * sign
        travel.y += deltaY * sign
        let horizontal = abs(travel.x) > abs(travel.y)
        let distance = horizontal ? abs(travel.x) : abs(travel.y)
        guard distance >= threshold else { return nil }
        fired = true
        if horizontal { return travel.x > 0 ? .right : .left }
        return travel.y > 0 ? .down : .up
    }

    mutating func feed(_ event: NSEvent) -> SwipeDirection? {
        // Trackpads only: a mouse wheel's discrete clicks aren't swipes.
        guard event.hasPreciseScrollingDeltas else { return nil }
        return feed(began: event.phase.contains(.began), ended: event.phase.contains(.ended) || event.phase.contains(.cancelled),
                    momentum: !event.momentumPhase.isEmpty, deltaX: event.scrollingDeltaX, deltaY: event.scrollingDeltaY,
                    invertedFromDevice: event.isDirectionInvertedFromDevice)
    }
}

/// Trackpad taps for moments that land: a swipe acting, a drag finding its drop zone.
@MainActor
enum Haptics {
    static func tick() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }
}
