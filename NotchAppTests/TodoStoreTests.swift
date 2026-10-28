import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Tools › "To-do" — checklist with done count and an add-task field.
/// ARCHITECTURE §5 "To-do": `TodoItem { id, text, done, favorite, createdAt, completedAt }`,
/// kept in Application Support (`<dir>/todos.json`).

// MARK: - Helpers

/// Whole seconds, so dates survive the seconds-since-1970 JSON round trip exactly.
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

/// A fresh temporary directory per test, removed when the test's suite instance goes away.
private final class Sandbox: Sendable {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("TodoStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// The store's directory (not created up front; the first save must create it).
    var dir: URL { root.appendingPathComponent("Notch", isDirectory: true) }
    var todosFile: URL { dir.appendingPathComponent("todos.json") }

    func entries() -> Set<String> {
        Set((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
    }

    func stored() throws -> [TodoItem] {
        try JSONDecoder.shelf.decode([TodoItem].self, from: Data(contentsOf: todosFile))
    }

    func writeTodosFile(_ contents: String) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: todosFile)
    }
}

/// Mutable clock captured by `TodoStore(now:)`.
@MainActor
private final class TodoTestClock {
    var date: Date
    init(_ date: Date = t0) { self.date = date }
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
private func makeStore(_ sandbox: Sandbox, clock: TodoTestClock = TodoTestClock()) -> TodoStore {
    TodoStore(directory: sandbox.dir, now: { clock.date })
}

// MARK: - Tests

@Suite("TodoStore")
@MainActor
struct TodoStoreTests {

    @Test("Starts empty without a file, and starting doesn't write one")
    func startsEmpty() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        #expect(store.items.isEmpty)
        #expect(store.doneCount == 0)
        #expect(!FileManager.default.fileExists(atPath: sandbox.todosFile.path))
    }

    @Test("add trims, appends in creation order, and fills in the new item")
    func addTrimsAndAppends() throws {
        let sandbox = try Sandbox()
        let clock = TodoTestClock()
        let store = makeStore(sandbox, clock: clock)
        store.start()

        let first = try #require(store.add("  Buy milk \n"))
        clock.advance(60)
        let second = try #require(store.add("\tCall the dentist"))

        #expect(first.text == "Buy milk")
        #expect(second.text == "Call the dentist")
        #expect(store.items.map(\.text) == ["Buy milk", "Call the dentist"])
        #expect(store.items.map(\.id) == [first.id, second.id])
        #expect(first.id != second.id)
        #expect(first.done == false)
        #expect(first.favorite == false)
        #expect(first.completedAt == nil)
        #expect(first.createdAt == t0)
        #expect(second.createdAt == t0.addingTimeInterval(60))
    }

    @Test("Inner whitespace is kept; only the ends are trimmed")
    func keepsInnerWhitespace() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        #expect(store.add(" Pack  bags\nand  go ")?.text == "Pack  bags\nand  go")
    }

    @Test("Blank or whitespace-only text is ignored and nothing is saved", arguments: [
        "", " ", "   ", "\n", "\t\n  \r\n", "\u{00A0}\u{2003}",
    ])
    func blankIgnored(text: String) throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        #expect(store.add(text) == nil)
        #expect(store.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: sandbox.todosFile.path))
    }

    @Test("add is ignored before start() and after stop()")
    func addIgnoredWhenNotStarted() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)

        #expect(store.add("Too early") == nil)
        #expect(store.items.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: sandbox.todosFile.path))

        store.start()
        let kept = try #require(store.add("On time"))
        store.stop()

        #expect(store.add("Too late") == nil)
        store.toggle(kept.id)
        store.remove(kept.id)
        #expect(store.items.map(\.text) == ["On time"])
        #expect(store.items.first?.done == false)
        #expect(try sandbox.stored().map(\.text) == ["On time"])
    }

    @Test("toggle sets done + completedAt; toggling again clears both")
    func toggleTwice() throws {
        let sandbox = try Sandbox()
        let clock = TodoTestClock()
        let store = makeStore(sandbox, clock: clock)
        store.start()
        let item = try #require(store.add("Write tests"))
        store.add("Something else")

        clock.advance(90)
        store.toggle(item.id)
        #expect(store.items[0].done)
        #expect(store.items[0].completedAt == t0.addingTimeInterval(90))
        #expect(store.items[0].createdAt == t0)
        #expect(store.items[1].done == false)
        #expect(store.doneCount == 1)
        #expect(try sandbox.stored()[0].completedAt == t0.addingTimeInterval(90))

        clock.advance(30)
        store.toggle(item.id)
        #expect(store.items[0].done == false)
        #expect(store.items[0].completedAt == nil)
        #expect(store.doneCount == 0)
        #expect(try sandbox.stored()[0].completedAt == nil)
        #expect(try sandbox.stored()[0].done == false)
    }

    @Test("Completing again after un-completing records the new time")
    func recompleteUpdatesTime() throws {
        let sandbox = try Sandbox()
        let clock = TodoTestClock()
        let store = makeStore(sandbox, clock: clock)
        store.start()
        let item = try #require(store.add("Water plants"))
        store.toggle(item.id)
        store.toggle(item.id)
        clock.advance(3_600)
        store.toggle(item.id)
        #expect(store.items[0].completedAt == t0.addingTimeInterval(3_600))
    }

    @Test("doneCount counts completed items")
    func doneCount() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        let items = ["a", "b", "c", "d"].compactMap { store.add($0) }
        store.toggle(items[0].id)
        store.toggle(items[2].id)
        store.toggle(items[3].id)
        #expect(store.doneCount == 3)
        store.remove(items[2].id)
        #expect(store.doneCount == 2)
    }

    @Test("toggle and remove of an unknown id change nothing")
    func unknownIDs() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        store.add("Only one")
        let before = store.items
        store.toggle(UUID())
        store.remove(UUID())
        #expect(store.items == before)
    }

    @Test("remove deletes just that item and persists it")
    func remove() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        let a = try #require(store.add("a"))
        let b = try #require(store.add("b"))
        let c = try #require(store.add("c"))

        store.remove(b.id)
        #expect(store.items.map(\.id) == [a.id, c.id])
        #expect(try sandbox.stored().map(\.id) == [a.id, c.id])

        store.remove(a.id)
        store.remove(c.id)
        #expect(store.items.isEmpty)
        #expect(try sandbox.stored().isEmpty)
    }

    @Test("Saves to <dir>/todos.json, creating the directory")
    func savesFile() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        #expect(!FileManager.default.fileExists(atPath: sandbox.dir.path))
        store.add("Persist me")
        #expect(sandbox.entries() == ["todos.json"])
        #expect(try sandbox.stored() == store.items)
    }

    @Test("Items survive a new store on the same directory")
    func persistsAcrossStores() throws {
        let sandbox = try Sandbox()
        let clock = TodoTestClock()
        let store = makeStore(sandbox, clock: clock)
        store.start()
        store.add("one")
        clock.advance(10)
        let two = try #require(store.add("two"))
        clock.advance(10)
        store.add("three")
        clock.advance(10)
        store.toggle(two.id)
        store.stop()

        let reopened = makeStore(sandbox, clock: TodoTestClock(t0.addingTimeInterval(86_400)))
        #expect(reopened.items.isEmpty) // nothing until start()
        reopened.start()
        #expect(reopened.items == store.items)
        #expect(reopened.items.map(\.text) == ["one", "two", "three"])
        #expect(reopened.items[1].completedAt == t0.addingTimeInterval(30))
        #expect(reopened.doneCount == 1)

        // …and keeps working on top of what it loaded.
        reopened.add("four")
        #expect(try sandbox.stored().map(\.text) == ["one", "two", "three", "four"])
    }

    @Test("start() twice doesn't reload or duplicate; stop() then start() reloads the same items")
    func restart() throws {
        let sandbox = try Sandbox()
        let store = makeStore(sandbox)
        store.start()
        store.add("x")
        store.add("y")
        store.start()
        #expect(store.items.map(\.text) == ["x", "y"])
        let before = store.items
        store.stop()
        store.start()
        #expect(store.items == before)
    }

    @Test("An unreadable todos.json is moved aside, not overwritten, and the store starts empty", arguments: [
        "this is not json",
        "",
        "{\"text\": \"an object, not a list\"}",
        "[{\"id\": \"not-a-uuid\", \"text\": \"x\"}]",
    ])
    func corruptFileMovedAside(contents: String) throws {
        let sandbox = try Sandbox()
        try sandbox.writeTodosFile(contents)
        let store = makeStore(sandbox)
        store.start()

        #expect(store.items.isEmpty)
        // Moved aside under a unique name (timestamp + random suffix), never overwritten.
        let prefix = "todos.json.unreadable-\(Int(t0.timeIntervalSince1970))-"
        let aside = try #require(sandbox.entries().first { $0.hasPrefix(prefix) })
        #expect(sandbox.entries() == [aside])
        #expect(try String(contentsOf: sandbox.dir.appendingPathComponent(aside), encoding: .utf8) == contents)

        // The next save writes a fresh file next to the kept copy.
        store.add("Fresh start")
        #expect(sandbox.entries() == ["todos.json", aside])
        #expect(try sandbox.stored().map(\.text) == ["Fresh start"])
        #expect(try String(contentsOf: sandbox.dir.appendingPathComponent(aside), encoding: .utf8) == contents)
    }

    @Test("Reads a file written with ISO 8601 dates (older format)")
    func readsISODates() throws {
        let sandbox = try Sandbox()
        let id = UUID()
        try sandbox.writeTodosFile("""
        [{"id": "\(id.uuidString)", "text": "Legacy", "done": true, "favorite": true,
          "createdAt": "2027-01-15T08:00:00Z", "completedAt": "2027-01-15T09:30:00Z"}]
        """)
        let store = makeStore(sandbox)
        store.start()
        let item = try #require(store.items.first)
        #expect(item.id == id)
        #expect(item.text == "Legacy")
        #expect(item.done)
        #expect(item.favorite)
        #expect(item.createdAt == ISO8601DateFormatter().date(from: "2027-01-15T08:00:00Z"))
        #expect(item.completedAt == item.createdAt.addingTimeInterval(5_400))
    }
}

@Suite("TodoStore unreadable files don't clobber each other")
@MainActor
struct TodoStoreSecondUnreadableTests {
    @Test("A second unreadable file is kept next to the first")
    func twoUnreadable() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TodoStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fixed = Date(timeIntervalSince1970: 1_800_000_000)
        let file = dir.appendingPathComponent("todos.json")

        try Data("garbage-1".utf8).write(to: file)
        TodoStore(directory: dir, now: { fixed }).start()
        try Data("garbage-2".utf8).write(to: file)
        let second = TodoStore(directory: dir, now: { fixed })
        second.start()
        second.add("x")

        let asides = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.contains("unreadable") }
        #expect(asides.count == 2)
        let contents = try Set(asides.map { try String(contentsOf: dir.appendingPathComponent($0), encoding: .utf8) })
        #expect(contents == ["garbage-1", "garbage-2"])
    }
}
