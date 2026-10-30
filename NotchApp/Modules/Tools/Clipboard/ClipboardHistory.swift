import AppKit
import ApplicationServices
import Observation
import os

/// One captured clipboard entry (SPEC §2.2 Tools › Clipboard).
struct ClipboardItem: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case text, code, link, file, image }

    let id: UUID
    let kind: Kind
    /// Text, URL string, file path(s) (newline-separated), or "Image 1280×800".
    let text: String
    /// Name of the app that was frontmost when it was copied ("Xcode", "Safari").
    let sourceApp: String?
    let copiedAt: Date
    /// Full image data (PNG) for images, so copying it back restores the image. Not part of
    /// `clipboard.json`: stored once per image in its own file.
    let imageData: Data?
    /// Looks like a secret (password/token): shown this session, never written to disk.
    var isSensitive = false
    /// Pinned snippets stay at the top, aren't evicted and survive Clear.
    var isPinned = false
    /// The formatted (RTF) version of copied text, restored unless pasting as plain text. Like
    /// images, stored in its own file rather than in `clipboard.json`.
    var richText: Data?

    init(id: UUID, kind: Kind, text: String, sourceApp: String?, copiedAt: Date, imageData: Data?, isSensitive: Bool = false,
         isPinned: Bool = false, richText: Data? = nil) {
        self.id = id
        self.kind = kind
        self.text = text
        self.sourceApp = sourceApp
        self.copiedAt = copiedAt
        self.imageData = imageData
        self.isSensitive = isSensitive
        self.isPinned = isPinned
        self.richText = richText
    }

    private enum CodingKeys: String, CodingKey { case id, kind, text, sourceApp, copiedAt, pinned }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(UUID.self, forKey: .id), kind: try c.decode(Kind.self, forKey: .kind),
                  text: try c.decode(String.self, forKey: .text), sourceApp: try c.decodeIfPresent(String.self, forKey: .sourceApp),
                  copiedAt: try c.decode(Date.self, forKey: .copiedAt), imageData: nil,
                  isPinned: try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false)
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(text, forKey: .text)
        try c.encodeIfPresent(sourceApp, forKey: .sourceApp)
        try c.encode(copiedAt, forKey: .copiedAt)
        if isPinned { try c.encode(true, forKey: .pinned) }
    }

    /// The same content (text and image), wherever it was copied from.
    func sameContent(as other: ClipboardItem) -> Bool { text == other.text && imageData == other.imageData }
}

/// Clipboard history. Polls `NSPasteboard.general.changeCount` every 0.5 s while running (the
/// app's one intentional poll, CLAUDE.md); never stores concealed/transient/auto-generated
/// pasteboard types or anything copied from a password manager.
@MainActor
@Observable
final class ClipboardHistory {
    /// Newest first, capped at `limit`.
    private(set) var items: [ClipboardItem] = []
    /// Shows "Copied" on this item for `Theme.Motion.copiedFlash`.
    private(set) var copiedItemID: UUID?
    /// That copy was plain text on purpose (⇧-click, the menu, or formatting dropped by Settings):
    /// the row says "Plain Copied".
    private(set) var copiedPlain = false
    var isPaused: Bool {
        didSet {
            UserDefaults.standard.set(isPaused, forKey: Self.pausedKey)
            if !isPaused { lastChangeCount = pasteboard.changeCount } // don't capture what was copied while paused
        }
    }
    private static let pausedKey = "clipboardPaused"
    /// Settings › Tools: paste everything as plain text (formatting is dropped).
    static let plainTextKey = "clipboardPlainText"
    /// The panel's search field; filters `visibleItems`.
    var query = ""

    /// Pinned first, then the rest, filtered by `query` (text or source app).
    var visibleItems: [ClipboardItem] { Self.visible(items, query: query) }

    /// Called after ⌥-click paste so the panel can get out of the way.
    @ObservationIgnored var onPasted: (() -> Void)?

    static let limit = 50
    static let pollInterval: TimeInterval = 0.5
    /// An emptied clipboard within this long of the newest copy removes that copy.
    static let autoClearWindow: TimeInterval = 180
    /// Larger images are skipped (memory, disk).
    nonisolated static let maxImageBytes = 25 * 1024 * 1024
    /// Larger formatted text keeps only its plain version.
    nonisolated static let maxRichTextBytes = 1024 * 1024

    @ObservationIgnored private let pasteboard: NSPasteboard
    @ObservationIgnored private let fileURL: URL
    @ObservationIgnored private let imagesDirectory: URL
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastChangeCount = 0
    @ObservationIgnored private var copiedFlashTask: Task<Void, Never>?
    @ObservationIgnored private var thumbnails: [UUID: NSImage] = [:]

    /// Pasteboard markers apps set for secrets/ephemeral data (nspasteboard.org conventions).
    nonisolated static let skippedTypes: Set<String> = [
        "org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType", "org.nspasteboard.AutoGeneratedType",
        "com.agilebits.onepassword", "de.petermaurer.TransientPasteboardType",
    ]
    /// Password managers, in case one doesn't mark its copies as concealed.
    nonisolated static let ignoredApps: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.apple.Passwords", "com.apple.keychainaccess", "com.lastpass.lastpassmacdesktop", "in.sinew.Enpass-Desktop",
    ]
    /// Text copied from these apps is shown as code.
    nonisolated static let codeApps: Set<String> = [
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.apple.Terminal",
        "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.sublimetext.4", "com.jetbrains.intellij", "com.github.GitHubClient",
    ]

    init(pasteboard: NSPasteboard = .general, directory: URL = TodoStore.defaultDirectory()) {
        self.pasteboard = pasteboard
        fileURL = directory.appendingPathComponent("clipboard.json")
        imagesDirectory = directory.appendingPathComponent("ClipboardImages", isDirectory: true)
        isPaused = UserDefaults.standard.bool(forKey: Self.pausedKey)
    }

    func start() {
        guard timer == nil else { return }
        isStarted = true
        load()
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        timer.tolerance = 0.2 // let the system coalesce wake-ups
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        isStarted = false
        timer?.invalidate()
        timer = nil
        copiedFlashTask?.cancel()
        copiedItemID = nil
        thumbnails = [:]
    }

    // MARK: Capture

    private func poll() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard !isPaused else { return }
        // Password managers clear the clipboard shortly after copying a secret. If that's what
        // just happened, the newest entry was probably that secret: drop it.
        if (pasteboard.types ?? []).isEmpty {
            if let newest = items.first, Date().timeIntervalSince(newest.copiedAt) < Self.autoClearWindow {
                remove(newest.id)
            }
            return
        }
        let front = NSWorkspace.shared.frontmostApplication
        guard let item = Self.capture(from: pasteboard, sourceBundleID: front?.bundleIdentifier,
                                      sourceName: front?.localizedName, at: Date()) else { return }
        insert(item)
    }

    private func insert(_ item: ClipboardItem) {
        items = Self.inserting(item, into: items, limit: Self.limit)
        if let data = item.imageData { writeImage(data, for: item.id) }
        if let rtf = item.richText, !item.isSensitive { writeRichText(rtf, for: item.id) }
        save()
    }

    /// Reads the pasteboard into an item, or nil if it must not be stored / has nothing usable.
    nonisolated static func capture(from pasteboard: NSPasteboard, sourceBundleID: String?, sourceName: String?, at date: Date) -> ClipboardItem? {
        let types = Set((pasteboard.types ?? []).map(\.rawValue))
        guard types.isDisjoint(with: skippedTypes), !(sourceBundleID.map(ignoredApps.contains) ?? false) else { return nil }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return ClipboardItem(id: UUID(), kind: .file, text: urls.map(\.path).joined(separator: "\n"),
                                 sourceApp: sourceName, copiedAt: date, imageData: nil)
        }
        if let string = pasteboard.string(forType: .string), !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let kind = kind(of: string, sourceBundleID: sourceBundleID)
            let rtf = kind == .link ? nil : pasteboard.data(forType: .rtf).flatMap { $0.count <= maxRichTextBytes ? $0 : nil }
            return ClipboardItem(id: UUID(), kind: kind, text: string,
                                 sourceApp: sourceName, copiedAt: date, imageData: nil,
                                 isSensitive: looksLikeSecret(string), richText: rtf)
        }
        // Some apps copy a link only as a URL, without plain text.
        if let url = (pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL])?.first, !url.isFileURL {
            return ClipboardItem(id: UUID(), kind: .link, text: url.absoluteString, sourceApp: sourceName, copiedAt: date, imageData: nil)
        }
        if let image = NSImage(pasteboard: pasteboard), let png = image.pngData(), png.count <= maxImageBytes {
            let size = image.representations.first.map { "\($0.pixelsWide)×\($0.pixelsHigh)" } ?? ""
            return ClipboardItem(id: UUID(), kind: .image, text: "Image \(size)".trimmingCharacters(in: .whitespaces),
                                 sourceApp: sourceName, copiedAt: date, imageData: png)
        }
        return nil
    }

    // MARK: Pure helpers (unit-tested)

    nonisolated static func kind(of string: String, sourceBundleID: String?) -> ClipboardItem.Kind {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.contains(where: \.isWhitespace), let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
           ["http", "https", "mailto", "ftp"].contains(scheme),
           url.host != nil || (scheme == "mailto" && trimmed.count > "mailto:".count) {
            return .link
        }
        if let sourceBundleID, codeApps.contains(sourceBundleID) { return .code }
        return looksLikeCode(trimmed) ? .code : .text
    }

    /// Shell commands people copy from docs and web pages.
    nonisolated private static let commandWords: Set<String> = [
        "git", "npm", "npx", "yarn", "pnpm", "brew", "cd", "ls", "sudo", "curl", "wget", "docker", "python", "python3",
        "pip", "pip3", "swift", "xcodebuild", "xcrun", "make", "kubectl", "ssh", "scp", "cat", "echo", "export", "chmod",
        "mkdir", "rm", "mv", "cp", "grep", "find", "defaults", "open", "node", "go", "cargo", "rustc", "ruby", "gem", "bundle",
    ]

    nonisolated private static func matches(_ s: String, _ pattern: String) -> Bool {
        s.range(of: pattern, options: .regularExpression) != nil
    }

    /// Heuristic: strong code shapes win; sentence-like prose loses even with stray symbols.
    nonisolated static func looksLikeCode(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        let firstLine = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? s
        let firstWord = firstLine.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? ""

        // Strong signals: any one is enough.
        if s.hasPrefix("$ ") || s.hasPrefix("% ") { return true }
        if commandWords.contains(firstWord), firstLine.contains(" ") { return true }
        if matches(s, #"^\s*(let|var|const|func|def|class|struct|enum|import|return|if|for|while|fn|pub|SELECT|INSERT|UPDATE|DELETE|CREATE)\s"#)
            && matches(s, #"[=(){}:;*]"#) { return true }
        if matches(s, #"^\s*[A-Za-z_][A-Za-z0-9_.]*\(.*\)\s*;?\s*$"#) { return true }   // print("hello")
        if matches(s, #"<[A-Za-z][^>]*>.*</[A-Za-z]+>|<[A-Za-z][^>]*/>"#) { return true }  // markup
        if s.contains("&&") || s.contains(" | ") || s.contains("::") { return true }

        // Prose: several words, few code symbols relative to the words, and no brackets.
        let words = s.split(whereSeparator: \.isWhitespace).count
        let codeSymbols = s.filter { "{}[]();=<>$#@\\`|&*".contains($0) }.count
        let hasBrackets = s.contains { "{}()[]".contains($0) }
        if words >= 4, !hasBrackets, codeSymbols * 3 <= words { return false }

        // Weak signals: need two, or an indented block that also has code symbols.
        let signals = ["{", "}", ";", "=>", "->", "==", "!=", "()", "</", "/*", "//"]
        let hits = signals.reduce(0) { $0 + (s.contains($1) ? 1 : 0) }
        let indented = s.split(separator: "\n").filter { $0.hasPrefix("    ") || $0.hasPrefix("\t") }.count
        return hits >= 2 || (indented >= 2 && codeSymbols >= 2) || (hits >= 1 && !s.contains(" ") && codeSymbols >= 1)
    }

    /// One token of 12–128 characters mixing at least three of lower/upper/digit/symbol, that
    /// isn't a URL or path: probably a password or API key. Kept in memory only.
    nonisolated static func looksLikeSecret(_ s: String) -> Bool {
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (12...128).contains(trimmed.count), !trimmed.contains(where: \.isWhitespace),
              !trimmed.contains("://"), !trimmed.hasPrefix("/"), !trimmed.hasPrefix("~") else { return false }
        let classes = [
            trimmed.contains(where: \.isLowercase), trimmed.contains(where: \.isUppercase),
            trimmed.contains(where: \.isNumber), trimmed.contains { !$0.isLetter && !$0.isNumber },
        ].filter { $0 }.count
        return classes >= 3
    }

    /// Newest first; an identical entry moves to the top instead of duplicating; capped (pinned
    /// entries don't count toward the cap, and copying a pinned snippet again leaves it as it is).
    nonisolated static func inserting(_ item: ClipboardItem, into items: [ClipboardItem], limit: Int) -> [ClipboardItem] {
        if items.contains(where: { $0.isPinned && $0.sameContent(as: item) }) { return items }
        // The same text copied from different apps (code in Xcode, text in Notes) is one entry.
        var result = items.filter { !$0.sameContent(as: item) }
        result.insert(item, at: 0)
        return capped(result, limit: limit)
    }

    /// Every pinned entry plus the first `limit` others.
    nonisolated static func capped(_ items: [ClipboardItem], limit: Int) -> [ClipboardItem] {
        var unpinned = 0
        return items.filter { entry in
            if entry.isPinned { return true }
            unpinned += 1
            return unpinned <= limit
        }
    }

    /// Pinned first (in their order), then the rest; matching `query` when it isn't blank.
    nonisolated static func visible(_ items: [ClipboardItem], query: String) -> [ClipboardItem] {
        let needle = query.trimmingCharacters(in: .whitespaces)
        let matching = needle.isEmpty ? items : items.filter {
            $0.text.localizedCaseInsensitiveContains(needle) || ($0.sourceApp?.localizedCaseInsensitiveContains(needle) ?? false)
        }
        return matching.filter(\.isPinned) + matching.filter { !$0.isPinned }
    }

    // MARK: Actions

    /// Puts the item back on the pasteboard (without re-capturing it) and moves it to the top.
    /// Formatted text keeps its formatting unless `plain` (or Settings › Tools says always plain).
    func copy(_ item: ClipboardItem, plain: Bool = false) {
        // Before start() the saved history isn't loaded; saving now would overwrite it.
        guard isStarted else { return }
        pasteboard.clearContents()
        switch item.kind {
        case .file:
            let urls = item.text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) as NSURL }
            pasteboard.writeObjects(urls)
        case .image:
            if let data = item.imageData, let image = NSImage(data: data) { pasteboard.writeObjects([image]) }
        case .link:
            pasteboard.setString(item.text, forType: .string)
            if let url = URL(string: item.text) { pasteboard.setString(url.absoluteString, forType: .URL) }
        case .text, .code:
            let alwaysPlain = UserDefaults.standard.bool(forKey: Self.plainTextKey)
            if !plain, !alwaysPlain, let rtf = item.richText { pasteboard.setData(rtf, forType: .rtf) }
            pasteboard.setString(item.text, forType: .string)
        }
        lastChangeCount = pasteboard.changeCount // our own write: don't capture it
        let isText = item.kind == .text || item.kind == .code
        let droppedFormatting = isText && item.richText != nil && UserDefaults.standard.bool(forKey: Self.plainTextKey)
        if let data = item.imageData { writeImage(data, for: item.id) }
        items = Self.inserting(ClipboardItem(id: item.id, kind: item.kind, text: item.text, sourceApp: item.sourceApp,
                                             copiedAt: Date(), imageData: item.imageData, isSensitive: item.isSensitive,
                                             isPinned: item.isPinned, richText: item.richText),
                               into: items, limit: Self.limit)
        save()
        flashCopied(item.id, plain: isText && (plain || droppedFormatting))
    }

    /// Copies it, then pastes into the frontmost app (⌥-click) by posting ⌘V. Needs
    /// Accessibility permission; returns false (and shows the system prompt) when not granted.
    @discardableResult
    func paste(_ item: ClipboardItem, plain: Bool = false) -> Bool {
        // The literal value of kAXTrustedCheckOptionPrompt (the global isn't concurrency-safe in Swift 6).
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(options) else { return false }
        copy(item, plain: plain)
        onPasted?()
        // Give the panel a moment to close and the pasteboard to settle.
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            Self.postCommandV()
        }
        return true
    }

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let v = CGKeyCode(9) // kVK_ANSI_V
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: keyDown)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }

    func remove(_ id: UUID) {
        guard isStarted else { return }
        items.removeAll { $0.id == id }
        thumbnails[id] = nil
        save()
    }

    /// Removes everything except pinned snippets.
    func clear() {
        guard isStarted else { return }
        items = items.filter(\.isPinned)
        thumbnails = thumbnails.filter { id, _ in items.contains { $0.id == id } }
        save()
    }

    func togglePin(_ id: UUID) {
        guard isStarted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        save()
    }

    /// Small thumbnail for image items, decoded once (never the full-size image).
    func image(for item: ClipboardItem) -> NSImage? {
        if let cached = thumbnails[item.id] { return cached }
        guard let data = item.imageData, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Already small: use it as is (the thumbnailer would upscale).
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? .max
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? .max
        if max(width, height) <= 128, let image = NSImage(data: data) {
            thumbnails[item.id] = image
            return image
        }
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceThumbnailMaxPixelSize: 128,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        thumbnails[item.id] = image
        return image
    }

    private func flashCopied(_ id: UUID, plain: Bool) {
        copiedItemID = id
        copiedPlain = plain
        copiedFlashTask?.cancel()
        copiedFlashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.copiedFlash))
            guard !Task.isCancelled else { return }
            self?.copiedItemID = nil
        }
    }

    // MARK: Persistence
    //
    // `clipboard.json` holds the text entries (secret-looking ones are left out); each image is
    // written once to `ClipboardImages/<id>.png` when captured, formatted text to `<id>.rtf`. Both are owner-only and excluded
    // from Time Machine.

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder.shelf.decode([ClipboardItem].self, from: data) else { return }
        items = Self.capped(stored, limit: Self.limit).compactMap { item in
            guard item.kind == .image else {
                var item = item
                item.richText = try? Data(contentsOf: richTextURL(for: item.id))
                return item
            }
            guard let image = try? Data(contentsOf: imageURL(for: item.id)) else { return nil }
            return ClipboardItem(id: item.id, kind: item.kind, text: item.text, sourceApp: item.sourceApp,
                                 copiedAt: item.copiedAt, imageData: image, isPinned: item.isPinned)
        }
    }

    private func save() {
        guard isStarted else { return }
        let persisted = items.filter { !$0.isSensitive }
        let keep = Set(persisted.filter { $0.kind == .image }.map { imageURL(for: $0.id).lastPathComponent }
            + persisted.filter { $0.richText != nil }.map { richTextURL(for: $0.id).lastPathComponent })
        do {
            try Self.makePrivateDirectory(fileURL.deletingLastPathComponent())
            try JSONEncoder.shelf.encode(persisted).write(to: fileURL, options: .atomic)
            try Self.protect(fileURL)
        } catch {
            Logger.tools.error("Saving clipboard history failed: \(error.localizedDescription)")
        }
        // Delete images whose entries are gone (evicted, removed, cleared).
        let fm = FileManager.default
        for file in (try? fm.contentsOfDirectory(atPath: imagesDirectory.path)) ?? [] where !keep.contains(file) {
            try? fm.removeItem(at: imagesDirectory.appendingPathComponent(file))
        }
    }

    private func imageURL(for id: UUID) -> URL {
        imagesDirectory.appendingPathComponent("\(id.uuidString).png")
    }

    private func richTextURL(for id: UUID) -> URL {
        imagesDirectory.appendingPathComponent("\(id.uuidString).rtf")
    }

    private func writeRichText(_ data: Data, for id: UUID) {
        let url = richTextURL(for: id)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try Self.makePrivateDirectory(imagesDirectory)
            try data.write(to: url, options: .atomic)
            try Self.protect(url)
        } catch {
            Logger.tools.error("Saving formatted clipboard text failed: \(error.localizedDescription)")
        }
    }

    /// Written once per image (at capture), so later saves never rewrite image bytes.
    private func writeImage(_ data: Data, for id: UUID) {
        let url = imageURL(for: id)
        guard !FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            try Self.makePrivateDirectory(imagesDirectory)
            try data.write(to: url, options: .atomic)
            try Self.protect(url)
        } catch {
            Logger.tools.error("Saving a clipboard image failed: \(error.localizedDescription)")
        }
    }

    nonisolated private static func makePrivateDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try protect(url)
    }

    /// Owner-only permissions and no Time Machine backups (clipboard contents are private).
    nonisolated private static func protect(_ url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: url.hasDirectoryPath ? 0o700 : 0o600], ofItemAtPath: url.path)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try mutable.setResourceValues(values)
    }
}

private extension NSImage {
    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
