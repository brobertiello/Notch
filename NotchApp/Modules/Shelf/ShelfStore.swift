import AppKit
import Observation
import QuickLookThumbnailing
import os

/// Shelf contents: copies of dropped files under Application Support, an index on disk,
/// expiry, and thumbnails. Views read it; `ShelfModule` starts/stops it.
///
/// Files are copied (APFS clones, so instant and space-free on the same volume) rather than
/// referenced, so the shelf keeps working if the original is moved or deleted.
@MainActor
@Observable
final class ShelfStore {
    /// Newest first.
    private(set) var items: [ShelfItem] = []
    /// QuickLook thumbnails by item id, generated on demand (`requestThumbnail`).
    private(set) var thumbnails: [UUID: NSImage] = [:]
    /// Short status line for the page ("AirDrop isn't available", "Couldn't add 1 file").
    private(set) var message: String?
    /// Items being converted, resized, compressed or zipped (their tiles show it).
    private(set) var busy: Set<UUID> = []
    /// Items expire this long after being added (SPEC: 1 day by default; Settings › Shelf).
    var lifetime: TimeInterval {
        didSet { if isStarted { sweepExpired() } }
    }

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var isStarted = false
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var messageTask: Task<Void, Never>?
    /// Convert / compress / zip actions still running (see `run`).
    @ObservationIgnored private var actions: [UUID: Task<URL, Error>] = [:]
    @ObservationIgnored private var thumbnailRequests: Set<UUID> = []
    /// Pixel width each cached thumbnail was generated at (regenerated if a bigger view asks).
    @ObservationIgnored private var thumbnailWidths: [UUID: CGFloat] = [:]
    /// Bumped by stop() and clear(): copies queued or finishing under an older epoch are
    /// discarded instead of landing on a shelf that was cleared or disabled meanwhile.
    @ObservationIgnored private let epoch = CopyEpoch()

    /// One file at a time, off the main thread and off Swift's cooperative pool (a big
    /// cross-volume copy would otherwise pin a concurrency worker).
    private static let copyQueue = DispatchQueue(label: "com.brobertiello.notch.shelf-copy", qos: .userInitiated)

    private static let indexName = "index.json"
    private static let messageDuration: Duration = .seconds(3)

    init(directory: URL, lifetime: TimeInterval, now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.lifetime = lifetime
        self.now = now
    }

    /// `~/Library/Application Support/Notch/Shelf`
    static func defaultDirectory() -> URL {
        URL.applicationSupportDirectory.appendingPathComponent("Notch/Shelf", isDirectory: true)
    }

    // MARK: Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        load()
        sweepExpired()
    }

    func stop() {
        guard isStarted else { return }
        isStarted = false
        epoch.advance()
        expiryTask?.cancel()
        expiryTask = nil
        messageTask?.cancel()
        message = nil
        // Conversions, exports and zips still running: cancel them, and ignore what they return.
        actions.values.forEach { $0.cancel() }
        actions = [:]
        busy = []
        // Thumbnails are cheap to regenerate; don't hold the memory while disabled.
        thumbnails = [:]
        thumbnailRequests = []
        thumbnailWidths = [:]
    }

    // MARK: Editing

    /// Copies the files onto the shelf, one at a time; each item appears as soon as its copy
    /// finishes. Folders are copied whole. Files already on the shelf (dragged out and back in)
    /// are ignored. `moving` moves instead of copying (for files staged from a file promise).
    func add(_ urls: [URL], moving: Bool = false) {
        guard isStarted else { return }
        // (A plain loop in a nonisolated helper: a filter closure here crashed the Swift 6.2
        // optimizer's ClosureLifetimeFixup pass.)
        let sources = Self.excludingShelfFiles(urls, directory: directory)
        guard !sources.isEmpty else { return }
        let directory = directory
        let epoch = epoch
        let generation = epoch.current
        // Strictly ordered timestamps: each drop is later than the previous one, and within a
        // drop the first file is newest, so "newest first" keeps the dropped order everywhere
        // (including after a restart), however the copies finish.
        let base = max(now(), lastBatchTime.map { $0.addingTimeInterval(0.001) } ?? .distantPast)
        lastBatchTime = base
        nextBatchID += 1
        let batchID = nextBatchID
        batches[batchID] = (remaining: sources.count, failures: 0)
        for (index, source) in sources.enumerated() {
            let addedAt = base.addingTimeInterval(-Double(index) * 0.000_001)
            Self.copyQueue.async {
                let result = epoch.current == generation
                    ? Self.copyOne(source, into: directory, addedAt: addedAt, moving: moving)
                    : nil
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.copyDidFinish(result, batchID: batchID, generation: generation, directory: directory)
                    }
                }
            }
        }
    }

    private func copyDidFinish(_ result: ShelfItem?, batchID: Int, generation: Int, directory: URL) {
        let current = isStarted && epoch.current == generation
        if var batch = batches[batchID] {
            batch.remaining -= 1
            if result == nil, current { batch.failures += 1 }
            batches[batchID] = batch.remaining > 0 ? batch : nil
            if batch.remaining == 0, batch.failures > 0 {
                flash("Couldn't add \(batch.failures) \(batch.failures == 1 ? "item" : "items")")
            }
        }
        guard let result else { return }
        // Cleared or disabled while copying: throw the copy away.
        guard current else {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(result.id.uuidString, isDirectory: true))
            return
        }
        items = (items + [result]).sorted { $0.addedAt > $1.addedAt }
        save()
        scheduleExpiry()
    }

    func remove(_ id: UUID) {
        guard isStarted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items.remove(at: index)
        deleteStorage(for: [id])
        save()
        scheduleExpiry()
    }

    /// Removes everything except pinned items.
    func clear() {
        // Before start() the index isn't loaded; saving now would overwrite it with nothing.
        guard isStarted else { return }
        epoch.advance()
        let ids = items.filter { !$0.isPinned }.map(\.id)
        items.removeAll { !$0.isPinned }
        deleteStorage(for: ids)
        save()
        scheduleExpiry()
    }

    /// Drops items whose file is gone — e.g. Finder moved a dragged-out tile instead of copying
    /// it. Called whenever the shelf is shown.
    func pruneMissingFiles() {
        guard isStarted else { return }
        let fm = FileManager.default
        let missing = items.filter { !fm.fileExists(atPath: fileURL(for: $0).path) }
        guard !missing.isEmpty else { return }
        let ids = Set(missing.map(\.id))
        items.removeAll { ids.contains($0.id) }
        deleteStorage(for: Array(ids))
        save()
        scheduleExpiry()
    }

    /// Location of the shelf's copy of the item (for drag-out, AirDrop, Quick Look).
    func fileURL(for item: ShelfItem) -> URL {
        Self.fileURL(for: item, in: directory)
    }

    // MARK: Item actions

    func togglePin(_ id: UUID) {
        guard isStarted, let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].isPinned.toggle()
        save()
        scheduleExpiry()
    }

    func copyPath(_ item: ShelfItem) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(fileURL(for: item).path, forType: .string)
        flash("Copied the path of \(item.fileName)")
    }

    func convert(_ item: ShelfItem, to format: ShelfImageFormat) {
        let source = fileURL(for: item)
        run("Converting \(item.fileName) to \(format.label)…", items: [item]) {
            try ShelfConversions.convertImage(source, to: format)
        }
    }

    func resize(_ item: ShelfItem, _ resize: ShelfResize) {
        let source = fileURL(for: item)
        let format = ShelfImageFormat(fileName: item.fileName) ?? .png
        run("Resizing \(item.fileName)…", items: [item]) {
            try ShelfConversions.convertImage(source, to: format, resize: resize)
        }
    }

    func compressVideo(_ item: ShelfItem, _ preset: ShelfVideoPreset) {
        let source = fileURL(for: item)
        run("Compressing \(item.fileName)…", items: [item]) {
            try await ShelfConversions.compressVideo(source, preset: preset)
        }
    }

    /// One item zips under its own name; several into "Shelf.zip".
    func zip(_ selection: [ShelfItem]) {
        guard !selection.isEmpty else { return }
        let sources = selection.map(fileURL(for:))
        let name = selection.count == 1 ? selection[0].fileName : "Shelf"
        run("Zipping \(selection.count == 1 ? selection[0].fileName : "\(selection.count) items")…", items: selection) {
            try ShelfConversions.zip(sources, name: name)
        }
    }

    /// Dropped on the notch's Zip zone: one archive of the files, wherever they are.
    func zipFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let name = urls.count == 1 ? urls[0].lastPathComponent : "Archive"
        run("Zipping \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files")…", items: []) {
            try ShelfConversions.zip(urls, name: name)
        }
    }

    /// Dropped on the To JPEG / Compress zone: each file converted, results on the Shelf.
    func convertFiles(_ urls: [URL], to zone: DropZone) {
        for url in urls {
            switch zone {
            case .toJPEG:
                run("Converting \(url.lastPathComponent) to JPEG…", items: []) { try ShelfConversions.convertImage(url, to: .jpeg) }
            case .compressVideo:
                run("Compressing \(url.lastPathComponent)…", items: []) { try await ShelfConversions.compressVideo(url, preset: .h264720) }
            default:
                break
            }
        }
    }

    /// Runs one action off the main actor and puts its result on the Shelf.
    func run(_ status: String, items selection: [ShelfItem], work: @escaping @Sendable () async throws -> URL) {
        guard isStarted else { return }
        let ids = selection.map(\.id)
        busy.formUnion(ids)
        message = status
        messageTask?.cancel()
        let actionID = UUID()
        // The work runs detached (off the main actor); `actions` keeps the handle so `stop()`
        // can cancel it.
        let job = Task.detached(priority: .userInitiated) { try await work() }
        actions[actionID] = job
        Task { [weak self] in
            let result = await job.result
            guard let self else { return }
            // Stopped (or stopped and restarted) meanwhile: the result belongs to nothing.
            guard actions.removeValue(forKey: actionID) != nil else {
                if case .success(let url) = result { Self.discard(url) }
                return
            }
            busy.subtract(ids)
            switch result {
            case .success(let url):
                add([url], moving: true)
                flash("Added \(url.lastPathComponent)")
            case .failure(let error):
                flash("Couldn't do that: \(error.localizedDescription)")
            }
        }
    }

    /// Removes an action's result that will never reach the Shelf, with its work folder.
    private nonisolated static func discard(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        guard folder.lastPathComponent.hasPrefix("NotchShelf-") else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: AirDrop

    /// Opens the AirDrop sheet for every item. Returns false when AirDrop can't take them.
    @discardableResult
    func airDropAll() -> Bool {
        guard !items.isEmpty else { return false }
        let shared = AirDrop.share(items.map(fileURL(for:)))
        if !shared { flash("AirDrop isn't available") }
        return shared
    }

    func flash(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task { [weak self] in
            try? await Task.sleep(for: Self.messageDuration)
            guard !Task.isCancelled else { return }
            self?.message = nil
        }
    }

    /// In-flight drops: copies left and failures so far (reported once the drop finishes).
    @ObservationIgnored private var batches: [Int: (remaining: Int, failures: Int)] = [:]
    @ObservationIgnored private var nextBatchID = 0
    @ObservationIgnored private var lastBatchTime: Date?

    // MARK: Thumbnails

    /// `size` is in pixels (the view's point size × its display scale). A thumbnail made for a
    /// small view is regenerated when a noticeably bigger one asks.
    func requestThumbnail(for item: ShelfItem, size: CGSize) {
        let id = item.id
        guard isStarted, !item.isDirectory, !thumbnailRequests.contains(id) else { return }
        if thumbnails[id] != nil, let width = thumbnailWidths[id], size.width <= width * 1.25 { return }
        thumbnailRequests.insert(id)
        let request = QLThumbnailGenerator.Request(
            fileAt: fileURL(for: item), size: size, scale: 1,
            representationTypes: .thumbnail) // real previews only; others keep their type badge
        Task { [weak self] in
            let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard let self else { return }
            thumbnailRequests.remove(id)
            guard isStarted, items.contains(where: { $0.id == id }), let image = representation?.nsImage else { return }
            thumbnails[id] = image
            thumbnailWidths[id] = size.width
        }
    }

    // MARK: Persistence

    private var indexURL: URL { directory.appendingPathComponent(Self.indexName) }

    /// The folders are the source of truth for *what* is on the shelf; the index adds the
    /// metadata. Completed item folders are never deleted here: ones the index doesn't list
    /// (missing or unreadable index, a failed index write) are recovered. Only interrupted
    /// copies (`*.partial`) are removed.
    private func load() {
        let fm = FileManager.default
        var indexed: [ShelfItem] = []
        if fm.fileExists(atPath: indexURL.path) {
            do {
                indexed = try JSONDecoder.shelf.decode([ShelfItem].self, from: Data(contentsOf: indexURL))
            } catch {
                Logger.shelf.error("Shelf index unreadable (\(error.localizedDescription)); recovering from disk")
            }
        }
        let present = indexed.filter { fm.fileExists(atPath: fileURL(for: $0).path) }
        let known = Set(present.map(\.id))
        let recovered = Self.rebuildIndex(in: directory).filter { !known.contains($0.id) }
        items = (present + recovered).sorted { $0.addedAt > $1.addedAt }

        let entries = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for entry in entries where entry.pathExtension == Self.partialExtension {
            try? fm.removeItem(at: entry)
        }
        if !recovered.isEmpty || present.count != indexed.count { save() }
    }

    nonisolated static let partialExtension = "partial"

    private func save() {
        guard isStarted else { return }
        do {
            let data = try JSONEncoder.shelf.encode(items)
            try data.write(to: indexURL, options: .atomic)
        } catch {
            Logger.shelf.error("Saving the shelf index failed: \(error.localizedDescription)")
        }
    }

    private func deleteStorage(for ids: [UUID]) {
        for id in ids {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(id.uuidString, isDirectory: true))
            thumbnails[id] = nil
            thumbnailRequests.remove(id)
        }
    }

    // MARK: Expiry

    private func sweepExpired() {
        let (kept, expired) = Self.partitionExpired(items, lifetime: lifetime, now: now())
        if !expired.isEmpty {
            items = kept
            deleteStorage(for: expired.map(\.id))
            save()
        }
        scheduleExpiry()
    }

    /// One wake-up at the next expiry instead of a periodic sweep.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard isStarted, let next = items.filter({ !$0.isPinned }).map({ $0.expiresAt(after: lifetime) }).min() else { return }
        let delay = max(0, next.timeIntervalSince(now()))
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.sweepExpired()
        }
    }

    // MARK: Pure helpers (unit-tested)

    nonisolated static func partitionExpired(_ items: [ShelfItem], lifetime: TimeInterval, now: Date) -> (kept: [ShelfItem], expired: [ShelfItem]) {
        var kept: [ShelfItem] = [], expired: [ShelfItem] = []
        for item in items {
            if item.expiresAt(after: lifetime) <= now { expired.append(item) } else { kept.append(item) }
        }
        return (kept, expired)
    }

    /// Drops URLs that point at or inside the shelf's own directory (tiles dragged back in).
    nonisolated static func excludingShelfFiles(_ urls: [URL], directory: URL) -> [URL] {
        let root = directory.standardizedFileURL.path
        var result: [URL] = []
        for url in urls {
            let path = url.standardizedFileURL.path
            if path != root && !path.hasPrefix(root + "/") { result.append(url) }
        }
        return result
    }

    /// Reconstructs items from `<directory>/<uuid>/<single entry>` folders, dated by creation.
    nonisolated static func rebuildIndex(in directory: URL) -> [ShelfItem] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.creationDateKey])) ?? []
        return folders.compactMap { folder -> ShelfItem? in
            guard let id = UUID(uuidString: folder.lastPathComponent),
                  let entry = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                           options: .skipsHiddenFiles))?.first else { return nil }
            var isDirectory: ObjCBool = false
            fm.fileExists(atPath: entry.path, isDirectory: &isDirectory)
            let created = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? Date()
            return ShelfItem(id: id, fileName: entry.lastPathComponent, addedAt: created,
                             byteSize: byteSize(of: entry), isDirectory: isDirectory.boolValue)
        }
    }

    nonisolated static func fileURL(for item: ShelfItem, in directory: URL) -> URL {
        directory
            .appendingPathComponent(item.id.uuidString, isDirectory: true)
            .appendingPathComponent(item.fileName, isDirectory: item.isDirectory)
    }

    /// Copies (or moves) one source into `<directory>/<new id>/<name>`, staging it in
    /// `<new id>.partial` so a crash mid-copy never leaves a half item that looks complete.
    /// Returns nil if the source is missing or the copy fails.
    nonisolated static func copyOne(_ source: URL, into directory: URL, addedAt: Date, moving: Bool = false) -> ShelfItem? {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDirectory) else { return nil }
        let id = UUID()
        let staging = directory.appendingPathComponent("\(id.uuidString).\(partialExtension)", isDirectory: true)
        let final = directory.appendingPathComponent(id.uuidString, isDirectory: true)
        let name = source.lastPathComponent
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let staged = staging.appendingPathComponent(name, isDirectory: isDirectory.boolValue)
            if moving {
                try fm.moveItem(at: source, to: staged)
                discard(source) // the action's work folder, now empty
            } else {
                try fm.copyItem(at: source, to: staged) // clonefile on APFS
            }
            try fm.moveItem(at: staging, to: final)
            let item = ShelfItem(id: id, fileName: name, addedAt: addedAt, byteSize: 0, isDirectory: isDirectory.boolValue)
            return ShelfItem(id: id, fileName: name, addedAt: addedAt,
                             byteSize: byteSize(of: fileURL(for: item, in: directory)), isDirectory: item.isDirectory)
        } catch {
            Logger.shelf.error("Adding \(name, privacy: .private) failed: \(error.localizedDescription)")
            try? fm.removeItem(at: staging)
            return nil
        }
    }

    /// Copies each source in order (synchronously). Returns the new items and the failure count.
    nonisolated static func copy(_ sources: [URL], into directory: URL, addedAt: Date) -> ([ShelfItem], Int) {
        var added: [ShelfItem] = []
        var failures = 0
        for source in sources {
            if let item = copyOne(source, into: directory, addedAt: addedAt) { added.append(item) } else { failures += 1 }
        }
        return (added, failures)
    }

    /// Logical size in bytes; folders are summed recursively.
    nonisolated static func byteSize(of url: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
        var total: Int64 = 0
        let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        while let child = enumerator?.nextObject() as? URL {
            total += Int64((try? child.resourceValues(forKeys: keys))?.fileSize ?? 0)
        }
        return total
    }
}

/// A counter shared with the copy queue; reading/advancing is lock-protected.
final class CopyEpoch: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    var current: Int { lock.withLock { value } }
    func advance() { lock.withLock { value += 1 } }
}

/// AirDrop through the system sharing service.
///
/// Notch is an accessory app that's never active, so the AirDrop window would open behind the
/// front app; it activates first (the one intentional focus change) and gives focus back to the
/// previous app when the share finishes or fails.
@MainActor
final class AirDrop: NSObject, NSSharingServiceDelegate {
    /// Keeps the in-flight share (and its delegate) alive until it finishes.
    private static var current: AirDrop?

    private let service: NSSharingService
    private let previousApp: NSRunningApplication?

    private init(service: NSSharingService, previousApp: NSRunningApplication?) {
        self.service = service
        self.previousApp = previousApp
    }

    /// Returns false when AirDrop is unavailable or can't take these items.
    static func share(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, let service = NSSharingService(named: .sendViaAirDrop),
              service.canPerform(withItems: urls) else { return false }
        let share = AirDrop(service: service, previousApp: NSWorkspace.shared.frontmostApplication)
        service.delegate = share
        current = share
        // Start after the current event (a drop or click) has been handled: activating while
        // another app's drag session is still running can be refused.
        DispatchQueue.main.async {
            NSApp.activate()
            service.perform(withItems: urls)
        }
        return true
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didShareItems items: [Any]) {
        MainActor.assumeIsolated { finish() }
    }

    nonisolated func sharingService(_ sharingService: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        MainActor.assumeIsolated { finish() }
    }

    private func finish() {
        if let previousApp, previousApp != NSRunningApplication.current, !previousApp.isTerminated {
            previousApp.activate()
        }
        if Self.current === self { Self.current = nil }
    }
}

/// Dates are stored as seconds since 1970 (round-trips to well under a microsecond); ISO 8601 strings from older
/// indexes are still read.
extension JSONEncoder {
    static var shelf: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }
}

extension JSONDecoder {
    static var shelf: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let seconds = try? container.decode(Double.self) { return Date(timeIntervalSince1970: seconds) }
            let string = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            if let date = formatter.date(from: string) { return date }
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: string) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unreadable date \(string)")
        }
        return decoder
    }
}

extension Logger {
    static let shelf = Logger(subsystem: "com.brobertiello.notch", category: "shelf")
}
