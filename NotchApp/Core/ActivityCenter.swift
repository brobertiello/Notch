import Foundation
import Observation

/// Collects live activities from modules and exposes the one the closed notch should show.
/// Event-driven: recomputes on publish/retract/enable changes, and schedules a single
/// wake-up for the next expiry instead of polling.
@MainActor
@Observable
final class ActivityCenter {
    private(set) var current: LiveActivity?

    /// Modules whose activities may be shown. Kept in sync by `ModuleRegistry`.
    var enabledModules: Set<ModuleID> = Set(ModuleID.allCases) {
        didSet { recompute() }
    }

    @ObservationIgnored private var activities: [String: LiveActivity] = [:]
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var nextRevision = 0
    @ObservationIgnored private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Adds or replaces (by `id`) an activity. Replacing keeps the original publish time.
    func publish(_ activity: LiveActivity) {
        var activity = activity
        let date = now()
        let existing = activities[activity.id].flatMap { $0.isExpired(at: date) ? nil : $0 }
        activity.publishedAt = existing?.publishedAt ?? date
        nextRevision += 1
        activity.revision = nextRevision
        activities[activity.id] = activity
        recompute()
    }

    func retract(id: String) {
        guard activities.removeValue(forKey: id) != nil else { return }
        recompute()
    }

    /// Drops everything a module published (used when the module is disabled).
    func retractAll(from moduleID: ModuleID) {
        let before = activities.count
        activities = activities.filter { $0.value.moduleID != moduleID }
        if activities.count != before { recompute() }
    }

    /// The priority resolver: lowest `kind` among non-expired activities from enabled
    /// modules; ties go to the earliest published.
    static func resolve(_ activities: some Collection<LiveActivity>, enabled: Set<ModuleID>, now: Date) -> LiveActivity? {
        activities
            .filter { enabled.contains($0.moduleID) && !$0.isExpired(at: now) }
            .min { a, b in
                if a.kind != b.kind { return a.kind < b.kind }
                if a.publishedAt != b.publishedAt { return a.publishedAt < b.publishedAt }
                return a.id < b.id
            }
    }

    func recompute() {
        let date = now()
        activities = activities.filter { !$0.value.isExpired(at: date) }
        let next = Self.resolve(activities.values, enabled: enabledModules, now: date)
        // Only notify observers when what's shown actually changes.
        if next?.id != current?.id || next?.revision != current?.revision {
            current = next
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let soonest = activities.values.compactMap(\.expiresAt).min() else { return }
        let delay = max(0, soonest.timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.recompute()
        }
    }
}
