import AppKit
import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Tools › Clipboard — images are part of the history, up to 50 entries of up
/// to 25 MB each. A menu-bar utility can't hold that in memory: image bytes live in
/// `ClipboardImages/<id>.png` and are read only when an entry is copied back or its thumbnail
/// is first shown. Settings (pause, always-plain) live in the defaults the history is given.

private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

private final class Sandbox: @unchecked Sendable {
    let root: URL
    let defaultsName = "ClipboardStorageTests-\(UUID().uuidString)"
    let defaults: UserDefaults

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardStorageTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: defaultsName)!
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: defaultsName)
    }

    var historyFile: URL { root.appendingPathComponent("clipboard.json") }
    var images: URL { root.appendingPathComponent("ClipboardImages", isDirectory: true) }

    func imageFile(_ id: UUID) -> URL { images.appendingPathComponent("\(id.uuidString).png") }

    func stored() throws -> [ClipboardItem] {
        try JSONDecoder.shelf.decode([ClipboardItem].self, from: Data(contentsOf: historyFile))
    }
}

private func makePasteboard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("NotchTests-\(UUID().uuidString)"))
}

private func makeImage(width: Int, height: Int, gray: CGFloat = 0.5) throws -> NSImage {
    let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    for x in 0..<width {
        for y in 0..<height { rep.setColor(NSColor(deviceRed: gray, green: gray, blue: gray, alpha: 1), atX: x, y: y) }
    }
    let image = NSImage(size: NSSize(width: width, height: height))
    image.addRepresentation(rep)
    return image
}

private func pngData(width: Int = 4, height: Int = 3, gray: CGFloat = 0.5) throws -> Data {
    let rep = try #require(try makeImage(width: width, height: height, gray: gray).representations.first as? NSBitmapImageRep)
    return try #require(rep.representation(using: .png, properties: [:]))
}

private func pixelSize(_ data: Data?) -> [Int]? {
    data.flatMap(NSBitmapImageRep.init(data:)).map { [$0.pixelsWide, $0.pixelsHigh] }
}

private func imageItem(_ data: Data?, text: String = "Image 4×3", id: UUID = UUID()) -> ClipboardItem {
    ClipboardItem(id: id, kind: .image, text: text, sourceApp: "Preview", copiedAt: t0, imageData: data)
}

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

@MainActor
@Suite("ClipboardHistory storage")
struct ClipboardStorageTests {
    private let sandbox: Sandbox
    private let pasteboard = makePasteboard()

    init() throws { sandbox = try Sandbox() }

    private func makeHistory() -> ClipboardHistory {
        ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
    }

    // MARK: - Settings

    @Test("The pause switch is kept in the defaults it was given, never the app's own")
    func pauseUsesInjectedDefaults() {
        defer { pasteboard.releaseGlobally() }
        let appValue = UserDefaults.standard.object(forKey: "clipboardPaused") as? Bool
        let history = makeHistory()
        #expect(!history.isPaused)

        history.isPaused = true

        #expect(sandbox.defaults.bool(forKey: "clipboardPaused"))
        #expect(UserDefaults.standard.object(forKey: "clipboardPaused") as? Bool == appValue)
        #expect(makeHistory().isPaused)
    }

    @Test("\"Always paste as plain text\" is read from the defaults it was given")
    func plainTextUsesInjectedDefaults() throws {
        defer { pasteboard.releaseGlobally() }
        sandbox.defaults.set(true, forKey: ClipboardHistory.plainTextKey)
        let history = makeHistory()
        history.start()
        defer { history.stop() }
        let rtf = try #require(NSAttributedString(string: "bold").rtf(from: NSRange(location: 0, length: 4)))
        let item = ClipboardItem(id: UUID(), kind: .text, text: "bold", sourceApp: nil, copiedAt: t0, imageData: nil, richText: rtf)

        history.copy(item)

        #expect(pasteboard.string(forType: .string) == "bold")
        #expect(pasteboard.data(forType: .rtf) == nil)
        #expect(history.copiedPlain)
    }

    // MARK: - Images stay on disk

    @Test("A copied image is written to its own file and its bytes leave memory")
    func capturedImageLeavesMemory() async throws {
        defer { pasteboard.releaseGlobally() }
        let history = makeHistory()
        history.start()
        defer { history.stop() }

        pasteboard.clearContents()
        pasteboard.writeObjects([try makeImage(width: 4, height: 3)])
        #expect(await waitUntil { history.items.count == 1 })
        let item = try #require(history.items.first)

        #expect(item.kind == .image)
        #expect(item.text == "Image 4×3")
        #expect(await waitUntil { FileManager.default.fileExists(atPath: sandbox.imageFile(item.id).path) })
        #expect(await waitUntil { history.items.first?.imageData == nil })
        #expect(pixelSize(history.imageData(for: item)) == [4, 3])
    }

    @Test("Reopening the history reads no image bytes until they're asked for")
    func reopenKeepsImagesOnDisk() throws {
        defer { pasteboard.releaseGlobally() }
        let png = try pngData()
        let first = makeHistory()
        first.start()
        first.copy(imageItem(png))
        first.stop()

        let reopened = makeHistory()
        reopened.start()
        defer { reopened.stop() }
        let item = try #require(reopened.items.first)

        #expect(item.kind == .image)
        #expect(item.imageData == nil)
        #expect(reopened.imageData(for: item) == png)
    }

    @Test("An image from an earlier launch can be copied back")
    func copyRestoredImage() throws {
        defer { pasteboard.releaseGlobally() }
        let first = makeHistory()
        first.start()
        first.copy(imageItem(try pngData(width: 6, height: 2), text: "Image 6×2"))
        first.stop()
        pasteboard.clearContents()

        let reopened = makeHistory()
        reopened.start()
        defer { reopened.stop() }
        reopened.copy(try #require(reopened.items.first))

        let image = try #require(NSImage(pasteboard: pasteboard))
        #expect(image.representations.first?.pixelsWide == 6)
        #expect(image.representations.first?.pixelsHigh == 2)
    }

    @Test("An image from an earlier launch gets its thumbnail without holding the full image")
    func thumbnailFromDisk() async throws {
        defer { pasteboard.releaseGlobally() }
        let first = makeHistory()
        first.start()
        first.copy(imageItem(try pngData(width: 400, height: 300), text: "Image 400×300"))
        first.stop()

        let reopened = makeHistory()
        reopened.start()
        defer { reopened.stop() }
        let item = try #require(reopened.items.first)

        #expect(await waitUntil { reopened.image(for: item) != nil })
        let thumbnail = try #require(reopened.image(for: item))
        #expect(max(thumbnail.size.width, thumbnail.size.height) <= 128)
        #expect(reopened.items.first?.imageData == nil)
    }

    @Test("An image entry whose file is gone is dropped when the history loads")
    func missingImageFileIsDropped() throws {
        defer { pasteboard.releaseGlobally() }
        let first = makeHistory()
        first.start()
        let item = imageItem(try pngData())
        first.copy(item)
        first.copy(ClipboardItem(id: UUID(), kind: .text, text: "kept", sourceApp: nil, copiedAt: t0, imageData: nil))
        first.stop()
        try FileManager.default.removeItem(at: sandbox.imageFile(item.id))

        let reopened = makeHistory()
        reopened.start()
        defer { reopened.stop() }

        #expect(reopened.items.map(\.text) == ["kept"])
    }

    // MARK: - Telling images apart without their bytes

    @Test("The same image copied twice is one entry")
    func sameImageIsOneEntry() throws {
        defer { pasteboard.releaseGlobally() }
        let history = makeHistory()
        history.start()
        defer { history.stop() }
        let png = try pngData()

        history.copy(imageItem(png))
        let again = imageItem(png)
        history.copy(again)

        #expect(history.items.map(\.id) == [again.id])
    }

    @Test("A different image of the same size is its own entry")
    func differentImageSameSize() throws {
        defer { pasteboard.releaseGlobally() }
        let history = makeHistory()
        history.start()
        defer { history.stop() }

        history.copy(imageItem(try pngData(gray: 0.2)))
        history.copy(imageItem(try pngData(gray: 0.8)))

        #expect(history.items.count == 2)
        #expect(history.items.allSatisfy { $0.text == "Image 4×3" })
    }

    @Test("What tells images apart is saved with the entry")
    func digestIsPersisted() throws {
        defer { pasteboard.releaseGlobally() }
        let history = makeHistory()
        history.start()
        history.copy(imageItem(try pngData(gray: 0.2)))
        history.copy(imageItem(try pngData(gray: 0.8)))
        history.stop()

        let stored = try sandbox.stored()
        try #require(stored.count == 2)
        #expect(stored.allSatisfy { $0.imageDigest != nil })
        #expect(stored[0].imageDigest != stored[1].imageDigest)

        // …so after a relaunch the same image still isn't a second entry.
        let reopened = makeHistory()
        reopened.start()
        defer { reopened.stop() }
        reopened.copy(imageItem(try pngData(gray: 0.2)))
        #expect(reopened.items.count == 2)
    }

    @Test("Images saved before entries carried a digest are never merged with each other")
    func legacyImagesStayApart() throws {
        defer { pasteboard.releaseGlobally() }
        // Two image entries as an older build saved them: same label, no digest, bytes on disk.
        let older = imageItem(nil), newer = imageItem(nil)
        #expect(older.imageDigest == nil)
        try FileManager.default.createDirectory(at: sandbox.images, withIntermediateDirectories: true)
        try pngData(gray: 0.2).write(to: sandbox.imageFile(older.id))
        try pngData(gray: 0.8).write(to: sandbox.imageFile(newer.id))
        try JSONEncoder.shelf.encode([newer, older]).write(to: sandbox.historyFile)

        let history = makeHistory()
        history.start()
        defer { history.stop() }
        #expect(history.items.count == 2)

        history.copy(try #require(history.items.last))

        #expect(history.items.map(\.id) == [older.id, newer.id])
    }
}
