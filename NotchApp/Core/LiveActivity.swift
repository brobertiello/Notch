import SwiftUI

/// Something a module wants to show in the closed notch's "ears".
/// Only the highest-priority one is shown; see `ActivityCenter.resolve`.
struct LiveActivity: Identifiable {
    /// Lower raw value = higher priority. Fixed order for v1 (SPEC §1.1).
    enum Kind: Int, Comparable, CaseIterable, Sendable {
        case agentNeedsPermission = 0, meeting, alert, agentDone, device, timer, nowPlaying

        static func < (lhs: Kind, rhs: Kind) -> Bool { lhs.rawValue < rhs.rawValue }

        var displayName: String {
            switch self {
            case .agentNeedsPermission: "Agent needs permission"
            case .meeting: "Meeting starting"
            case .alert: "Low battery, system alerts"
            case .agentDone: "Agent finished"
            case .device: "Charging, AirPods"
            case .timer: "Pomodoro running"
            case .nowPlaying: "Now playing"
            }
        }
    }

    let id: String
    let kind: Kind
    let moduleID: ModuleID
    /// nil = until retracted. `agentDone` uses now + `Theme.Motion.agentDoneDisplay`.
    var expiresAt: Date?
    /// Total closed-notch width while this activity shows (e.g. `Theme.Size.closedWidthMusic`).
    var width: CGFloat
    /// Set by `ActivityCenter.publish`; breaks ties between activities of the same kind
    /// (earliest wins, so permission requests are answered in arrival order).
    var publishedAt: Date = .distantPast
    /// Set by `ActivityCenter.publish`; changes on every publish so a republished activity
    /// (new ear content) is distinguishable from an unchanged one.
    var revision = 0

    var leftEar: AnyView
    var rightEar: AnyView
    /// Content for the hover peek (below the notch line): the activity's quick controls.
    /// nil → the peek shows the time and date instead.
    var peek: AnyView?
    /// A two-finger swipe left or right over the closed notch or peek (now playing: previous /
    /// next). Returns false if it did nothing.
    var onSwipe: (@MainActor (SwipeDirection) -> Bool)?

    func isExpired(at now: Date) -> Bool {
        if let expiresAt { return expiresAt <= now }
        return false
    }
}
