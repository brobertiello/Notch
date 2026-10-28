import Foundation
import UniformTypeIdentifiers

/// A file kept on the shelf. The file itself lives in the store's directory
/// (`<shelf>/<id>/<fileName>`), copied (APFS clone) from wherever it was dropped.
struct ShelfItem: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let fileName: String
    let addedAt: Date
    /// Bytes on disk (recursive for folders).
    let byteSize: Int64
    let isDirectory: Bool

    /// Uppercased extension for the type badge ("PNG", "PDF"), or "FOLDER" / "FILE".
    var badge: String {
        if isDirectory { return "FOLDER" }
        let ext = (fileName as NSString).pathExtension
        return ext.isEmpty ? "FILE" : ext.uppercased()
    }

    var contentType: UTType? {
        isDirectory ? .folder : UTType(filenameExtension: (fileName as NSString).pathExtension)
    }

    func expiresAt(after lifetime: TimeInterval) -> Date { addedAt.addingTimeInterval(lifetime) }

    /// "2.1 MB", "340 KB".
    var formattedSize: String { ByteCountFormatter.string(fromByteCount: byteSize, countStyle: .file) }
}

/// The two halves of the drag-target state (SPEC §1, Ears.dc.html "Dragging a file").
enum DropZone: Sendable {
    case keepOnShelf, airDrop
}

/// Implemented by the module that accepts files dropped on the notch (the Shelf module). The
/// window layer finds it through the registry so it doesn't depend on a concrete module.
@MainActor
protocol FileDropHandling: AnyObject {
    /// `moving`: the files are temporary (received from a file promise) and may be moved.
    func keep(_ urls: [URL], moving: Bool)
    func airDrop(_ urls: [URL])
}
