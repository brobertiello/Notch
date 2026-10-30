import AppKit
import Observation
import os
import UniformTypeIdentifiers
import WebKit

/// Which downloads are refused outright: apps, installers, disk images and scripts — the
/// things a malicious page wants run. Everything else is asked about. Pure — tested.
enum DownloadPolicy {
    static let blockedExtensions: Set<String> = [
        "app", "dmg", "pkg", "mpkg", "iso", "img", "sparseimage", "sparsebundle",
        "command", "sh", "bash", "zsh", "csh", "fish", "tool", "terminal", "py", "pl", "rb",
        "scpt", "scptd", "applescript", "workflow", "action", "shortcut", "jar", "osax", "prefpane",
        "kext", "plugin", "qlgenerator", "saver", "webloc", "inetloc", "fileloc", "mobileconfig",
        "exe", "msi", "bat", "cmd", "com", "scr", "ps1", "vbs", "vbe", "js", "jse", "wsf", "lnk", "dll",
        "deb", "rpm", "apk", "ipa", "xpi", "crx",
    ]

    static let blockedMIMETypes: Set<String> = [
        "application/x-apple-diskimage", "application/x-diskcopy", "application/vnd.apple.installer+xml",
        "application/x-newton-compatible-pkg", "application/x-msdownload", "application/x-msdos-program",
        "application/x-ms-installer", "application/x-msi", "application/x-sh", "application/x-shellscript",
        "application/x-csh", "application/java-archive", "application/vnd.android.package-archive",
        "application/x-apple-aspen-config", "application/x-xpinstall",
    ]

    static func isBlocked(filename: String, mimeType: String?) -> Bool {
        let name = filename.lowercased()
        // Every extension counts: "movie.mp4.app", "invoice.pdf.command".
        let parts = name.split(separator: ".").dropFirst()
        if parts.contains(where: { blockedExtensions.contains(String($0)) }) { return true }
        if let mime = mimeType?.lowercased().split(separator: ";").first.map(String.init),
           blockedMIMETypes.contains(mime.trimmingCharacters(in: .whitespaces)) {
            return true
        }
        return false
    }

    /// The file name, made safe for one path component.
    static func sanitized(_ filename: String) -> String {
        let cleaned = filename
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Download" : String(cleaned.prefix(200))
    }
}

/// One download, from the question to the Shelf.
struct WebDownloadItem: Identifiable, Equatable {
    enum Status: Equatable {
        case asking
        case downloading(Double)
        case saved
        case blocked
        case failed(String)
    }

    let id = UUID()
    let filename: String
    /// Bytes, when the server says.
    let size: Int64?
    let site: String
    var status: Status

    var message: String {
        switch status {
        case .asking:
            let size = size.map { " (\(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file)))" } ?? ""
            return "Download \(filename)\(size) from \(site)?"
        case .downloading: return "Downloading \(filename)…"
        case .saved: return "\(filename) is on the Shelf"
        case .blocked: return "Blocked \(filename) — apps, installers and scripts aren't downloaded"
        case .failed(let reason): return "Couldn't download \(filename): \(reason)"
        }
    }
}

/// Downloads to the Shelf (SPEC §2.2 Web). Each one waits for a yes in a toast over the page;
/// apps, installers and scripts are refused without asking. Files land in a staging folder,
/// are quarantined like a browser download (Gatekeeper checks them when opened), then move to
/// the Shelf — or ~/Downloads when the Shelf is off.
@MainActor
@Observable
final class WebDownloads: NSObject, WKDownloadDelegate {
    /// The latest download, shown as a toast while it's relevant.
    private(set) var current: WebDownloadItem?

    /// Hands finished files to the Shelf; false when the Shelf is off.
    @ObservationIgnored var deliver: (([URL]) -> Bool)?

    @ObservationIgnored private var items: [ObjectIdentifier: (id: UUID, source: URL?, page: URL?)] = [:]
    @ObservationIgnored private var pendingAnswer: ((Bool) -> Void)?
    @ObservationIgnored private var progressObservations: [ObjectIdentifier: NSKeyValueObservation] = [:]
    @ObservationIgnored private var destinations: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored private var dismissTask: Task<Void, Never>?

    static let stagingDirectory = URL.applicationSupportDirectory.appendingPathComponent("Notch/Downloads", isDirectory: true)

    func track(_ download: WKDownload, page: URL?) {
        download.delegate = self
        items[ObjectIdentifier(download)] = (UUID(), download.originalRequest?.url, page)
    }

    func stop() {
        pendingAnswer?(false)
        pendingAnswer = nil
        progressObservations = [:]
        items = [:]
        destinations = [:]
        dismissTask?.cancel()
        current = nil
    }

    // MARK: Answers from the toast

    func accept() {
        let answer = pendingAnswer
        pendingAnswer = nil
        answer?(true)
    }

    func decline() {
        let answer = pendingAnswer
        pendingAnswer = nil
        answer?(false)
        dismiss()
    }

    func dismiss() {
        dismissTask?.cancel()
        if current?.status == .asking { return decline() }
        current = nil
    }

    private func show(_ item: WebDownloadItem, autoDismiss: Bool) {
        current = item
        dismissTask?.cancel()
        guard autoDismiss else { return }
        let id = item.id
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Theme.Motion.webNoticeDisplay))
            guard !Task.isCancelled, self?.current?.id == id else { return }
            self?.current = nil
        }
    }

    private func update(_ download: WKDownload, _ status: WebDownloadItem.Status) {
        guard var item = current, item.id == items[ObjectIdentifier(download)]?.id else { return }
        item.status = status
        let finished = status == .saved || status == .blocked || { if case .failed = status { true } else { false } }()
        show(item, autoDismiss: finished)
    }

    // MARK: WKDownloadDelegate

    nonisolated func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                              completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        MainActor.assumeIsolated {
            decideDestination(download, response: response, filename: suggestedFilename, completion: completionHandler)
        }
    }

    private func decideDestination(_ download: WKDownload, response: URLResponse, filename: String,
                                   completion: @escaping @MainActor @Sendable (URL?) -> Void) {
        let key = ObjectIdentifier(download)
        guard let entry = items[key] else { return completion(nil) }
        let name = DownloadPolicy.sanitized(filename)
        let site = (entry.page ?? entry.source)?.host() ?? "this page"
        let size = response.expectedContentLength > 0 ? response.expectedContentLength : nil
        if DownloadPolicy.isBlocked(filename: name, mimeType: response.mimeType) {
            items[key] = nil
            show(WebDownloadItem(filename: name, size: size, site: site, status: .blocked), autoDismiss: true)
            return completion(nil)
        }
        // One question at a time: a page firing off several downloads gets the first asked about.
        guard pendingAnswer == nil else {
            items[key] = nil
            return completion(nil)
        }
        var item = WebDownloadItem(filename: name, size: size, site: site, status: .asking)
        items[key] = (item.id, entry.source, entry.page)
        show(item, autoDismiss: false)
        pendingAnswer = { [weak self] yes in
            guard let self else { return completion(nil) }
            guard yes, let destination = Self.stagingURL(for: name) else {
                items[key] = nil
                return completion(nil)
            }
            destinations[key] = destination
            item.status = .downloading(0)
            show(item, autoDismiss: false)
            progressObservations[key] = download.progress.observe(\.fractionCompleted) { [weak self] progress, _ in
                let fraction = progress.fractionCompleted
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.update(download, .downloading(fraction)) }
                }
            }
            completion(destination)
        }
    }

    nonisolated func downloadDidFinish(_ download: WKDownload) {
        MainActor.assumeIsolated { finish(download) }
    }

    nonisolated func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        MainActor.assumeIsolated {
            let key = ObjectIdentifier(download)
            progressObservations[key] = nil
            if let destination = destinations.removeValue(forKey: key) { try? FileManager.default.removeItem(at: destination) }
            update(download, .failed((error as NSError).localizedDescription))
            items[key] = nil
        }
    }

    private func finish(_ download: WKDownload) {
        let key = ObjectIdentifier(download)
        progressObservations[key] = nil
        guard let destination = destinations.removeValue(forKey: key), let entry = items.removeValue(forKey: key) else { return }
        Self.quarantine(destination, source: entry.source, page: entry.page)
        if deliver?([destination]) == true {
            items[key] = entry
            update(download, .saved)
            items[key] = nil
        } else {
            // No Shelf: keep it where downloads usually go.
            let downloads = URL.downloadsDirectory.appendingPathComponent(destination.lastPathComponent)
            let target = Self.unique(downloads)
            do {
                try FileManager.default.moveItem(at: destination, to: target)
                NSWorkspace.shared.activateFileViewerSelecting([target])
                items[key] = entry
                update(download, .saved)
                items[key] = nil
            } catch {
                Logger.app.error("Moving download failed: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Files

    /// A fresh folder per download keeps the suggested name intact.
    private static func stagingURL(for filename: String) -> URL? {
        let folder = stagingDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            Logger.app.error("Download staging failed: \(error.localizedDescription)")
            return nil
        }
        return folder.appendingPathComponent(filename)
    }

    private static func unique(_ url: URL) -> URL {
        var candidate = url
        var index = 2
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            let name = ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)"
            candidate = url.deletingLastPathComponent().appendingPathComponent(name)
            index += 1
        }
        return candidate
    }

    /// The same quarantine record Safari writes, so Gatekeeper vets the file on first open.
    static func quarantine(_ url: URL, source: URL?, page: URL?) {
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Notch",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
        ]
        if let source { properties[kLSQuarantineDataURLKey as String] = source }
        if let page { properties[kLSQuarantineOriginURLKey as String] = page }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        var target = url
        do {
            try target.setResourceValues(values)
        } catch {
            Logger.app.error("Quarantining download failed: \(error.localizedDescription)")
        }
    }

    /// Clears staging folders left by downloads that never finished.
    static func cleanStaging() {
        try? FileManager.default.removeItem(at: stagingDirectory)
    }
}
