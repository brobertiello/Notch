import Foundation

/// The players the Media page's source picker knows about (SPEC §2.2).
enum MediaSourceKind: String, CaseIterable, Sendable {
    /// `web` is Notch's own Web page (published to Now Playing by the Web module).
    case spotify, appleMusic, browser, web

    static let spotifyBundleID = "com.spotify.client"
    static let musicBundleID = "com.apple.Music"
    static let browserBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "company.thebrowser.Browser", "org.mozilla.firefox", "com.microsoft.edgemac", "com.brave.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
    ]

    /// nil for players that aren't one of the three (they still show, just without a chip).
    init?(bundleID: String, parentBundleID: String? = nil) {
        // Browser media is often reported by a helper process with the browser as parent.
        let ids = [bundleID, parentBundleID].compactMap(\.self)
        if let own = Bundle.main.bundleIdentifier, ids.contains(own) {
            self = .web
        } else if ids.contains(Self.spotifyBundleID) {
            self = .spotify
        } else if ids.contains(Self.musicBundleID) {
            self = .appleMusic
        } else if ids.contains(where: { Self.browserBundleIDs.contains($0) }) {
            self = .browser
        } else {
            return nil
        }
    }

    var displayName: String {
        switch self {
        case .spotify: "Spotify"
        case .appleMusic: "Apple Music"
        case .browser: "Browser"
        case .web: "Web"
        }
    }
}

/// What's playing, as reported by whichever backend is active. Pure value type.
struct NowPlaying: Equatable, Sendable {
    var bundleID: String
    var parentBundleID: String?
    var title: String
    var artist: String?
    var album: String?
    /// Seconds; nil for live streams or when unknown.
    var duration: TimeInterval?
    /// Elapsed seconds at `timestamp`.
    var elapsed: TimeInterval?
    var timestamp: Date?
    var playbackRate: Double = 1
    var isPlaying: Bool
    var artworkData: Data?

    var source: MediaSourceKind? { MediaSourceKind(bundleID: bundleID, parentBundleID: parentBundleID) }
    /// Playing in Notch's own Web page.
    var isInApp: Bool { source == .web }

    /// Identity of the track, for detecting skips (artwork and progress reset).
    var trackKey: String { [bundleID, title, artist ?? "", album ?? ""].joined(separator: "\u{1F}") }

    /// Elapsed time interpolated to `date` while playing; clamped to the duration.
    func elapsed(at date: Date) -> TimeInterval? {
        guard let elapsed else { return nil }
        var value = elapsed
        if isPlaying, let timestamp {
            value += max(0, date.timeIntervalSince(timestamp)) * playbackRate
        }
        if let duration, duration > 0 { value = min(value, duration) }
        return max(0, value)
    }

    /// When playback reaches `position` (nil when paused or it has passed). Pure — tested.
    func date(reaching position: TimeInterval) -> Date? {
        guard isPlaying, let elapsed, let timestamp, playbackRate > 0, position >= elapsed else { return nil }
        return timestamp.addingTimeInterval((position - elapsed) / playbackRate)
    }

    /// 0…1, nil without a known duration.
    func progress(at date: Date) -> Double? {
        guard let duration, duration > 0, let elapsed = elapsed(at: date) else { return nil }
        return elapsed / duration
    }
}

/// An "Up next" row (SPEC §2.2 Media page).
struct QueueItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String?
}

/// Formats seconds as m:ss (or h:mm:ss).
enum MediaTimeFormat {
    static func string(_ seconds: TimeInterval) -> String {
        // Guard before converting: Int(_:) traps on NaN/infinity/huge values.
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(min(seconds, 359_999).rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
