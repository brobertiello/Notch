import Foundation
import Observation
import os

struct TodoItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var text: String
    var done: Bool
    var favorite: Bool
    let createdAt: Date
    var completedAt: Date?
}

/// To-do list (SPEC §2.2 Tools). Kept in a Reminders list while synced (so it's on the
/// owner's iPhone too), else as JSON in Application Support. The first connection moves the
/// local items into Reminders once.
@MainActor
@Observable
final class TodoStore {
    /// In creation order (oldest first), as the prototype lists them.
    private(set) var items: [TodoItem] = []

    var doneCount: Int { items.filter(\.done).count }

    /// Keep the list in Reminders instead of the local file.
    var syncsWithReminders: Bool {
        didSet {
            guard syncsWithReminders != oldValue else { return }
            defaults.set(syncsWithReminders, forKey: Self.syncKey)
            guard isStarted else { return }
            if syncsWithReminders { connectReminders() } else { disconnectReminders() }
        }
    }
    let reminders: RemindersSync

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isStarted = false
    /// Item ↔ reminder, so items keep their identity across reloads.
    @ObservationIgnored private var reminderIDs: [UUID: String] = [:]
    @ObservationIgnored private var itemIDs: [String: UUID] = [:]

    static let syncKey = "todoSyncsWithReminders"
    private static let migratedKey = "todoMigratedToReminders"

    init(directory: URL, now: @escaping () -> Date = Date.init, defaults: UserDefaults = .standard,
         syncsWithReminders: Bool = false) {
        fileURL = directory.appendingPathComponent("todos.json")
        self.now = now
        self.defaults = defaults
        self.syncsWithReminders = syncsWithReminders
        reminders = RemindersSync(defaults: defaults, now: now)
    }

    /// `~/Library/Application Support/Notch`
    static func defaultDirectory() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Notch", isDirectory: true)
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        loadLocal()
        if syncsWithReminders { connectReminders() }
    }

    private func loadLocal() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            items = try JSONDecoder.shelf.decode([TodoItem].self, from: Data(contentsOf: fileURL))
        } catch {
            // Unreadable (corrupt, or a read error): keep it aside rather than overwriting it on
            // the next save. The UUID keeps a second unreadable file from clobbering the first.
            Logger.tools.error("todos.json unreadable: \(error.localizedDescription); keeping a copy")
            let aside = fileURL.appendingPathExtension("unreadable-\(Int(now().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))")
            try? FileManager.default.moveItem(at: fileURL, to: aside)
        }
    }

    func stop() {
        isStarted = false
        reminders.disconnect()
    }

    // MARK: Reminders

    private func connectReminders() {
        reminders.onChange = { [weak self] snapshots in self?.apply(snapshots) }
        reminders.connect { [weak self] in self?.migrateToReminders() }
    }

    private func disconnectReminders() {
        reminders.disconnect()
        reminderIDs = [:]
        itemIDs = [:]
        items = []
        loadLocal()
    }

    /// Once: the local list moves into Reminders; the file is kept aside as a backup.
    private func migrateToReminders() {
        guard !defaults.bool(forKey: Self.migratedKey) else { return }
        defaults.set(true, forKey: Self.migratedKey)
        guard !items.isEmpty else { return }
        for item in items { reminders.add(item.text, completed: item.done, flagged: item.favorite, commit: false) }
        reminders.commit()
        try? FileManager.default.moveItem(at: fileURL, to: fileURL.appendingPathExtension("moved-to-reminders"))
    }

    private func apply(_ snapshots: [ReminderSnapshot]) {
        guard isStarted, reminders.isConnected else { return }
        var reminderIDs: [UUID: String] = [:]
        items = snapshots.map { reminder in
            let id = itemIDs[reminder.identifier] ?? UUID()
            itemIDs[reminder.identifier] = id
            reminderIDs[id] = reminder.identifier
            return TodoItem(id: id, text: reminder.title, done: reminder.isCompleted, favorite: reminder.isFlagged,
                            createdAt: reminder.createdAt, completedAt: reminder.completedAt)
        }
        self.reminderIDs = reminderIDs
    }

    /// Ignores blank text. Returns the new item.
    @discardableResult
    func add(_ text: String) -> TodoItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isStarted, !trimmed.isEmpty else { return nil }
        let item = TodoItem(id: UUID(), text: trimmed, done: false, favorite: false, createdAt: now(), completedAt: nil)
        if reminders.isConnected {
            guard let reminderID = reminders.add(trimmed) else { return nil }
            reminderIDs[item.id] = reminderID
            itemIDs[reminderID] = item.id
        }
        items.append(item)
        save()
        return item
    }

    func toggle(_ id: UUID) {
        guard isStarted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].done.toggle()
        items[index].completedAt = items[index].done ? now() : nil
        if reminders.isConnected, let reminderID = reminderIDs[id] { reminders.setCompleted(reminderID, items[index].done) }
        save()
    }

    func remove(_ id: UUID) {
        guard isStarted else { return }
        if reminders.isConnected, let reminderID = reminderIDs[id] { reminders.remove(reminderID) }
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
        // Synced: Reminders has it.
        guard !reminders.isConnected else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder.shelf.encode(items).write(to: fileURL, options: .atomic)
        } catch {
            Logger.tools.error("Saving todos failed: \(error.localizedDescription)")
        }
    }
}

extension Logger {
    static let tools = Logger(subsystem: "com.brobertiello.notch", category: "tools")
}
