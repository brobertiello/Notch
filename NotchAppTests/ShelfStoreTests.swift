import Foundation
import Testing
import UniformTypeIdentifiers
@testable import Notch

/// Spec: SPEC §2.2 "Shelf" — dropped files are kept (copied) on the shelf, shown as tiles with a
/// type badge and size, removable one by one or all at once, and expire after 1 day (configurable).
/// BUILD_PLAN M4 "done when": shelf items survive an app restart.

// MARK: - Helpers

private let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let day: TimeInterval = 86_400

/// A fresh temporary directory per test, removed when the test's suite instance goes away.
private final class Sandbox: Sendable {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShelfStoreTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// Where the store keeps its copies (not created up front; `start()` must create it).
    var shelf: URL { root.appendingPathComponent("Shelf", isDirectory: true) }

    /// A source file outside the shelf.
    @discardableResult
    func file(_ name: String, _ contents: String = "hello", in folder: URL? = nil) throws -> URL {
        let parent = folder ?? root.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// A source folder: `<name>/a.txt` (3 B), `<name>/sub/b.bin` (10 B), `<name>/sub/deeper/c` (7 B) = 20 B.
    func folder(_ name: String) throws -> URL {
        let top = root.appendingPathComponent("Sources", isDirectory: true).appendingPathComponent(name, isDirectory: true)
        let sub = top.appendingPathComponent("sub", isDirectory: true)
        let deeper = sub.appendingPathComponent("deeper", isDirectory: true)
        try file("a.txt", "abc", in: top)
        try file("b.bin", "0123456789", in: sub)
        try file("c", "seven!!", in: deeper)
        return top
    }

    /// A path that doesn't exist.
    var missing: URL { root.appendingPathComponent("Sources/does-not-exist.txt") }

    /// Entries in the shelf directory other than the index.
    func shelfEntries() -> Set<String> {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? []
        return Set(names).subtracting(["index.json"])
    }

    func storedIndex() throws -> [ShelfItem] {
        let data = try Data(contentsOf: shelf.appendingPathComponent("index.json"))
        return try JSONDecoder.shelf.decode([ShelfItem].self, from: data)
    }
}

private func makeItem(
    _ fileName: String = "photo.png",
    addedAt: Date = t0,
    byteSize: Int64 = 2_100_000,
    isDirectory: Bool = false
) -> ShelfItem {
    ShelfItem(id: UUID(), fileName: fileName, addedAt: addedAt, byteSize: byteSize, isDirectory: isDirectory)
}

/// Mutable clock captured by `ShelfStore(now:)` — tests move it instead of waiting a day.
@MainActor
private final class ShelfTestClock {
    var date: Date
    init(_ date: Date = t0) { self.date = date }
}

/// Polls `condition` every 10 ms until it holds or `timeout` passes (`add` finishes asynchronously).
@MainActor
private func waitUntil(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        if clock.now >= deadline { return false }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return true
}

// MARK: - ShelfItem

@Suite("ShelfItem")
struct ShelfItemTests {

    @Test("Badge is the uppercased extension", arguments: [
        ("photo.PNG", "PNG"),
        ("report.pdf", "PDF"),
        ("archive.tar.gz", "GZ"),
        ("Makefile", "FILE"),
        (".hidden", "FILE"),
    ])
    func badge(fileName: String, expected: String) {
        #expect(makeItem(fileName).badge == expected)
    }

    @Test("A folder's badge is FOLDER, even with a dot in its name")
    func folderBadge() {
        #expect(makeItem("Project", isDirectory: true).badge == "FOLDER")
        #expect(makeItem("My.app", isDirectory: true).badge == "FOLDER")
    }

    @Test("Content type follows the extension; folders are .folder")
    func contentType() {
        #expect(makeItem("photo.PNG").contentType == .png)
        #expect(makeItem("Project", isDirectory: true).contentType == .folder)
    }

    @Test("expiresAt is addedAt + lifetime")
    func expiresAt() {
        let item = makeItem(addedAt: t0)
        #expect(item.expiresAt(after: day) == t0.addingTimeInterval(day))
        #expect(item.expiresAt(after: 0) == t0)
    }

    @Test("formattedSize is non-empty and mentions a unit", arguments: [Int64(0), 340_000, 2_100_000, 5_000_000_000])
    func formattedSize(bytes: Int64) {
        let text = makeItem(byteSize: bytes).formattedSize
        #expect(!text.isEmpty)
        #expect(text.range(of: "B", options: .caseInsensitive) != nil || text.lowercased().contains("zero"))
    }

    @Test("Codable round-trip with the shelf coders keeps every field")
    func codableRoundTrip() throws {
        let items = [
            makeItem("Résumé final.pdf", addedAt: t0, byteSize: 12_345),
            makeItem("Project", addedAt: t0.addingTimeInterval(60), byteSize: 20, isDirectory: true),
        ]
        let data = try JSONEncoder.shelf.encode(items)
        #expect(try JSONDecoder.shelf.decode([ShelfItem].self, from: data) == items)
        // Default coders too (no date strategy dependency for in-memory use).
        let plain = try JSONEncoder().encode(items)
        #expect(try JSONDecoder().decode([ShelfItem].self, from: plain) == items)
    }
}

// MARK: - partitionExpired

@Suite("ShelfStore.partitionExpired")
struct PartitionExpiredTests {

    @Test("An item expiring exactly now counts as expired; one a second later is kept")
    func boundary() {
        let atBoundary = makeItem("old.txt", addedAt: t0)
        let justInside = makeItem("new.txt", addedAt: t0.addingTimeInterval(1))
        let (kept, expired) = ShelfStore.partitionExpired([atBoundary, justInside], lifetime: day, now: t0.addingTimeInterval(day))
        #expect(kept == [justInside])
        #expect(expired == [atBoundary])
    }

    @Test("Nothing expired keeps everything")
    func allKept() {
        let items = (0..<3).map { makeItem("f\($0)", addedAt: t0.addingTimeInterval(Double($0))) }
        let (kept, expired) = ShelfStore.partitionExpired(items, lifetime: day, now: t0)
        #expect(kept == items)
        #expect(expired.isEmpty)
    }

    @Test("Everything past its lifetime expires")
    func allExpired() {
        let items = (0..<3).map { makeItem("f\($0)", addedAt: t0.addingTimeInterval(Double($0))) }
        let (kept, expired) = ShelfStore.partitionExpired(items, lifetime: day, now: t0.addingTimeInterval(2 * day))
        #expect(kept.isEmpty)
        #expect(expired == items)
    }

    @Test("Empty input gives empty halves")
    func empty() {
        let (kept, expired) = ShelfStore.partitionExpired([], lifetime: day, now: t0)
        #expect(kept.isEmpty && expired.isEmpty)
    }

    @Test("Both halves keep the input order")
    func orderPreserved() {
        // Newest first, interleaving expired and kept items.
        let a = makeItem("a", addedAt: t0.addingTimeInterval(400)) // kept
        let b = makeItem("b", addedAt: t0.addingTimeInterval(100)) // expired
        let c = makeItem("c", addedAt: t0.addingTimeInterval(300)) // kept
        let d = makeItem("d", addedAt: t0)                          // expired
        let (kept, expired) = ShelfStore.partitionExpired([a, b, c, d], lifetime: 100, now: t0.addingTimeInterval(250))
        #expect(kept == [a, c])
        #expect(expired == [b, d])
    }
}

// MARK: - copy / fileURL / byteSize

@Suite("ShelfStore file helpers")
struct ShelfFileHelperTests {
    private let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    @Test("fileURL is <directory>/<id>/<fileName>")
    func fileURLLayout() {
        let item = makeItem("photo.png")
        let url = ShelfStore.fileURL(for: item, in: sandbox.shelf)
        #expect(url.lastPathComponent == "photo.png")
        #expect(url.deletingLastPathComponent().lastPathComponent == item.id.uuidString)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL == sandbox.shelf.standardizedFileURL)
    }

    @Test("A file is copied byte-identical to <dir>/<id>/<name>")
    func copiesFile() throws {
        let source = try sandbox.file("notes.txt", "The quick brown fox")
        let (items, failures) = ShelfStore.copy([source], into: sandbox.shelf, addedAt: t0)
        #expect(failures == 0)
        let item = try #require(items.first)
        #expect(items.count == 1)
        #expect(item.fileName == "notes.txt")
        #expect(item.addedAt == t0)
        #expect(!item.isDirectory)
        #expect(item.byteSize == 19)
        let copy = ShelfStore.fileURL(for: item, in: sandbox.shelf)
        #expect(try Data(contentsOf: copy) == Data(contentsOf: source))
        #expect(sandbox.shelfEntries() == [item.id.uuidString])
        // The original is untouched.
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test("A folder is copied recursively and its size summed")
    func copiesFolder() throws {
        let source = try sandbox.folder("Project")
        let (items, failures) = ShelfStore.copy([source], into: sandbox.shelf, addedAt: t0)
        #expect(failures == 0)
        let item = try #require(items.first)
        #expect(item.isDirectory)
        #expect(item.fileName == "Project")
        #expect(item.badge == "FOLDER")
        #expect(item.byteSize == 20)
        let copy = ShelfStore.fileURL(for: item, in: sandbox.shelf)
        #expect(try String(contentsOf: copy.appendingPathComponent("a.txt"), encoding: .utf8) == "abc")
        #expect(try String(contentsOf: copy.appendingPathComponent("sub/b.bin"), encoding: .utf8) == "0123456789")
        #expect(try String(contentsOf: copy.appendingPathComponent("sub/deeper/c"), encoding: .utf8) == "seven!!")
    }

    @Test("A missing source is a failure and leaves no folder behind")
    func missingSource() throws {
        let (items, failures) = ShelfStore.copy([sandbox.missing], into: sandbox.shelf, addedAt: t0)
        #expect(items.isEmpty)
        #expect(failures == 1)
        #expect(sandbox.shelfEntries().isEmpty)
    }

    @Test("Failures don't stop the rest; results keep the given order with distinct ids")
    func mixedSources() throws {
        let a = try sandbox.file("a.txt", "a")
        let b = try sandbox.file("b.txt", "bb")
        let (items, failures) = ShelfStore.copy([a, sandbox.missing, b, sandbox.missing], into: sandbox.shelf, addedAt: t0)
        #expect(failures == 2)
        #expect(items.map(\.fileName) == ["a.txt", "b.txt"])
        #expect(Set(items.map(\.id)).count == 2)
        #expect(sandbox.shelfEntries() == Set(items.map(\.id.uuidString)))
    }

    @Test("The same file dropped twice becomes two separate copies")
    func duplicateNames() throws {
        let a = try sandbox.file("same.txt", "x")
        let (items, failures) = ShelfStore.copy([a, a], into: sandbox.shelf, addedAt: t0)
        #expect(failures == 0)
        #expect(items.count == 2)
        #expect(items[0].id != items[1].id)
        for item in items {
            #expect(FileManager.default.fileExists(atPath: ShelfStore.fileURL(for: item, in: sandbox.shelf).path))
        }
    }

    @Test("Names with spaces and Unicode survive the copy", arguments: [
        "Résumé final 2026.pdf",
        "日本語 ファイル.txt",
        "party 🎉 plan.md",
        "  leading and trailing  .txt",
    ])
    func unicodeNames(name: String) throws {
        let source = try sandbox.file(name, "content")
        let (items, failures) = ShelfStore.copy([source], into: sandbox.shelf, addedAt: t0)
        #expect(failures == 0)
        let item = try #require(items.first)
        #expect(item.fileName == name)
        let copy = ShelfStore.fileURL(for: item, in: sandbox.shelf)
        #expect(try String(contentsOf: copy, encoding: .utf8) == "content")
    }

    @Test("excludingShelfFiles drops paths inside the shelf, keeps the rest in order")
    func excludingShelfFiles() {
        let shelf = sandbox.shelf
        let inside = shelf.appendingPathComponent("\(UUID().uuidString)/a.txt")
        let insideFolder = shelf.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let viaDotDot = shelf.appendingPathComponent("x/../\(UUID().uuidString)/b.txt") // standardized first
        let outside1 = sandbox.root.appendingPathComponent("Sources/one.txt")
        let sibling = sandbox.root.appendingPathComponent("Shelf2/two.txt") // same prefix, different folder
        let outside2 = sandbox.root.appendingPathComponent("Sources/three.txt")
        let result = ShelfStore.excludingShelfFiles(
            [outside1, inside, sibling, insideFolder, viaDotDot, outside2], directory: shelf)
        #expect(result == [outside1, sibling, outside2])
    }

    @Test("byteSize of a file is its length")
    func byteSizeOfFile() throws {
        let url = try sandbox.file("blob.bin", String(repeating: "x", count: 1_234))
        #expect(ShelfStore.byteSize(of: url) == 1_234)
    }

    @Test("byteSize of a nested folder sums every file")
    func byteSizeOfFolder() throws {
        let url = try sandbox.folder("Nested")
        #expect(ShelfStore.byteSize(of: url) == 20)
    }

    @Test("byteSize of an empty folder or a missing path is 0")
    func byteSizeEdgeCases() throws {
        let empty = sandbox.root.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(ShelfStore.byteSize(of: empty) == 0)
        #expect(ShelfStore.byteSize(of: sandbox.missing) == 0)
    }
}

// MARK: - Store lifecycle

@Suite("ShelfStore lifecycle")
@MainActor
struct ShelfStoreLifecycleTests {
    private let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    private func makeStore(lifetime: TimeInterval = day, clock: ShelfTestClock? = nil) -> ShelfStore {
        let clock = clock ?? ShelfTestClock()
        return ShelfStore(directory: sandbox.shelf, lifetime: lifetime, now: { clock.date })
    }

    /// Adds and waits until `count` items are on the shelf.
    private func add(_ urls: [URL], to store: ShelfStore, expecting count: Int) async {
        store.add(urls)
        let arrived = await waitUntil { store.items.count == count }
        #expect(arrived, "expected \(count) items, have \(store.items.map(\.fileName))")
    }

    @Test("start creates the shelf directory")
    func startCreatesDirectory() {
        let store = makeStore()
        #expect(!FileManager.default.fileExists(atPath: sandbox.shelf.path))
        store.start()
        var isDirectory: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: sandbox.shelf.path, isDirectory: &isDirectory))
        #expect(isDirectory.boolValue)
        #expect(store.items.isEmpty)
        #expect(store.lifetime == day)
    }

    @Test("add copies files onto the shelf")
    func addCopies() async throws {
        let store = makeStore()
        store.start()
        let source = try sandbox.file("photo.png", "pixels")
        await add([source], to: store, expecting: 1)
        let item = try #require(store.items.first)
        #expect(item.fileName == "photo.png")
        #expect(item.addedAt == t0)
        #expect(item.byteSize == 6)
        #expect(store.fileURL(for: item) == ShelfStore.fileURL(for: item, in: sandbox.shelf))
        #expect(try Data(contentsOf: store.fileURL(for: item)) == Data("pixels".utf8))
        #expect(store.message == nil)
    }

    @Test("Newest batch first; a batch keeps the dropped order")
    func newestFirst() async throws {
        let clock = ShelfTestClock()
        let store = makeStore(clock: clock)
        store.start()
        await add([try sandbox.file("a.txt"), try sandbox.file("b.txt")], to: store, expecting: 2)
        clock.date = t0.addingTimeInterval(60)
        await add([try sandbox.file("c.txt")], to: store, expecting: 3)
        #expect(store.items.map(\.fileName) == ["c.txt", "a.txt", "b.txt"])
    }

    @Test("index.json is written and decodes to the items")
    func indexWritten() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("a.txt"), try sandbox.folder("Project")], to: store, expecting: 2)
        #expect(try sandbox.storedIndex() == store.items)
    }

    @Test("Items survive a restart (M4 done-when)")
    func survivesRestart() async throws {
        let clock = ShelfTestClock()
        let first = makeStore(clock: clock)
        first.start()
        await add([try sandbox.file("a.txt", "one"), try sandbox.folder("Project")], to: first, expecting: 2)
        clock.date = t0.addingTimeInterval(3_600)
        await add([try sandbox.file("b.txt", "two")], to: first, expecting: 3)
        let before = first.items
        first.stop()

        let second = makeStore(clock: ShelfTestClock(t0.addingTimeInterval(7_200)))
        second.start()
        #expect(second.items == before)
        #expect(second.items.map(\.fileName) == ["b.txt", "a.txt", "Project"])
        for item in second.items {
            #expect(FileManager.default.fileExists(atPath: second.fileURL(for: item).path))
        }
        #expect(try String(contentsOf: second.fileURL(for: second.items[0]), encoding: .utf8) == "two")
    }

    @Test("remove deletes the item's folder and its index entry")
    func remove() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("keep.txt"), try sandbox.file("drop.txt")], to: store, expecting: 2)
        let drop = try #require(store.items.first { $0.fileName == "drop.txt" })
        let keep = try #require(store.items.first { $0.fileName == "keep.txt" })
        store.remove(drop.id)
        #expect(store.items == [keep])
        #expect(sandbox.shelfEntries() == [keep.id.uuidString])
        #expect(try sandbox.storedIndex() == [keep])
        // Unknown ids are a no-op.
        store.remove(UUID())
        #expect(store.items == [keep])
    }

    @Test("clear empties the shelf, its folders and the index")
    func clear() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("a.txt"), try sandbox.folder("Project")], to: store, expecting: 2)
        store.clear()
        #expect(store.items.isEmpty)
        #expect(sandbox.shelfEntries().isEmpty)
        #expect(try sandbox.storedIndex().isEmpty)
    }

    @Test("Files already inside the shelf directory are ignored")
    func ignoresOwnFiles() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("a.txt")], to: store, expecting: 1)
        let item = try #require(store.items.first)
        let ownCopy = store.fileURL(for: item)
        let ownFolder = ownCopy.deletingLastPathComponent()

        store.add([ownCopy, ownFolder])
        // A later, valid add acts as a barrier: once it lands, an accepted re-add would have too.
        await add([try sandbox.file("sentinel.txt")], to: store, expecting: 2)
        #expect(store.items.map(\.fileName) == ["sentinel.txt", "a.txt"])
        #expect(sandbox.shelfEntries().count == 2)
    }

    @Test("Mixing own files with outside files keeps only the outside ones")
    func filtersOwnFilesFromBatch() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("a.txt")], to: store, expecting: 1)
        let ownCopy = store.fileURL(for: try #require(store.items.first))
        await add([ownCopy, try sandbox.file("b.txt")], to: store, expecting: 2)
        #expect(store.items.map(\.fileName) == ["b.txt", "a.txt"])
    }

    @Test("add before start is ignored")
    func addBeforeStart() async throws {
        let store = makeStore()
        store.add([try sandbox.file("early.txt")])
        store.start()
        await add([try sandbox.file("sentinel.txt")], to: store, expecting: 1)
        #expect(store.items.map(\.fileName) == ["sentinel.txt"])
        #expect(sandbox.shelfEntries().count == 1)
    }

    @Test("Sources that can't be copied are reported in the message")
    func failureMessage() async throws {
        let store = makeStore()
        store.start()
        await add([sandbox.missing, try sandbox.file("ok.txt")], to: store, expecting: 1)
        #expect(store.message == "Couldn't add 1 item")

        let other = sandbox.root.appendingPathComponent("also-missing.txt")
        store.add([sandbox.missing, other])
        #expect(await waitUntil { store.message == "Couldn't add 2 items" })
        #expect(store.items.count == 1)
    }

    @Test("load drops entries whose files are gone and deletes unknown folders")
    func loadReconciles() async throws {
        let first = makeStore()
        first.start()
        await add([try sandbox.file("kept.txt"), try sandbox.file("file-gone.txt"), try sandbox.file("folder-gone.txt")],
                  to: first, expecting: 3)
        let kept = try #require(first.items.first { $0.fileName == "kept.txt" })
        let fileGone = try #require(first.items.first { $0.fileName == "file-gone.txt" })
        let folderGone = try #require(first.items.first { $0.fileName == "folder-gone.txt" })
        first.stop()

        let fm = FileManager.default
        // Deleted out from under the store: just the file, and the whole item folder.
        try fm.removeItem(at: ShelfStore.fileURL(for: fileGone, in: sandbox.shelf))
        try fm.removeItem(at: sandbox.shelf.appendingPathComponent(folderGone.id.uuidString))
        // Leftovers the index doesn't know: a complete item folder (e.g. the index write failed),
        // an interrupted copy, and a stray file.
        let unlisted = sandbox.shelf.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try sandbox.file("unlisted.txt", in: unlisted)
        let partial = sandbox.shelf.appendingPathComponent("\(UUID().uuidString).partial", isDirectory: true)
        try sandbox.file("half-copied.txt", in: partial)
        try sandbox.file("stray.txt", in: sandbox.shelf)

        let second = makeStore()
        second.start()
        // Missing files drop out; the unlisted complete folder is recovered, never deleted.
        #expect(Set(second.items.map(\.fileName)) == ["kept.txt", "unlisted.txt"])
        #expect(second.items.contains(kept))
        #expect(!FileManager.default.fileExists(atPath: partial.path))
        #expect(FileManager.default.fileExists(atPath: sandbox.shelf.appendingPathComponent("stray.txt").path))
        #expect(Set(try sandbox.storedIndex().map(\.fileName)) == ["kept.txt", "unlisted.txt"])
    }

    @Test("A missing index means an empty shelf and leftover folders are removed")
    func loadWithoutIndex() throws {
        // No index at all (deleted, or never written): complete item folders are recovered.
        let folder = sandbox.shelf.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try sandbox.file("orphan.txt", in: folder)
        try sandbox.file(".DS_Store", in: folder)
        let store = makeStore()
        store.start()
        #expect(store.items.map(\.fileName) == ["orphan.txt"])
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("Expired items are swept on start")
    func sweepOnStart() async throws {
        let clock = ShelfTestClock()
        let first = makeStore(clock: clock)
        first.start()
        await add([try sandbox.file("old.txt")], to: first, expecting: 1)
        clock.date = t0.addingTimeInterval(3_600)
        await add([try sandbox.file("new.txt")], to: first, expecting: 2)
        let new = try #require(first.items.first { $0.fileName == "new.txt" })
        first.stop()

        // Exactly one lifetime after the first add: old.txt expires (boundary), new.txt doesn't.
        let second = makeStore(clock: ShelfTestClock(t0.addingTimeInterval(day)))
        second.start()
        #expect(second.items == [new])
        #expect(sandbox.shelfEntries() == [new.id.uuidString])
        #expect(try sandbox.storedIndex() == [new])

        // A day after that, everything is gone.
        second.stop()
        let third = makeStore(clock: ShelfTestClock(t0.addingTimeInterval(2 * day)))
        third.start()
        #expect(third.items.isEmpty)
        #expect(sandbox.shelfEntries().isEmpty)
        #expect(try sandbox.storedIndex().isEmpty)
    }

    @Test("A scheduled wake-up removes items when they expire")
    func scheduledExpiry() async throws {
        let clock = ShelfTestClock()
        let store = makeStore(lifetime: 0.2, clock: clock)
        store.start()
        await add([try sandbox.file("brief.txt")], to: store, expecting: 1)
        // The wake-up was scheduled 0.2 s out; by the time it fires the clock says it's due.
        clock.date = t0.addingTimeInterval(0.2)
        #expect(await waitUntil { store.items.isEmpty })
        #expect(sandbox.shelfEntries().isEmpty)
        #expect(try sandbox.storedIndex().isEmpty)
        store.stop()
    }

    @Test("stop clears the message and thumbnails; later adds are ignored")
    func stop() async throws {
        let store = makeStore()
        store.start()
        await add([try sandbox.file("a.txt")], to: store, expecting: 1)
        store.flash("Something happened")
        #expect(store.message == "Something happened")

        store.stop()
        #expect(store.message == nil)
        #expect(store.thumbnails.isEmpty)
        // Items stay listed while stopped (the module is just disabled).
        #expect(store.items.map(\.fileName) == ["a.txt"])

        store.add([try sandbox.file("while-stopped.txt")])
        store.start()
        await add([try sandbox.file("sentinel.txt")], to: store, expecting: 2)
        #expect(store.items.map(\.fileName) == ["sentinel.txt", "a.txt"])
        #expect(sandbox.shelfEntries().count == 2)
    }

    @Test("start and stop are idempotent")
    func idempotentLifecycle() async throws {
        let store = makeStore()
        store.stop() // stop before start is a no-op
        store.start()
        await add([try sandbox.file("a.txt")], to: store, expecting: 1)
        store.start() // second start doesn't reload or duplicate
        #expect(store.items.count == 1)
        store.stop()
        store.stop()
        #expect(store.items.count == 1)
    }
}

// MARK: - Regression tests for review findings

@Suite("ShelfStore data safety")
@MainActor
struct ShelfStoreDataSafetyTests {
    private let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    private func makeStore(clock: ShelfTestClock = ShelfTestClock()) -> ShelfStore {
        ShelfStore(directory: sandbox.shelf, lifetime: day, now: { clock.date })
    }

    private func filledShelf() async throws -> [ShelfItem] {
        let store = makeStore()
        store.start()
        store.add([try sandbox.file("keep.txt", "keep")])
        #expect(await waitUntil { store.items.count == 1 })
        let items = store.items
        store.stop()
        return items
    }

    @Test("clear() and remove() before start() don't overwrite the saved shelf")
    func editsBeforeStartAreIgnored() async throws {
        let saved = try await filledShelf()
        let store = makeStore()
        store.clear()
        store.remove(saved[0].id)
        store.start()
        #expect(store.items == saved)
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: saved[0]).path))
    }

    @Test("An unreadable index is rebuilt from the folders instead of deleting them")
    func corruptIndexRebuilds() async throws {
        let saved = try await filledShelf()
        try Data("{ not json".utf8).write(to: sandbox.shelf.appendingPathComponent("index.json"))
        let store = makeStore()
        store.start()
        #expect(store.items.map(\.id) == saved.map(\.id))
        #expect(store.items.first?.fileName == "keep.txt")
        #expect(FileManager.default.fileExists(atPath: store.fileURL(for: saved[0]).path))
        #expect(try sandbox.storedIndex().map(\.id) == saved.map(\.id))
    }

    @Test("Index dates round-trip exactly, and older ISO 8601 indexes still load")
    func dateRoundTrip() throws {
        let item = makeItem(addedAt: Date(timeIntervalSince1970: 1_793_148_087.801_63))
        let decoded = try JSONDecoder.shelf.decode([ShelfItem].self, from: JSONEncoder.shelf.encode([item]))
        #expect(decoded == [item])

        let legacy = #"[{"id":"\#(item.id.uuidString)","fileName":"a.png","addedAt":"2026-10-28T00:41:27Z","byteSize":1,"isDirectory":false}]"#
        let old = try JSONDecoder.shelf.decode([ShelfItem].self, from: Data(legacy.utf8))
        #expect(old.first?.addedAt == Date(timeIntervalSince1970: 1_793_148_087))
    }

    @Test("Batches that finish out of order still list newest first")
    func outOfOrderBatches() async throws {
        let clock = ShelfTestClock()
        let store = makeStore(clock: clock)
        store.start()
        store.add([try sandbox.folder("Big")])          // t0, copies first but may finish last
        clock.date = t0.addingTimeInterval(60)
        store.add([try sandbox.file("small.txt")])      // t0 + 60
        #expect(await waitUntil { store.items.count == 2 })
        #expect(store.items.map(\.fileName) == ["small.txt", "Big"])
    }

    @Test("Dropping the shelf directory itself is ignored")
    func shelfDirectoryItself() {
        let urls = [sandbox.shelf, sandbox.shelf.appendingPathComponent("x/y.txt"), sandbox.root.appendingPathComponent("Shelf2/z.txt")]
        #expect(ShelfStore.excludingShelfFiles(urls, directory: sandbox.shelf) == [urls[2]])
    }
}

@Suite("ShelfStore copy pipeline")
@MainActor
struct ShelfStoreCopyPipelineTests {
    private let sandbox: Sandbox

    init() throws { sandbox = try Sandbox() }

    private func makeStore() -> ShelfStore {
        ShelfStore(directory: sandbox.shelf, lifetime: day, now: { t0 })
    }

    @Test("A finished copy leaves no staging folder behind")
    func noPartialLeft() async throws {
        let store = makeStore()
        store.start()
        store.add([try sandbox.file("a.txt"), try sandbox.folder("Project")])
        #expect(await waitUntil { store.items.count == 2 })
        #expect(!sandbox.shelfEntries().contains { $0.hasSuffix(".partial") })
        #expect(sandbox.shelfEntries().count == 2)
    }

    @Test("moving: true moves the source instead of copying it")
    func moving() async throws {
        let store = makeStore()
        store.start()
        let source = try sandbox.file("staged.txt", "promised")
        store.add([source], moving: true)
        #expect(await waitUntil { store.items.count == 1 })
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(try String(contentsOf: store.fileURL(for: store.items[0]), encoding: .utf8) == "promised")
    }

    @Test("Clearing while copies are queued discards them")
    func clearDiscardsInFlight() async throws {
        let store = makeStore()
        store.start()
        let sources = try (0..<20).map { try sandbox.file("f\($0).txt") }
        store.add(sources)
        store.clear()
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.items.isEmpty)
        #expect(sandbox.shelfEntries().isEmpty)
    }

    @Test("stop() cancels queued copies")
    func stopCancels() async throws {
        let store = makeStore()
        store.start()
        store.add(try (0..<20).map { try sandbox.file("f\($0).txt") })
        store.stop()
        try await Task.sleep(for: .milliseconds(300))
        #expect(store.items.isEmpty)
        #expect(sandbox.shelfEntries().filter { !$0.hasSuffix(".partial") }.isEmpty)
    }

    @Test("copyOne stages into <id>.partial and renames into place")
    func copyOneLayout() throws {
        try FileManager.default.createDirectory(at: sandbox.shelf, withIntermediateDirectories: true)
        let item = try #require(ShelfStore.copyOne(try sandbox.file("x.txt"), into: sandbox.shelf, addedAt: t0))
        #expect(sandbox.shelfEntries() == [item.id.uuidString])
        #expect(ShelfStore.copyOne(sandbox.missing, into: sandbox.shelf, addedAt: t0) == nil)
        #expect(sandbox.shelfEntries() == [item.id.uuidString])
    }
}
