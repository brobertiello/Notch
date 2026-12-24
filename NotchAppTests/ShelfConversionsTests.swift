import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Shelf — zip / convert / compress actions put a new file on the Shelf.
/// Shelf items live in `<uuid>/<name>`, so several items with the same file name are normal
/// and must zip together; a failed action leaves nothing behind; disabling the Shelf stops
/// an action that is still running (CLAUDE.md: a disabled module stops all its work).

private final class Sandbox: Sendable {
    let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ShelfConversionsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// `<root>/<folder>/<name>`: same-named files in different folders, like Shelf items.
    func file(_ name: String, in folder: String, _ contents: String) throws -> URL {
        let parent = root.appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }

    /// Unpacks an archive and returns the relative paths of the files inside.
    func unzip(_ archive: URL) throws -> Set<String> {
        let destination = root.appendingPathComponent("unzipped-\(UUID().uuidString)", isDirectory: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, destination.path]
        try process.run()
        process.waitUntilExit()
        let files = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true } ?? []
        let base = destination.resolvingSymlinksInPath().path + "/"
        return Set(files.map { String($0.resolvingSymlinksInPath().path.dropFirst(base.count)) })
    }
}

@Suite("ShelfConversions")
struct ShelfConversionsTests {
    // MARK: - Names inside an archive

    @Test("Repeated file names get a number before the extension")
    func uniqueNames() {
        #expect(ShelfConversions.uniqueNames(["image.png", "image.png", "notes.txt", "image.png"])
            == ["image.png", "image 2.png", "notes.txt", "image 3.png"])
    }

    @Test("Names that differ only in case count as the same (the default macOS file system)")
    func uniqueNamesIgnoreCase() {
        #expect(ShelfConversions.uniqueNames(["Photo.PNG", "photo.png"]) == ["Photo.PNG", "photo 2.png"])
    }

    @Test("A numbered name never collides with a file that already has that name")
    func uniqueNamesSkipTakenNumbers() {
        #expect(ShelfConversions.uniqueNames(["a.txt", "a 2.txt", "a.txt"]) == ["a.txt", "a 2.txt", "a 3.txt"])
    }

    @Test("Names without an extension are numbered at the end")
    func uniqueNamesWithoutExtension() {
        #expect(ShelfConversions.uniqueNames(["README", "README"]) == ["README", "README 2"])
    }

    // MARK: - Zip

    @Test("Two Shelf items with the same file name zip into one archive, both kept")
    func zipsSameNamedFiles() throws {
        let sandbox = try Sandbox()
        let first = try sandbox.file("image.png", in: "A", "first")
        let second = try sandbox.file("image.png", in: "B", "second")

        let archive = try ShelfConversions.zip([first, second], name: "Shelf")
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }

        #expect(archive.lastPathComponent == "Shelf.zip")
        #expect(try sandbox.unzip(archive) == ["Shelf/image.png", "Shelf/image 2.png"])
    }

    @Test("Zipping leaves only the archive in its work folder")
    func zipCleansItsStaging() throws {
        let sandbox = try Sandbox()
        let first = try sandbox.file("a.txt", in: "A", "first")
        let second = try sandbox.file("b.txt", in: "B", "second")

        let archive = try ShelfConversions.zip([first, second], name: "Shelf")
        let folder = archive.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: folder) }

        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Shelf.zip"])
    }

    // MARK: - Work folders

    @Test("A failed action removes its work folder")
    func failureCleansUp() {
        var made: URL?
        #expect(throws: ShelfConversionError.self) {
            try ShelfConversions.withWorkFolder { folder -> URL in
                made = folder
                try Data("partial".utf8).write(to: folder.appendingPathComponent("half-written.jpg"))
                throw ShelfConversionError.unwritable
            }
        }
        #expect(made.map { FileManager.default.fileExists(atPath: $0.path) } == false)
    }

    @Test("A finished action keeps its work folder until the result is moved to the Shelf")
    func successKeepsTheResult() throws {
        let output = try ShelfConversions.withWorkFolder { folder -> URL in
            let url = folder.appendingPathComponent("done.txt")
            try Data("ok".utf8).write(to: url)
            return url
        }
        defer { try? FileManager.default.removeItem(at: output.deletingLastPathComponent()) }
        #expect(FileManager.default.fileExists(atPath: output.path))
    }

    @Test("An image that can't be read leaves no work folder behind")
    func unreadableImageCleansUp() throws {
        let sandbox = try Sandbox()
        let notAnImage = try sandbox.file("broken.png", in: "A", "not image data")
        let before = Self.workFolders()
        #expect(throws: (any Error).self) { try ShelfConversions.convertImage(notAnImage, to: .jpeg) }
        // Other tests may add and remove their own work folders meanwhile; none may be left
        // holding this conversion's output name.
        let leaked = Self.workFolders().subtracting(before).filter {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("broken.jpg").path)
        }
        #expect(leaked.isEmpty)
    }

    private static func workFolders() -> Set<URL> {
        let temp = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temp.path)) ?? []
        return Set(names.filter { $0.hasPrefix("NotchShelf-") }.map { temp.appendingPathComponent($0) })
    }
}

/// Records what a running action observed, across actors.
private actor Observed {
    private(set) var started = false
    private(set) var cancelled = false
    func didStart() { started = true }
    func didCancel() { cancelled = true }
}

@MainActor
@Suite("ShelfStore actions")
struct ShelfStoreActionTests {
    private func waitUntil(timeout: Duration = .seconds(3), _ condition: () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return await condition()
    }

    @Test("Disabling the Shelf cancels an action that is still running")
    func stopCancelsRunningActions() async throws {
        let sandbox = try Sandbox()
        let store = ShelfStore(directory: sandbox.root.appendingPathComponent("Shelf", isDirectory: true), lifetime: 86_400)
        store.start()
        let observed = Observed()

        store.run("Working…", items: []) {
            await observed.didStart()
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                await observed.didCancel()
                throw error
            }
            return URL(fileURLWithPath: "/dev/null")
        }
        #expect(await waitUntil { await observed.started })

        store.stop()

        #expect(await waitUntil { await observed.cancelled })
    }

    @Test("A cancelled action reports nothing")
    func cancelledActionIsSilent() async throws {
        let sandbox = try Sandbox()
        let store = ShelfStore(directory: sandbox.root.appendingPathComponent("Shelf", isDirectory: true), lifetime: 86_400)
        store.start()
        let observed = Observed()
        store.run("Working…", items: []) {
            await observed.didStart()
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                await observed.didCancel()
                throw error
            }
            return URL(fileURLWithPath: "/dev/null")
        }
        #expect(await waitUntil { await observed.started })

        store.stop()
        #expect(await waitUntil { await observed.cancelled })
        try await Task.sleep(for: .milliseconds(50))

        #expect(store.message == nil, "a disabled Shelf shows no \"Couldn't do that\"")
    }
}
