import EventKit
import Foundation
import Observation
import os

/// A reminder as the to-do list needs it (a Sendable copy of `EKReminder`).
struct ReminderSnapshot: Equatable, Sendable {
    let identifier: String
    let title: String
    let isCompleted: Bool
    let isFlagged: Bool
    let createdAt: Date
    let completedAt: Date?
}

/// One Reminders list, for the Settings picker.
struct ReminderList: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
}

/// The to-do list's Reminders list (SPEC §2.2 Tools, synced): reads it, writes adds / checks /
/// deletes to it, and reloads when Reminders changes anywhere (EKEventStoreChanged — iPhone,
/// the Reminders app — no polling). Owned by `TodoStore`.
@MainActor
@Observable
final class RemindersSync {
    enum Status: Equatable {
        case off
        /// Waiting for the owner to answer the permission prompt.
        case asking
        case denied
        case connected(listName: String)
        case failed(String)
    }

    private(set) var status = Status.off
    /// The reminders to show changed.
    @ObservationIgnored var onChange: (([ReminderSnapshot]) -> Void)?

    @ObservationIgnored private let store = EKEventStore()
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var calendar: EKCalendar?
    @ObservationIgnored private var changeObserver: NSObjectProtocol?
    @ObservationIgnored private var fetchGeneration = 0
    @ObservationIgnored private let now: () -> Date

    static let defaultListName = "Notch"
    private enum Keys {
        static let list = "todoRemindersList"
    }

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.now = now
    }

    var isConnected: Bool { if case .connected = status { true } else { false } }

    // MARK: Connecting

    /// Asks for access if needed, then opens (or creates) the list. `ready` runs once connected.
    func connect(ready: @escaping @MainActor () -> Void) {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess, .authorized:
            open(ready: ready)
        case .notDetermined:
            status = .asking
            Task { [weak self] in
                let granted = (try? await self?.store.requestFullAccessToReminders()) ?? false
                guard let self, status == .asking else { return }
                if granted { open(ready: ready) } else { status = .denied }
            }
        default:
            status = .denied
        }
    }

    func disconnect() {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        changeObserver = nil
        calendar = nil
        fetchGeneration += 1
        status = .off
    }

    private func open(ready: @MainActor () -> Void) {
        guard let calendar = findOrCreateList() else { return }
        self.calendar = calendar
        defaults.set(calendar.calendarIdentifier, forKey: Keys.list)
        status = .connected(listName: calendar.title)
        if changeObserver == nil {
            changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
        ready()
        reload()
    }

    /// The chosen list, else one called "Notch", else a new "Notch" list where new reminders go.
    private func findOrCreateList() -> EKCalendar? {
        let lists = store.calendars(for: .reminder)
        if let id = defaults.string(forKey: Keys.list), let saved = lists.first(where: { $0.calendarIdentifier == id }) {
            return saved
        }
        if let named = lists.first(where: { $0.title == Self.defaultListName && $0.allowsContentModifications }) {
            return named
        }
        let list = EKCalendar(for: .reminder, eventStore: store)
        list.title = Self.defaultListName
        guard let source = store.defaultCalendarForNewReminders()?.source ?? store.sources.first(where: { $0.sourceType == .local }) else {
            status = .failed("No Reminders account to add a list to")
            return nil
        }
        list.source = source
        do {
            try store.saveCalendar(list, commit: true)
            return list
        } catch {
            Logger.tools.error("Creating the Reminders list failed: \(error.localizedDescription)")
            status = .failed("Couldn't create the “\(Self.defaultListName)” list")
            return nil
        }
    }

    var lists: [ReminderList] {
        store.calendars(for: .reminder).filter(\.allowsContentModifications)
            .map { ReminderList(id: $0.calendarIdentifier, title: $0.title) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var listID: String? { calendar?.calendarIdentifier }

    func selectList(_ id: String) {
        guard let list = store.calendars(for: .reminder).first(where: { $0.calendarIdentifier == id }) else { return }
        calendar = list
        defaults.set(id, forKey: Keys.list)
        status = .connected(listName: list.title)
        reload()
    }

    // MARK: Reading

    /// Open reminders, plus ones completed today (older completed ones stay in Reminders).
    func reload() {
        guard let calendar else { return }
        fetchGeneration += 1
        let generation = fetchGeneration
        let startOfDay = Calendar.current.startOfDay(for: now())
        let open = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: [calendar])
        let done = store.predicateForCompletedReminders(withCompletionDateStarting: startOfDay, ending: nil, calendars: [calendar])
        Task { [weak self] in
            guard let self else { return }
            async let pending = fetch(open)
            async let completed = fetch(done)
            let all = await pending + completed
            guard generation == fetchGeneration else { return }
            onChange?(all.sorted { $0.createdAt < $1.createdAt })
        }
    }

    private func fetch(_ predicate: NSPredicate) async -> [ReminderSnapshot] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(Self.snapshot))
            }
        }
    }

    private nonisolated static func snapshot(_ reminder: EKReminder) -> ReminderSnapshot {
        ReminderSnapshot(identifier: reminder.calendarItemIdentifier, title: reminder.title ?? "",
                         isCompleted: reminder.isCompleted, isFlagged: reminder.priority == Int(EKReminderPriority.high.rawValue),
                         createdAt: reminder.creationDate ?? .distantPast, completedAt: reminder.completionDate)
    }

    // MARK: Writing

    @discardableResult
    func add(_ title: String, completed: Bool = false, flagged: Bool = false, commit: Bool = true) -> String? {
        guard let calendar else { return nil }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = title
        if flagged { reminder.priority = Int(EKReminderPriority.high.rawValue) }
        reminder.isCompleted = completed
        do {
            try store.save(reminder, commit: commit)
            return reminder.calendarItemIdentifier
        } catch {
            Logger.tools.error("Adding a reminder failed: \(error.localizedDescription)")
            return nil
        }
    }

    func commit() {
        do { try store.commit() } catch { Logger.tools.error("Saving reminders failed: \(error.localizedDescription)") }
    }

    func setCompleted(_ identifier: String, _ completed: Bool) {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return }
        reminder.isCompleted = completed
        do { try store.save(reminder, commit: true) } catch {
            Logger.tools.error("Updating a reminder failed: \(error.localizedDescription)")
        }
    }

    func remove(_ identifier: String) {
        guard let reminder = store.calendarItem(withIdentifier: identifier) as? EKReminder else { return }
        do { try store.remove(reminder, commit: true) } catch {
            Logger.tools.error("Deleting a reminder failed: \(error.localizedDescription)")
        }
    }
}
