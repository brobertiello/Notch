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

/// To-do list (SPEC §2.2 Tools), persisted as JSON in Application Support.
@MainActor
@Observable
final class TodoStore {
    /// In creation order (oldest first), as the prototype lists them.
    private(set) var items: [TodoItem] = []

    var doneCount: Int { items.filter(\.done).count }

    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isStarted = false

    init(directory: URL, now: @escaping () -> Date = Date.init) {
        fileURL = directory.appendingPathComponent("todos.json")
        self.now = now
    }

    /// `~/Library/Application Support/Notch`
    static func defaultDirectory() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Notch", isDirectory: true)
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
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
    }

    /// Ignores blank text. Returns the new item.
    @discardableResult
    func add(_ text: String) -> TodoItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isStarted, !trimmed.isEmpty else { return nil }
        let item = TodoItem(id: UUID(), text: trimmed, done: false, favorite: false, createdAt: now(), completedAt: nil)
        items.append(item)
        save()
        return item
    }

    func toggle(_ id: UUID) {
        guard isStarted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].done.toggle()
        items[index].completedAt = items[index].done ? now() : nil
        save()
    }

    func remove(_ id: UUID) {
        guard isStarted else { return }
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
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
