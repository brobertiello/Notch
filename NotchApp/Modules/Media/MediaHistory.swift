import AppKit
import Foundation
import os

/// A track Notch saw playing, for the Media page's Recently played.
struct PlayedTrack: Identifiable, Codable, Equatable, Sendable {
    /// `NowPlaying.trackKey`.
    let id: String
    let title: String
    let artist: String?
    let source: String
    var playedAt: Date
    /// A small JPEG of the artwork.
    var artwork: Data?
}

/// Recently played, for every player (Spotify and the Web page don't expose their history, so
/// Notch keeps its own): newest first, one entry per track, kept in Application Support.
@MainActor
final class MediaHistory {
    private(set) var tracks: [PlayedTrack] = []
    private let fileURL: URL
    static let limit = 24
    private static let thumbnailSide: CGFloat = 160

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("Notch", isDirectory: true)) {
        fileURL = directory.appendingPathComponent("media-history.json")
        tracks = (try? JSONDecoder().decode([PlayedTrack].self, from: Data(contentsOf: fileURL))) ?? []
    }

    /// Whether a track that started playing belongs in Recently played.
    /// Everything does, except what plays in one of the Web page's private tabs.
    nonisolated static func records(_ nowPlaying: NowPlaying, inApp: InAppPlayback.State?) -> Bool {
        !(nowPlaying.isInApp && inApp?.isPrivate == true)
    }

    /// A track started: it moves to the front (or is added there).
    func record(_ nowPlaying: NowPlaying, at date: Date = Date()) {
        guard !nowPlaying.title.isEmpty else { return }
        let existing = tracks.first { $0.id == nowPlaying.trackKey }
        tracks.removeAll { $0.id == nowPlaying.trackKey }
        tracks.insert(PlayedTrack(id: nowPlaying.trackKey, title: nowPlaying.title, artist: nowPlaying.artist,
                                  source: nowPlaying.sourceName, playedAt: date, artwork: existing?.artwork), at: 0)
        if tracks.count > Self.limit { tracks.removeLast(tracks.count - Self.limit) }
        save()
    }

    /// The current track's artwork arrived.
    func setArtwork(_ image: NSImage, for trackKey: String) {
        guard let index = tracks.firstIndex(where: { $0.id == trackKey }), tracks[index].artwork == nil,
              let data = Self.thumbnail(image) else { return }
        tracks[index].artwork = data
        save()
    }

    /// Everything but the track playing now.
    func recent(excluding trackKey: String?) -> [PlayedTrack] {
        tracks.filter { $0.id != trackKey }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(tracks).write(to: fileURL, options: .atomic)
        } catch {
            Logger.media.error("Saving media history failed: \(error.localizedDescription)")
        }
    }

    private static func thumbnail(_ image: NSImage) -> Data? {
        let side = thumbnailSide
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}
