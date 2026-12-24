import AppKit
import Foundation
import Testing
@testable import Notch

/// Spec: SPEC §2.2 Tools › "Clipboard" — recent items (text, code in mono, images, links) with a
/// source app tag; click to copy (shows "Copied" for 1.5 s); concealed/transient pasteboard types
/// are never stored. ARCHITECTURE §5 "Clipboard history": skip the nspasteboard.org marker types,
/// cap at 50, app ignore-list, pause toggle. CLAUDE.md: the 0.5 s changeCount poll.
///
/// Every test uses its own uniquely named pasteboard — never `NSPasteboard.general`.

// MARK: - Helpers

/// A fixed time in the past (copy() re-stamps items with the current time).
private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

/// A fresh temporary directory per test, removed when the test's suite instance goes away.
private final class Sandbox: @unchecked Sendable {
    let root: URL
    /// The history's settings (pause, always-plain): a suite of its own, never the app's.
    let defaults: UserDefaults
    private let defaultsName = "ClipboardHistoryTests-\(UUID().uuidString)"

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipboardHistoryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: defaultsName)!
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: defaultsName)
    }

    var historyFile: URL { root.appendingPathComponent("clipboard.json") }

    func stored() throws -> [ClipboardItem] {
        try JSONDecoder.shelf.decode([ClipboardItem].self, from: Data(contentsOf: historyFile))
    }

    func writeHistory(_ items: [ClipboardItem]) throws {
        try JSONEncoder.shelf.encode(items).write(to: historyFile)
    }
}

/// A private, uniquely named pasteboard. Callers `releaseGlobally()` it when done.
private func makePasteboard() -> NSPasteboard {
    NSPasteboard(name: NSPasteboard.Name("NotchTests-\(UUID().uuidString)"))
}

private func makeItem(
    _ text: String,
    kind: ClipboardItem.Kind = .text,
    id: UUID = UUID(),
    sourceApp: String? = "Safari",
    at date: Date = t0,
    imageData: Data? = nil
) -> ClipboardItem {
    ClipboardItem(id: id, kind: kind, text: text, sourceApp: sourceApp, copiedAt: date, imageData: imageData)
}

/// A `width`×`height` RGBA bitmap image.
private func makeImage(width: Int = 4, height: Int = 3) throws -> NSImage {
    let rep = try #require(NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
    let image = NSImage(size: NSSize(width: width, height: height))
    image.addRepresentation(rep)
    return image
}

private func pngData(width: Int = 4, height: Int = 3) throws -> Data {
    let image = try makeImage(width: width, height: height)
    let rep = try #require(image.representations.first as? NSBitmapImageRep)
    return try #require(rep.representation(using: .png, properties: [:]))
}

private func pixelSize(ofImageData data: Data) -> (Int, Int)? {
    guard let rep = NSBitmapImageRep(data: data) else { return nil }
    return (rep.pixelsWide, rep.pixelsHigh)
}

private func fileURLs(on pasteboard: NSPasteboard) -> [URL] {
    (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
}

private func capture(_ pasteboard: NSPasteboard, bundleID: String? = "com.apple.Safari", name: String? = "Safari") -> ClipboardItem? {
    ClipboardHistory.capture(from: pasteboard, sourceBundleID: bundleID, sourceName: name, at: t0)
}

/// Polls `condition` every 10 ms until it holds or `timeout` passes.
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

// MARK: - kind(of:) / looksLikeCode

@Suite("ClipboardHistory.kind")
struct ClipboardKindTests {

    @Test("Classifies copied text", arguments: [
        // Links: a single http/https/mailto/ftp URL.
        ("https://example.com/path?q=1#top", nil, ClipboardItem.Kind.link),
        ("http://localhost:8080", nil, .link),
        ("HTTPS://EXAMPLE.COM/Docs", nil, .link),
        ("ftp://ftp.example.com/pub/file.zip", nil, .link),
        ("mailto:someone@example.com", nil, .link),
        ("  https://example.com/docs \n", nil, .link),
        ("\n\thttps://example.com\n", nil, .link),
        // Not a single web link.
        ("see https://example.com for details", nil, .text),
        ("https://example.com\nhttps://example.org", nil, .text),
        ("file:///Users/me/notes.txt", nil, .text),
        ("http://", nil, .text),
        ("example.com", nil, .text),
        // Code.
        ("func greet(_ name: String) -> String {\n    return \"Hi \\(name)\"\n}", nil, .code),
        ("import SwiftUI\n\nstruct ContentView: View {\n    var body: some View { Text(\"Hi\") }\n}", nil, .code),
        ("const add = (a, b) => a + b;", nil, .code),
        ("export default {\n  name: 'app',\n};", nil, .code),
        ("def greet(name):\n    return f\"Hi {name}\"", nil, .code),
        ("for f in *.swift; do\n    echo \"$f\"\n    wc -l \"$f\"\ndone", nil, .code),
        ("$ cd ~/Developer/Notch; swift test", nil, .code),
        ("std::vector<int>", nil, .code),
        // Prose.
        ("Meeting moved to Thursday at 3pm. Bring the slides!", nil, .text),
        ("Lunch (with the team) is at noon.", nil, .text),
        ("Hi Sam,\n\nThanks for the notes. See you tomorrow.\n\nBest,\nAlex", nil, .text),
        ("hello", nil, .text),
        // Source app.
        ("Meeting notes for Thursday", "com.apple.dt.Xcode", .code),
        ("Meeting notes for Thursday", "com.apple.Safari", .text),
        ("Meeting notes for Thursday", "com.apple.Notes", .text),
        ("https://example.com", "com.apple.dt.Xcode", .link), // a link stays a link
    ] as [(String, String?, ClipboardItem.Kind)])
    func kind(text: String, source: String?, expected: ClipboardItem.Kind) {
        #expect(ClipboardHistory.kind(of: text, sourceBundleID: source) == expected)
    }

    @Test("Any text from a code app is code", arguments: [
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.Terminal",
        "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.sublimetext.4", "com.jetbrains.intellij",
        "com.github.GitHubClient",
    ])
    func codeApps(bundleID: String) {
        #expect(ClipboardHistory.codeApps.contains(bundleID))
        #expect(ClipboardHistory.kind(of: "just some words", sourceBundleID: bundleID) == .code)
    }

    @Test("looksLikeCode needs two signals, two indented lines, or one signal in a single token")
    func looksLikeCode() {
        #expect(ClipboardHistory.looksLikeCode("let x = 1; return x"))
        // An indented list is prose; an indented block with code symbols is code.
        #expect(!ClipboardHistory.looksLikeCode("line one\n    indented\n\tindented too"))
        #expect(ClipboardHistory.looksLikeCode("if (x) {\n    y();\n    z = 1;\n}"))
        #expect(ClipboardHistory.looksLikeCode("foo->bar"))
        #expect(ClipboardHistory.looksLikeCode("a==b"))
        #expect(!ClipboardHistory.looksLikeCode("one signal; and words"))
        #expect(!ClipboardHistory.looksLikeCode("line one\n    only one indented line"))
        #expect(!ClipboardHistory.looksLikeCode("A plain sentence."))
        #expect(!ClipboardHistory.looksLikeCode(""))
    }
}

// MARK: - inserting(_:into:limit:)

@Suite("ClipboardHistory.inserting")
@MainActor
struct ClipboardInsertingTests {

    @Test("Newest first")
    func newestFirst() {
        let a = makeItem("a"), b = makeItem("b"), c = makeItem("c")
        var items: [ClipboardItem] = []
        for item in [a, b, c] { items = ClipboardHistory.inserting(item, into: items, limit: 50) }
        #expect(items.map(\.id) == [c.id, b.id, a.id])
    }

    @Test("An identical entry moves to the top instead of duplicating; the new copy wins")
    func dedupe() {
        let old = makeItem("same", sourceApp: "Notes", at: t0)
        let other = makeItem("other")
        let again = makeItem("same", sourceApp: "Safari", at: t0.addingTimeInterval(5))
        let result = ClipboardHistory.inserting(again, into: [other, old], limit: 50)
        #expect(result.map(\.id) == [again.id, other.id])
        #expect(result.first?.sourceApp == "Safari")
        #expect(result.first?.copiedAt == t0.addingTimeInterval(5))
    }

    @Test("Same text is one entry whatever its kind; same label but different image data is not a duplicate")
    func notDuplicates() throws {
        let text = makeItem("x", kind: .text)
        let code = makeItem("x", kind: .code)
        #expect(ClipboardHistory.inserting(code, into: [text], limit: 50).map(\.id) == [code.id])

        let small = makeItem("Image 4×3", kind: .image, imageData: try pngData())
        let other = makeItem("Image 4×3", kind: .image, imageData: Data([1, 2, 3]))
        let sameData = makeItem("Image 4×3", kind: .image, imageData: try pngData())
        #expect(ClipboardHistory.inserting(other, into: [small], limit: 50).count == 2)
        #expect(ClipboardHistory.inserting(sameData, into: [small], limit: 50).map(\.id) == [sameData.id])
    }

    @Test("Capped at the limit, dropping the oldest")
    func capped() {
        var items: [ClipboardItem] = []
        let all = (0..<60).map { makeItem("item \($0)") }
        for item in all { items = ClipboardHistory.inserting(item, into: items, limit: ClipboardHistory.limit) }
        #expect(ClipboardHistory.limit == 50)
        #expect(items.count == 50)
        #expect(items.first?.text == "item 59")
        #expect(items.last?.text == "item 10")

        let three = [makeItem("c"), makeItem("b"), makeItem("a")]
        #expect(ClipboardHistory.inserting(makeItem("d"), into: three, limit: 3).map(\.text) == ["d", "c", "b"])
    }

    @Test("Re-inserting an existing entry at the limit doesn't drop anything else")
    func dedupeAtLimit() {
        let three = [makeItem("c"), makeItem("b"), makeItem("a")]
        #expect(ClipboardHistory.inserting(makeItem("a"), into: three, limit: 3).map(\.text) == ["a", "c", "b"])
    }
}

// MARK: - capture(from:)

@Suite("ClipboardHistory.capture")
struct ClipboardCaptureTests {

    @Test("Plain text keeps the original string, source app name and time")
    func text() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("  Remember the milk  ", forType: .string)

        let item = try #require(capture(pasteboard, bundleID: "com.apple.Notes", name: "Notes"))
        #expect(item.kind == .text)
        #expect(item.text == "  Remember the milk  ")
        #expect(item.sourceApp == "Notes")
        #expect(item.copiedAt == t0)
        #expect(item.imageData == nil)
    }

    @Test("A link string is a link")
    func link() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("https://example.com/a", forType: .string)
        pasteboard.setString("https://example.com/a", forType: .URL)
        let item = try #require(capture(pasteboard))
        #expect(item.kind == .link)
        #expect(item.text == "https://example.com/a")
    }

    @Test("Code is detected from the text or the source app")
    func code() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("let x = 1; return x", forType: .string)
        #expect(capture(pasteboard)?.kind == .code)

        pasteboard.clearContents()
        pasteboard.setString("build succeeded", forType: .string)
        #expect(capture(pasteboard, bundleID: "com.apple.Terminal", name: "Terminal")?.kind == .code)
        #expect(capture(pasteboard, bundleID: nil, name: nil)?.kind == .text)
        #expect(capture(pasteboard, bundleID: nil, name: nil)?.sourceApp == nil)
    }

    @Test("File URLs become one file item with newline-separated paths")
    func files() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let paths = ["/Users/Shared/NotchTests/report final.pdf", "/Users/Shared/NotchTests/photo.png"]
        pasteboard.clearContents()
        pasteboard.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })

        let item = try #require(capture(pasteboard, bundleID: "com.apple.finder", name: "Finder"))
        #expect(item.kind == .file)
        #expect(item.text == paths.joined(separator: "\n"))
        #expect(item.sourceApp == "Finder")
        #expect(item.imageData == nil)
    }

    @Test("An image becomes an image item with PNG data and its pixel size")
    func image() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([try makeImage(width: 4, height: 3)])

        let item = try #require(capture(pasteboard, bundleID: "com.apple.Preview", name: "Preview"))
        #expect(item.kind == .image)
        #expect(item.text == "Image 4×3")
        let data = try #require(item.imageData)
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47])) // PNG signature
        let size = try #require(pixelSize(ofImageData: data))
        #expect(size == (4, 3))
    }

    @Test("Text wins over an image when both are on the pasteboard")
    func textBeforeImage() throws {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([try makeImage()])
        pasteboard.setString("caption", forType: .string)
        let item = try #require(capture(pasteboard))
        #expect(item.kind == .text)
        #expect(item.text == "caption")
    }

    @Test("Never stores anything carrying a concealed/transient/auto-generated marker", arguments: [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType",
    ])
    func skippedTypes(marker: String) throws {
        #expect(ClipboardHistory.skippedTypes.contains(marker))
        let type = NSPasteboard.PasteboardType(marker)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }

        pasteboard.clearContents()
        pasteboard.setString("hunter2", forType: .string)
        pasteboard.setData(Data(), forType: type)
        #expect(capture(pasteboard) == nil)

        pasteboard.clearContents()
        pasteboard.writeObjects([try makeImage()])
        pasteboard.setData(Data(), forType: type)
        #expect(capture(pasteboard) == nil)

        pasteboard.clearContents()
        pasteboard.writeObjects([URL(fileURLWithPath: "/Users/Shared/secret.txt") as NSURL])
        pasteboard.setData(Data(), forType: type)
        #expect(capture(pasteboard) == nil)
    }

    @Test("Never stores anything copied from a password manager", arguments: [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop", "com.apple.Passwords",
        "com.apple.keychainaccess", "com.lastpass.lastpassmacdesktop", "in.sinew.Enpass-Desktop",
    ])
    func passwordManagers(bundleID: String) {
        #expect(ClipboardHistory.ignoredApps.contains(bundleID))
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("correct horse battery staple", forType: .string)
        #expect(capture(pasteboard, bundleID: bundleID, name: "Passwords") == nil)
        #expect(capture(pasteboard, bundleID: "com.apple.TextEdit", name: "TextEdit") != nil)
    }

    @Test("Empty or whitespace-only text, and an empty pasteboard, give nothing", arguments: ["", " ", "\n\t  \n"])
    func blank(text: String) {
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        #expect(capture(pasteboard) == nil)
        pasteboard.clearContents()
        #expect(capture(pasteboard) == nil)
    }
}

// MARK: - Instance API

@Suite("ClipboardHistory")
@MainActor
struct ClipboardHistoryTests {

    @Test("start() with no saved history is empty and writes nothing")
    func startsEmpty() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }
        #expect(history.items.isEmpty)
        #expect(history.copiedItemID == nil)
        #expect(!FileManager.default.fileExists(atPath: sandbox.historyFile.path))
    }

    @Test("copy() puts text back on the pasteboard, moves it to the top and flags it copied")
    func copyText() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        let item = makeItem("Hello, clipboard", sourceApp: "Notes")
        history.copy(item)
        #expect(pasteboard.string(forType: .string) == "Hello, clipboard")
        #expect(history.items.count == 1)
        #expect(history.items.first?.id == item.id)
        #expect(history.items.first?.sourceApp == "Notes")
        #expect(history.items.first.map { $0.copiedAt > t0 } == true) // re-stamped
        #expect(history.copiedItemID == item.id)
        #expect(try sandbox.stored().map(\.id) == [item.id])

        // What it wrote reads back as the same entry.
        let recaptured = try #require(ClipboardHistory.capture(from: pasteboard, sourceBundleID: nil, sourceName: nil, at: t0))
        #expect(recaptured.kind == .text)
        #expect(recaptured.text == item.text)
    }

    @Test("copy() of code writes its text")
    func copyCode() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }
        history.copy(makeItem("let x = 1", kind: .code, sourceApp: "Xcode"))
        #expect(pasteboard.string(forType: .string) == "let x = 1")
        #expect(history.items.first?.kind == .code)
    }

    @Test("copy() of a link writes it as text and as a URL")
    func copyLink() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        let item = makeItem("https://example.com/page?x=1", kind: .link)
        history.copy(item)
        #expect(pasteboard.string(forType: .string) == "https://example.com/page?x=1")
        #expect(pasteboard.string(forType: .URL) == "https://example.com/page?x=1")
        #expect(ClipboardHistory.capture(from: pasteboard, sourceBundleID: nil, sourceName: nil, at: t0)?.kind == .link)
        #expect(history.items.map(\.id) == [item.id])
    }

    @Test("copy() of files writes file URLs that capture back to the same item")
    func copyFiles() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        let paths = ["/Users/Shared/NotchTests/a b.txt", "/Users/Shared/NotchTests/c.png"]
        let item = makeItem(paths.joined(separator: "\n"), kind: .file, sourceApp: "Finder")
        history.copy(item)
        #expect(fileURLs(on: pasteboard).map(\.path) == paths)
        let recaptured = try #require(ClipboardHistory.capture(from: pasteboard, sourceBundleID: nil, sourceName: nil, at: t0))
        #expect(recaptured.kind == .file)
        #expect(recaptured.text == item.text)
        #expect(history.items.map(\.id) == [item.id])
    }

    @Test("copy() of an image restores the image")
    func copyImage() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        let item = makeItem("Image 4×3", kind: .image, imageData: try pngData(width: 4, height: 3))
        history.copy(item)
        let recaptured = try #require(ClipboardHistory.capture(from: pasteboard, sourceBundleID: nil, sourceName: nil, at: t0))
        #expect(recaptured.kind == .image)
        #expect(recaptured.text == "Image 4×3")
        #expect(recaptured.imageData.flatMap(pixelSize(ofImageData:)).map { $0 == (4, 3) } == true)
        #expect(history.image(for: item)?.representations.first?.pixelsWide == 4)
        #expect(history.image(for: makeItem("no image")) == nil)
    }

    @Test("copy() of an older entry moves it to the top without duplicating it")
    func copyMovesToTop() throws {
        let sandbox = try Sandbox()
        let a = makeItem("a"), b = makeItem("b"), c = makeItem("c")
        try sandbox.writeHistory([a, b, c])
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }
        #expect(history.items.map(\.id) == [a.id, b.id, c.id])

        history.copy(c)
        #expect(history.items.map(\.id) == [c.id, a.id, b.id])
        #expect(try sandbox.stored().map(\.id) == [c.id, a.id, b.id])
        #expect(history.copiedItemID == c.id)
    }

    @Test("Our own copy() isn't captured again by the next poll, while an outside copy is")
    func copyIsNotRecaptured() async throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        history.copy(makeItem("from history", kind: .text))
        #expect(history.items.count == 1)
        try await Task.sleep(for: .seconds(3 * ClipboardHistory.pollInterval)) // a few polls
        #expect(history.items.count == 1)

        // Control: a copy made elsewhere is picked up by the poll.
        pasteboard.clearContents()
        pasteboard.setString("copied somewhere else", forType: .string)
        #expect(await waitUntil { history.items.count == 2 })
        #expect(history.items.first?.text == "copied somewhere else")
        #expect(history.items.last?.text == "from history")
    }

    @Test("Nothing is captured while paused, including what was copied before resuming")
    func paused() async throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        history.isPaused = true
        pasteboard.clearContents()
        pasteboard.setString("while paused", forType: .string)
        try await Task.sleep(for: .seconds(3 * ClipboardHistory.pollInterval))
        #expect(history.items.isEmpty)

        history.isPaused = false
        try await Task.sleep(for: .seconds(3 * ClipboardHistory.pollInterval))
        #expect(history.items.isEmpty)

        pasteboard.clearContents()
        pasteboard.setString("after resuming", forType: .string)
        #expect(await waitUntil { !history.items.isEmpty })
        #expect(history.items.map(\.text) == ["after resuming"])
    }

    @Test("The Copied flag clears after Theme.Motion.copiedFlash, and on stop()")
    func copiedFlash() async throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start() // copy() before start() is ignored (it would overwrite the saved history)
        let item = makeItem("flash")
        history.copy(item)
        #expect(history.copiedItemID == item.id)
        #expect(await waitUntil(timeout: .seconds(Theme.Motion.copiedFlash + 3)) { history.copiedItemID == nil })

        history.copy(item)
        #expect(history.copiedItemID == item.id)
        history.stop()
        #expect(history.copiedItemID == nil)
    }

    @Test("remove() deletes one entry and persists; unknown ids change nothing")
    func remove() throws {
        let sandbox = try Sandbox()
        let a = makeItem("a"), b = makeItem("b"), c = makeItem("c")
        try sandbox.writeHistory([a, b, c])
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }

        history.remove(b.id)
        #expect(history.items.map(\.id) == [a.id, c.id])
        #expect(try sandbox.stored().map(\.id) == [a.id, c.id])
        history.remove(UUID())
        #expect(history.items.map(\.id) == [a.id, c.id])
    }

    @Test("clear() empties the history and persists it")
    func clear() throws {
        let sandbox = try Sandbox()
        try sandbox.writeHistory([makeItem("a"), makeItem("b")])
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        #expect(history.items.count == 2)
        history.clear()
        #expect(history.items.isEmpty)
        #expect(try sandbox.stored().isEmpty)
        history.stop()

        let reopened = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        reopened.start()
        defer { reopened.stop() }
        #expect(reopened.items.isEmpty)
    }

    @Test("History is saved to <dir>/clipboard.json and reloaded by a new instance")
    func persists() throws {
        let sandbox = try Sandbox()
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        let png = try pngData()
        let items = [
            makeItem("plain", sourceApp: "Notes"),
            makeItem("https://example.com", kind: .link, sourceApp: nil),
            makeItem("/Users/Shared/x.txt", kind: .file, sourceApp: "Finder"),
            makeItem("Image 4×3", kind: .image, sourceApp: "Preview", imageData: png),
            makeItem("let x = 1", kind: .code, sourceApp: "Xcode"),
        ]
        for item in items { history.copy(item) }
        let saved = history.items
        history.stop()

        let reopened = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        #expect(reopened.items.isEmpty) // loads on start()
        reopened.start()
        defer { reopened.stop() }
        #expect(reopened.items.map(\.id) == items.reversed().map(\.id))
        #expect(reopened.items.map(\.kind) == saved.map(\.kind))
        #expect(reopened.items.map(\.text) == saved.map(\.text))
        #expect(reopened.items.map(\.sourceApp) == saved.map(\.sourceApp))
        #expect(reopened.items.map(\.imageDigest) == saved.map(\.imageDigest))
        let image = try #require(reopened.items.first { $0.kind == .image })
        #expect(reopened.imageData(for: image) == png)
        for (loaded, original) in zip(reopened.items, saved) {
            #expect(abs(loaded.copiedAt.timeIntervalSince(original.copiedAt)) < 0.001)
        }
    }

    @Test("Loading keeps at most `limit` entries, newest first")
    func loadCapped() throws {
        let sandbox = try Sandbox()
        let stored = (0..<60).map { makeItem("item \($0)") }
        try sandbox.writeHistory(stored)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }
        #expect(history.items.map(\.id) == stored.prefix(50).map(\.id))
    }

    @Test("An unreadable clipboard.json starts an empty history")
    func corruptHistory() throws {
        let sandbox = try Sandbox()
        try Data("not json".utf8).write(to: sandbox.historyFile)
        let pasteboard = makePasteboard()
        defer { pasteboard.releaseGlobally() }
        let history = ClipboardHistory(pasteboard: pasteboard, directory: sandbox.root, defaults: sandbox.defaults)
        history.start()
        defer { history.stop() }
        #expect(history.items.isEmpty)
    }
}

@Suite("ClipboardHistory heuristics after review")
struct ClipboardHeuristicReviewTests {
    @Test("Prose with stray code-ish fragments is text", arguments: [
        "Please let me know; I can return it tomorrow.",
        "Groceries:\n    - milk\n    - eggs",
        "Flights: NYC -> LAX; LAX -> SFO and then home",
    ])
    func prose(_ s: String) {
        #expect(!ClipboardHistory.looksLikeCode(s))
    }

    @Test("Common snippets copied from docs are code", arguments: [
        "git commit -m \"Fix\" && git push",
        "npm install --save-dev typescript",
        "$ brew install swiftlint",
        "let total = items.count",
        "print(\"hello\")",
        "<div class=\"card\">Hi</div>",
        "SELECT * FROM users WHERE id = 1",
    ])
    func snippets(_ s: String) {
        #expect(ClipboardHistory.looksLikeCode(s))
    }

    @Test("Secret-looking tokens are flagged; ordinary strings aren't")
    func secrets() {
        #expect(ClipboardHistory.looksLikeSecret("hunter2-Correct-Horse!"))
        #expect(ClipboardHistory.looksLikeSecret("sk_live_51HxAbCdEfGh12345"))
        #expect(!ClipboardHistory.looksLikeSecret("hello world this is text"))
        #expect(!ClipboardHistory.looksLikeSecret("https://example.com/a?b=C1"))
        #expect(!ClipboardHistory.looksLikeSecret("/Users/Shared/File-1.txt"))
        #expect(!ClipboardHistory.looksLikeSecret("short1A!"))
        #expect(!ClipboardHistory.looksLikeSecret("abcdefabcdef123456")) // two classes
    }

    @Test("mailto: needs an address to be a link")
    func mailto() {
        #expect(ClipboardHistory.kind(of: "mailto:", sourceBundleID: nil) != .link)
        #expect(ClipboardHistory.kind(of: "mailto:me@example.com", sourceBundleID: nil) == .link)
    }

    @Test("A pasteboard holding only a URL (no plain text) is captured as a link")
    func urlOnly() throws {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("NotchTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.writeObjects([NSURL(string: "https://apple.com")!])
        let item = try #require(ClipboardHistory.capture(from: pasteboard, sourceBundleID: nil, sourceName: nil, at: Date()))
        #expect(item.kind == .link)
        #expect(item.text.hasPrefix("https://apple.com"))
    }
}
